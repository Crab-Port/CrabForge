// One cache file per archive, byte for byte the C# format, so caches
// written by the Windows C# build load here and the other way round:
// "RFIX", format version, then .NET BinaryWriter encoding (little-endian
// scalars, strings as a 7-bit-encoded byte count and UTF-8).

import std;
import os;
import binary;
import core.bytes;
import core.fsutil;
import core.carve.kind;
import core.carve.carver;
import core.world.ordinal;
import core.world.archetype_defs;
import core.index.asset_category;
import core.index.game_index;
namespace index;

let CACHE_MAGIC = "RFIX";
let FORMAT_VERSION: i32 = 9;

fn write_7bit(out: u8[>..]&, v: u32) {
    var x = v;
    while x >= 0x80 {
        out.push(((x & 0x7f) | 0x80) as! u8);
        x >>= 7;
    }
    out.push(x as! u8);
}

fn write_string(out: u8[>..]&, s: const u8[:]) {
    write_7bit(out, s.len as u32);
    out.append(s);
}

// Writes the entries of archive row `row` (saved before anything reorders
// the entry array). False when the file could not be written.
fn save_cache(ix: Index&, row: i64, path: const u8[:]) -> bool {
    let a = ix.archives[row];
    var out: u8[>..] = [];
    out.append(CACHE_MAGIC);
    binary::write_i32le(out, FORMAT_VERSION);
    write_string(out, ix.names[(a.path_at as i64)..a.path_at as i64 + a.path_len]);
    binary::write_i64le(out, a.length);
    binary::write_i64le(out, a.stamp);
    binary::write_i32le(out, a.entry_count as i32);
    for e in ix.entries[a.first_entry..a.first_entry + a.entry_count] {
        binary::write_u64le(out, e.offset);
        binary::write_u64le(out, e.size);
        binary::write_u8(out, world::ord(e.kind));
        write_string(out, e.sub);
        write_string(out, name(ix, e));
        write_string(out, e.tag);
        binary::write_u8(out, world::ord(e.category));
        binary::write_f32le(out, e.bounds.x);
        binary::write_f32le(out, e.bounds.y);
        binary::write_f32le(out, e.bounds.z);
        binary::write_f32le(out, e.bounds.w);
        binary::write_i32le(out, e.stream_count);
        for s in streams_of(ix, e) {
            binary::write_u64le(out, s.offset);
            binary::write_u64le(out, s.csize);
            binary::write_u64le(out, s.usize);
        }
        binary::write_i32le(out, e.child_count);
        for c in children_of(ix, e) {
            binary::write_u32le(out, c.hash);
            binary::write_i32le(out, c.drawable);
        }
        binary::write_i32le(out, e.arch_count);
        for d in archetypes_of(ix, e) {
            binary::write_u32le(out, d.name);
            binary::write_f32le(out, d.lod_distance);
            binary::write_f32le(out, d.radius);
        }
    }
    return write_file_atomic(path, out);
}

// A read position that turns bad, for good, at the first short read;
// reads past that give zeros.
struct Cursor { d: const u8[:], at: i64, bad: bool }

fn take(c: Cursor&, n: i64) -> i64 {
    if c.bad || !bytes::fits(c.d, c.at, n) {
        c.bad = true;
        return c.d.len;
    }
    let at = c.at;
    c.at += n;
    return at;
}

// Little-endian reads in place, written out so the C compiler makes each
// one load: they run some 25 times per entry. 0 once the cursor is bad.
fn get_u8(c: Cursor&) -> u8 {
    let at = take(c, 1);
    return if c.bad { 0 } else { c.d[at] };
}

fn get_u32(c: Cursor&) -> u32 {
    let at = take(c, 4);
    if c.bad { return 0; }
    let b = c.d[at..at + 4];
    return b[0] | (b[1] as u32) << 8 | (b[2] as u32) << 16 | (b[3] as u32) << 24;
}

fn get_u64(c: Cursor&) -> u64 {
    let at = take(c, 8);
    if c.bad { return 0; }
    let b = c.d[at..at + 8];
    return b[0] | (b[1] as u64) << 8 | (b[2] as u64) << 16 | (b[3] as u64) << 24
         | (b[4] as u64) << 32 | (b[5] as u64) << 40 | (b[6] as u64) << 48 | (b[7] as u64) << 56;
}

fn get_i32(c: Cursor&) -> i32 { get_u32(c) as! i32 }
fn get_i64(c: Cursor&) -> i64 { get_u64(c) as! i64 }
fn get_f32(c: Cursor&) -> f32 { binary::f32_of_bits(get_u32(c)) }

// A non-negative count; a negative one is what .NET refused to allocate.
fn get_count(c: Cursor&) -> i64 {
    let n = get_i32(c);
    if n < 0 { c.bad = true; return 0; }
    return n;
}

// .NET's Read7BitEncodedInt then ReadString: at most five bytes, and the
// length must come out as a non-negative int.
fn get_string(c: Cursor&) -> const u8[:] {
    var v: u64 = 0;
    for k in 5 {
        let b = get_u8(c);
        if k == 4 && b > 0x0f { c.bad = true; }
        v |= ((b & 0x7f) as u64) << (7 * k);
        if b < 0x80 { break; }
    }
    if v > 0x7fffffff { c.bad = true; }
    if c.bad { return c.d[0..0]; }
    let at = take(c, v as i64);
    if c.bad { return c.d[0..0]; }
    return c.d[at..at + v as i64];
}

// Appends the cached archive at `path` when it was saved for an archive
// of `length` bytes and `stamp`. False, with `ix` unchanged, for a
// missing, stale or unreadable file.
fn load_cache(ix: Index&, path: const u8[:], length: i64, stamp: i64) -> bool {
    var data: u8[>..] = [];
    if !read_file(path, data) { return false; }
    var c = Cursor { d: data, at: 0, bad: false };
    let magic = take(c, 4);
    if c.bad || data[magic..magic + 4] != CACHE_MAGIC || get_i32(c) != FORMAT_VERSION { return false; }
    let archive = get_string(c);
    if get_i64(c) != length || get_i64(c) != stamp { return false; }
    let count = get_count(c);
    if c.bad || archive.len > MAX_NAME { return false; }

    let m = mark(ix);
    let row = ix.archives.len;
    let path_at, path_len = add_text(ix, archive);
    ix.archives.push(Archive { path_at: path_at, path_len: path_len, length: length, stamp: stamp,
                               first_entry: ix.entries.len, entry_count: count });
    // Fields are read into locals and the entry built once, in place.
    for i in count {
        let offset = get_u64(c);
        let size = get_u64(c);
        let kind, kind_ok = world::from_ord<carve::Kind>(get_u8(c));
        let sub = get_string(c);
        let nm = get_string(c);
        let tag = get_string(c);
        let cat, cat_ok = world::from_ord<Category>(get_u8(c));
        if c.bad || !kind_ok || !cat_ok || sub.len > 16 || tag.len > 2 || nm.len > MAX_NAME { break; }
        let name_at, name_len = add_text(ix, nm);
        let bounds = float4 { get_f32(c), get_f32(c), get_f32(c), get_f32(c) };
        let ns = get_count(c);
        let first_stream = ix.streams.len;
        for k in ns {
            if c.bad { break; }
            ix.streams.push(carve::ZStream { offset: get_u64(c), csize: get_u64(c), usize: get_u64(c) });
        }
        let nc = get_count(c);
        let first_child = ix.children.len;
        for k in nc {
            if c.bad { break; }
            ix.children.push(Child { hash: get_u32(c), drawable: get_i32(c) });
        }
        let na = get_count(c);
        let first_arch = ix.archetypes.len;
        for k in na {
            if c.bad { break; }
            ix.archetypes.push(world::ArchetypeDef { name: get_u32(c), lod_distance: get_f32(c), radius: get_f32(c) });
        }
        if c.bad { break; }
        ix.entries.push(Entry { archive: row as i32, offset: offset, size: size, kind: kind, category: cat, sub: sub, tag: tag,
                                name_at: name_at, name_len: name_len, bounds: bounds,
                                first_stream: first_stream, stream_count: ns as i32,
                                first_child: first_child, child_count: nc as i32,
                                first_arch: first_arch, arch_count: na as i32 });
    }
    if c.bad || ix.entries.len - m.entries != count {
        rollback(ix, m);
        return false;
    }
    return true;
}

// <index dir>/<relative path with '/' as '_'>.rfx
fn cache_path(out: u8[>..]&, index_dir: const u8[:], relative: const u8[:]) {
    var file: u8[>..] = [];
    for ch in relative { file.push(if ch == '/' { '_' } else { ch }); }
    file.append(".rfx");
    fsutil::join(out, index_dir, file);
}

// Creates `path` and every missing parent. True when it exists afterwards.
fn make_dirs(path: const u8[:]) -> bool {
    for i in 1..path.len {
        if path[i] == '/' || path[i] == '\\' { make_dir(path[..i]); }
    }
    return make_dir(path);
}

fn app_index_dir(out: u8[>..]&, base: const u8[:], sep: u8, app: const u8[:]) {
    out.append(base);
    out.push(sep);
    out.append(app);
    out.push(sep);
    out.append("index");
}

// Where the caches live: %LOCALAPPDATA%\CrabForge\index on Windows,
// $XDG_DATA_HOME/CrabForge/index or ~/.local/share/CrabForge/index
// elsewhere. The fork used to be called RageForge: its old folder is read
// while the new one does not exist yet.
fn default_index_dir(out: u8[>..]&) {
    var base: u8[>..] = [];
    var sep: u8 = '/';
    if env("LOCALAPPDATA", base) && base.len > 0 {
        sep = '\\';
    } else {
        base.clear();
        if !env("XDG_DATA_HOME", base) || base.len == 0 || base[0] != '/' {
            base.clear();
            env("HOME", base);
            base.append("/.local/share");
        }
    }
    var old: u8[>..] = [];
    app_index_dir(old, base, sep, "RageForge");
    let start = out.len;
    app_index_dir(out, base, sep, "CrabForge");
    if is_dir(old) && !is_dir(out[start..]) {
        out.resize(start);
        out.append(old);
    }
}
