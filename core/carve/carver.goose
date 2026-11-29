// Finds files inside an RPF9 archive without its table of contents.
//
// The TOC is encrypted, but the data region is not: every file is one or
// more zlib streams (64 KiB of output each) or a raw AWC/Bink blob, each
// starting on a 16-byte boundary. The scan walks those boundaries, keeps
// every stream that inflates cleanly, then glues runs of back-to-back
// streams into files.

import std;
import os;
import core.bytes;
import core.platform;
import core.zlib;
import core.rpf9.header;
import core.carve.kind;
import core.awc.file;
import core.video.bk2;
namespace carve;

let HEAD_LEN = 256;
let CHUNK: u64 = 65536;
let WINDOW = 32 << 20;
let SEGMENT: u64 = 256 << 20;
let LOOKAHEAD = 4 << 20;
let REFILL = 1 << 20;
let FIRST_READ = 64 << 10;
let MAX_STREAM_INPUT = 1 << 30;

struct ZStream { offset: u64, csize: u64, usize: u64 }
struct RawStream { offset: u64, csize: u64, usize: u64, kind: Kind, tag: u32 }
struct RawBlob { offset: u64, size: u64, kind: Kind, sub: u8[..16] }

// A carved file. Its zlib streams are `count` consecutive rows of the
// stream table the scan filled, starting at `first`; a raw blob has none.
struct Entry {
    offset: u64,
    csize: u64,
    usize: u64,
    raw_size: u64,
    first: i64,
    count: i64,
    kind: Kind,
    sub: u8[..16],
    ext: u8[..12],
}

fn is_raw(e: Entry) -> bool { e.count == 0 }

fn align16(x: u64) -> u64 { (x + 15) & ~(15 as u64) }

fn file_size(path: const u8[:]) -> u64 {
    let info, ok = platform::stat(path);
    return if ok { info.size as u64 } else { 0 };
}

// Where the data region starts: just past the TOC, 16-aligned. False when
// the header is missing or the TOC claims to run past the end of the file.
fn data_start(path: const u8[:]) -> u64, bool {
    var head: u8[>..] = [];
    if read_file(path, 0, rpf9::HEADER_SIZE, head) < rpf9::HEADER_SIZE { return 0, false; }
    let h, ok = rpf9::read_header(head);
    if !ok { return 0, false; }
    let start = align16(rpf9::HEADER_SIZE as u64 + h.toc_end);
    if start > file_size(path) { return 0, false; }
    return start, true;
}

// Inflates the stream at `off`, whose first bytes are already in `pre`.
// When `pre` ends inside the stream, rereads from the file with a growing
// buffer. The output is left in `out`; `scratch` is reused file input.
fn inflate_at(path: const u8[:], off: u64, pre: const u8[:], csize_hint: u64,
              out: u8[>..]&, scratch: u8[>..]&) -> RawStream, bool {
    out.clear();
    var used, st = zlib::inflate(pre, out);
    if st == zlib::NEED_INPUT {
        var chunk = if csize_hint > 0 { csize_hint as i64 + 64 } else { max(FIRST_READ, pre.len * 2) };
        loop {
            scratch.clear();
            let n = read_file(path, off as i64, chunk, scratch);
            if n <= 0 { break; }
            out.clear();
            used, st = zlib::inflate(scratch, out);
            if st != zlib::NEED_INPUT || n < chunk || chunk >= MAX_STREAM_INPUT { break; }
            chunk *= 2;
        }
    }
    if st != zlib::OK { return default<RawStream>(), false; }
    let kind, tag = kind_of(out[..min(HEAD_LEN, out.len)]);
    return RawStream { offset: off, csize: used as u64, usize: out.len as u64, kind: kind, tag: tag }, true;
}

// Scans [start, end) of the archive. Streams may run past `end`, which is
// why the window reads up to LOOKAHEAD further. `advanced(bytes)` reports
// progress roughly every 8 MiB.
fn scan_range<F>(path: const u8[:], start: u64, end: u64, size: u64,
                 streams: RawStream[>..]&, blobs: RawBlob[>..]&) {
    var win: u8[>..] = [];
    var out: u8[>..] = [];
    var scratch: u8[>..] = [];
    var pos = align16(start);
    var win_off: u64 = 0;
    var have_win = false;
    var reported = start;
    let limit = min(size, end + LOOKAHEAD);

    while pos < end {
        let win_end = win_off + win.len as u64;
        if !have_win || pos < win_off || pos + 64 > win_end || (pos + REFILL > win_end && win_end < limit) {
            win.clear();
            let want = min(WINDOW as u64, limit - pos) as i64;
            let n = read_file(path, pos as i64, want, win);
            if n < 2 { break; }
            win_off = pos;
            have_win = true;
        }

        let i = (pos - win_off) as i64;
        let here = win[i..];
        var next = pos + 16;

        if zlib::header_ok(here[0], here[1]) {
            let rs, ok = inflate_at(path, pos, here, 0, out, scratch);
            if ok && rs.usize > 0 {
                streams.push(rs);
                next = align16(pos + rs.csize);
            }
        } else if here[0] == 'A' && awc::has_magic(here) {
            let awc, ok = awc::parse(here, (size - pos) as i64);
            if ok && awc.extent as u64 <= size - pos {
                var sub: u8[..16] = [];
                format(sub, awc.streams.len, "st");
                blobs.push(RawBlob { offset: pos, size: awc.extent as u64, kind: Kind.Audio, sub: sub });
                next = align16(pos + awc.extent as u64);
            }
        } else if here[0] == 'K' {
            let bk, ok = video::parse_bk2(here, size - pos);
            if ok {
                var sub: u8[..16] = [];
                format(sub, bk.width, "x", bk.height);
                blobs.push(RawBlob { offset: pos, size: bk.total_size, kind: Kind.Video, sub: sub });
                next = align16(pos + bk.total_size);
            }
        }

        pos = next;
        if pos - reported >= 8 << 20 {
            F(min(pos, end) - reported);
            reported = min(pos, end);
        }
    }
    if end > reported { F(end - reported); }
}

// Glues contiguous streams into files. A stream continues the previous
// file when it starts exactly where that one's aligned end is and either
// the previous stream was a full 64 KiB chunk, or this one does not look
// like the start of a file, or it is a RAGE object at an offset no file
// starts at.
fn group_streams(streams: RawStream[>..]&, entries: Entry[>..]&, table: ZStream[>..]&) {
    sort(streams) { a, b => a.offset < b.offset };
    var next_off: u64 = ~(0 as u64);
    var last_u: u64 = 0;
    var last_end: u64 = 0;
    let first_entry = entries.len;

    for s in streams {
        if s.offset < last_end { continue; }
        last_end = s.offset + s.csize;

        let contiguous = s.offset == next_off;
        let misaligned_obj = s.kind == Kind.RageObj && s.offset % 4096 != 0x10;
        let cont = contiguous && entries.len > first_entry
            && (last_u == CHUNK || !starts_new_file(s.kind) || misaligned_obj);

        if cont {
            let e .= entries[entries.len - 1];
            e.csize += s.csize;
            e.usize += s.usize;
            e.count += 1;
        } else {
            var e = Entry { offset: s.offset, csize: s.csize, usize: s.usize, raw_size: 0,
                            first: table.len, count: 1, kind: s.kind, sub: [], ext: [] };
            describe(s.kind, s.tag, e.sub, e.ext);
            entries.push(e);
        }
        table.push(ZStream { offset: s.offset, csize: s.csize, usize: s.usize });

        next_off = align16(s.offset + s.csize);
        last_u = s.usize;
    }
}

fn add_blobs(blobs: const RawBlob[:], entries: Entry[>..]&, table: const ZStream[>..]&) {
    for b in blobs {
        var e = Entry { offset: b.offset, csize: b.size, usize: b.size, raw_size: b.size,
                        first: table.len, count: 0, kind: b.kind, sub: b.sub, ext: [] };
        e.ext.append(if b.kind == Kind.Audio { "awc" } else { "bk2" });
        entries.push(e);
    }
}

// Carves the whole archive (or `max_bytes` of it, from `start_bytes` into
// the data region), appending files to `entries` and their streams to
// `table`, sorted by offset. `progress(done, total)` reports bytes scanned.
fn scan_archive<F>(path: const u8[:], entries: Entry[>..]&, table: ZStream[>..]&,
                   start_bytes: u64 = 0, max_bytes: u64 = 0) {
    let data, ok = data_start(path);
    if !ok { return; }
    let size = file_size(path);
    let start = data + start_bytes;
    let end = if max_bytes > 0 { min(size, start + max_bytes) } else { size };
    if end <= start { return; }

    var streams: RawStream[>..] = [];
    var blobs: RawBlob[>..] = [];
    let total = end - start;
    var done: u64 = 0;
    scan_range(path, start, end, size, streams, blobs) { step => done += step; F(min(done, total), total); };
    F(total, total);

    let first = entries.len;
    group_streams(streams, entries, table);
    add_blobs(blobs, entries, table);
    sort(entries[first..]) { a, b => a.offset < b.offset };
}
