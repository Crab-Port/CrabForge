// A carved RAGE resource: its system page (structures, 0x5... pointers)
// and graphics page (vertex/index/texture data, 0x6... pointers).
//
// The carver only knows stream boundaries, so where the system page ends
// is inferred: the first stream's header says how big the page is when it
// has one, and otherwise further streams are taken while the page so far
// holds enough pointers into them.

import std;
import os;
import core.bytes;
import core.zlib;
import core.carve.carver;
namespace carve;

// The two pages of a loaded resource, as views; parsers take this by value.
struct Res { sys: const u8[:], gfx: const u8[:] }

fn u16at(r: Res, o: i64) -> u16 { bytes::u16le(r.sys, o) }
fn u32at(r: Res, o: i64) -> u32 { bytes::u32le(r.sys, o) }
fn u64at(r: Res, o: i64) -> u64 { bytes::u64le(r.sys, o) }
fn f32at(r: Res, o: i64) -> f32 { bytes::f32le(r.sys, o) }

// The system-page offset a pointer names, or -1.
fn sys_off(r: Res, ptr: u64) -> i64 {
    if ptr >> 28 != 5 { return -1; }
    let o = (ptr & 0x0fffffff) as i64;
    return if o < r.sys.len { o } else { -1 };
}

// The graphics-page offset a pointer names (the end counts), or -1.
fn gfx_off(r: Res, ptr: u64) -> i64 {
    if ptr >> 28 != 6 { return -1; }
    let o = (ptr & 0x0fffffff) as i64;
    return if o <= r.gfx.len { o } else { -1 };
}

// Appends the inflated stream to `out`. False if it cannot be read or does
// not inflate to its recorded size.
fn inflate_stream(path: const u8[:], st: ZStream, out: u8[>..]&, scratch: u8[>..]&) -> bool {
    scratch.clear();
    if read_file(path, st.offset as i64, st.csize as i64, scratch) != st.csize as i64 { return false; }
    let before = out.len;
    let used, status = zlib::inflate(scratch, out);
    if status != zlib::OK || (out.len - before) as u64 != st.usize {
        out.resize(before);
        return false;
    }
    return true;
}

fn inflate_range(path: const u8[:], streams: const ZStream[:], out: u8[>..]&) -> bool {
    var scratch: u8[>..] = [];
    for st in streams {
        if !inflate_stream(path, st, out, scratch) { return false; }
    }
    return true;
}

fn pointers_into(sys: const u8[:], start: u64, size: u64) -> i64 {
    var hits = 0;
    var c = 0;
    while c + 8 <= sys.len {
        let p = bytes::u64le(sys, c);
        let o = p & 0x0fffffff;
        if p >> 28 == 5 && (p & 3) == 0 && o >= start && o < start + size { hits++; }
        c += 8;
    }
    return hits;
}

// Loads the system page into `sys` and, with `with_gfx`, the rest into
// `gfx`. False when a stream fails to inflate.
fn load(path: const u8[:], streams: const ZStream[:], sys: u8[>..]&, gfx: u8[>..]&, with_gfx: bool = true) -> bool {
    sys.clear();
    gfx.clear();
    if streams.len == 0 { return false; }
    var scratch: u8[>..] = [];
    if !inflate_stream(path, streams[0], sys, scratch) { return false; }
    var n = 1;

    let pm = if sys.len >= 16 { bytes::u64le(sys, 8) } else { 0 };
    if pm >> 28 == 5 {
        let need = (pm & 0x0fffffff) + 8;
        while (sys.len as u64) < need && n < streams.len {
            if !inflate_stream(path, streams[n], sys, scratch) { return false; }
            n++;
        }
    }
    while n < streams.len {
        let next = streams[n].usize;
        if pointers_into(sys, sys.len as u64, next) < max(2, (next / 65536) as i64) { break; }
        if !inflate_stream(path, streams[n], sys, scratch) { return false; }
        n++;
    }

    if !with_gfx || n >= streams.len { return true; }
    return inflate_range(path, streams[n..], gfx);
}

// The whole entry as one buffer: raw bytes for a blob, every stream
// inflated back to back otherwise.
fn read_all(path: const u8[:], e: Entry, table: const ZStream[:], out: u8[>..]&) -> bool {
    out.clear();
    if is_raw(e) {
        return read_file(path, e.offset as i64, e.raw_size as i64, out) == e.raw_size as i64;
    }
    if e.first < 0 || e.first + e.count > table.len { return false; }
    return inflate_range(path, table[e.first..e.first + e.count], out);
}

fn is_lower(c: u8) -> bool { c >= 'a' && c <= 'z' }
fn is_name_char(c: u8) -> bool { is_lower(c) || (c >= '0' && c <= '9') || c == '_' || c == '-' }

// The resource's own name, stored as "<name>.#<tag>" somewhere in its
// system page ("dr" drawable, "ft" fragment, ...). Empty when absent.
fn find_resource_name(sys: const u8[:]) -> const u8[:], const u8[:] {
    var i = 0;
    while i + 4 <= sys.len {
        let p = find(sys[i..], ".#");
        if p < 0 { break; }
        let at = i + p;
        if at + 4 <= sys.len && is_lower(sys[at + 2]) && is_lower(sys[at + 3]) {
            var s = at;
            while s > 0 && is_name_char(sys[s - 1]) { s--; }
            if at - s >= 2 { return sys[s..at], sys[at + 2..at + 4]; }
        }
        i = at + 2;
    }
    return sys[0..0], sys[0..0];
}
