// What the GUI derives from the index (the model lookup and the ped
// library) in one file beside the per-archive caches, so a start reads
// them instead of rebuilding them. The index itself loads from the RFIX
// caches: a whole-index image measured no faster than parsing them and
// took as much disk again. The snapshot names every .rpf and cache file
// it was made from (size and modification time) and the index's size,
// and only counts while all of them are unchanged; anything else, a
// corrupt or foreign file included, means rebuilding.
//
// Layout: "CFSN", version, the byte size of an Entry (a build with
// another layout ignores the file), the index's entry and name counts, a
// chunk count, a table of (column, offset, length, checksum) per chunk,
// then the chunks: Goose to_bytes images of at most CHUNK_BYTES of a
// column each, verified by from_bytes when read back.

import std;
import os;
import core.platform;
import core.bytes;
import core.fsutil;
import core.hashing.joaat;
import core.world.archetype_defs;
import core.index.game_index;
import core.index.game_files;
import core.index.cache;
import core.index.model_lookup;
import core.peds.ped_library;
namespace index;

let SNAPSHOT_MAGIC = "CFSN";
let SNAPSHOT_VERSION: u32 = 3;
let CHUNK_BYTES = 16 << 20;
let MAX_CHUNKS = 1 << 20;

// The columns, in file order.
let COL_STAMPS = 0;
let COL_STATE_TEXT = 1;
let COL_MODELS = 2;
let COL_MODEL_ARCHETYPES = 3;
let COL_PED_CHARACTERS = 4;
let COL_PED_PIECES = 5;
let COL_PED_NAMES = 6;
let COLUMNS = 7;
let HEAD_BYTES = 32;

// One input of the snapshot: an archive and its cache file, by path below
// the game root (text of GameState).
struct SnapStamp { path_at: i64, path_len: i64, rpf_size: i64, rpf_stamp: i64, cache_size: i64, cache_ns: i64 }

// What the snapshot depends on: the game root (first in `text`) and every
// archive with its cache.
root struct GameState {
    stamps: SnapStamp[>..] = [],
    text: u8[>..] = [],
}

fn game_state(st: GameState&, game_root: const u8[:], index_dir: const u8[:]) {
    st.stamps.clear();
    st.text.clear();
    st.text.append(game_root);
    var list: u8[>..] = [];
    var files: RpfFile[>..] = [];
    find_archives(game_root, list, files);
    var rel: u8[>..] = [];
    var cache: u8[>..] = [];
    for f in files {
        rel.clear();
        relative_to(rel, game_root, list[f.at..f.at + f.len]);
        cache.clear();
        cache_path(cache, index_dir, rel);
        let info, ok = platform::stat(cache);
        st.stamps.push(SnapStamp { path_at: st.text.len, path_len: rel.len, rpf_size: f.size, rpf_stamp: f.stamp,
                                   cache_size: if ok { info.size } else { -1 }, cache_ns: if ok { info.mtime_ns } else { 0 } });
        st.text.append(rel);
    }
}

// <index dir>/snapshot_<joaat of the game root, hex>.cfsnap
fn snapshot_path(out: u8[>..]&, index_dir: const u8[:], game_root: const u8[:]) {
    var name: u8[>..] = [];
    name.append("snapshot_");
    format_uint(name, hashing::joaat(game_root), 16, 8, '0');
    name.append(".cfsnap");
    fsutil::join(out, index_dir, name);
}

fn entry_layout() -> u32 {
    var one: Entry[>..] = [];
    one.push(default<Entry>());
    return bytes_of(one).len as u32;
}

struct Chunk { column: u64, offset: u64, length: u64, checksum: u64 }

fn put_u32(out: u8[>..]&, v: u32) { for k in 4 { out.push(((v >> (8 * k)) & 0xff) as! u8); } }
fn put_u64(out: u8[>..]&, v: u64) { for k in 8 { out.push(((v >> (8 * k)) & 0xff) as! u8); } }

// Writes the snapshot of the lookup and ped library built from `ix` for
// the game; false if it could not be written. Chunks are written straight
// from the columns: a first pass sizes and checksums them for the header,
// a second appends them.
fn save_snapshot(ix: Index&, ml: ModelLookup&, lib: peds::PedLibrary&, game_root: const u8[:], index_dir: const u8[:]) -> bool {
    var st = GameState { .. };
    game_state(st, game_root, index_dir);
    var models: ModelPair[>..] = [];
    var archetypes: world::ArchetypeDef[>..] = [];
    lookup_pairs(ml, models, archetypes);
    var path: u8[>..] = [];
    snapshot_path(path, index_dir, game_root);
    let tmp = str(path, ".tmp");

    var table: Chunk[>..] = [];
    var at: u64 = 0;
    var writing = false;
    var ok = true;
    fn put_chunk(column: i64, body: const u8[:]) {
        var head: u8[>..] = [];
        format_uleb(head, body.len);
        if writing {
            ok = ok && append_file(tmp, head) && append_file(tmp, body);
            return;
        }
        let length = (head.len + body.len) as u64;
        table.push(Chunk { column: column as u64, offset: at, length: length, checksum: hash_combine(hash(head), hash(body)) });
        at += length;
    }
    fn put<T>(column: i64, col: const T[:]) {
        if col.len == 0 { put_chunk(column, bytes_of(col)); return; }
        let per = max(1, CHUNK_BYTES / bytes_of(col[..1]).len);
        var start = 0;
        while start < col.len {
            let end = min(col.len, start + per);
            put_chunk(column, bytes_of(col[start..end]));
            start = end;
        }
    }
    fn all() {
        put(COL_STAMPS, st.stamps);
        put(COL_STATE_TEXT, st.text);
        put(COL_MODELS, models);
        put(COL_MODEL_ARCHETYPES, archetypes);
        put(COL_PED_CHARACTERS, lib.characters);
        put(COL_PED_PIECES, lib.pieces);
        put(COL_PED_NAMES, lib.names);
    }
    all();
    let head_len = (HEAD_BYTES + 32 * table.len) as u64;
    for &c in table { c.offset += head_len; }

    var head: u8[>..] = [];
    head.append(SNAPSHOT_MAGIC);
    put_u32(head, SNAPSHOT_VERSION);
    put_u32(head, entry_layout());
    put_u32(head, table.len as u32);
    put_u64(head, ix.entries.len as u64);
    put_u64(head, ix.names.len as u64);
    for c in table {
        put_u64(head, c.column);
        put_u64(head, c.offset);
        put_u64(head, c.length);
        put_u64(head, c.checksum);
    }
    if !write_file(tmp, head) { return false; }
    writing = true;
    all();
    if !ok || !rename_file(tmp, path) { delete_file(tmp); return false; }
    return true;
}

// The snapshot's chunk table, if the file is one this build can read and
// was made for an index of this size.
fn read_table(path: const u8[:], ix: Index&, table: Chunk[>..]&) -> bool {
    var head: u8[>..] = [];
    if read_file(path, 0, HEAD_BYTES, head) != HEAD_BYTES || head[..4] != SNAPSHOT_MAGIC { return false; }
    let count = bytes::u32le(head, 12) as i64;
    if bytes::u32le(head, 4) != SNAPSHOT_VERSION || bytes::u32le(head, 8) != entry_layout() || count > MAX_CHUNKS
        || bytes::u64le(head, 16) != ix.entries.len as u64 || bytes::u64le(head, 24) != ix.names.len as u64 { return false; }
    head.clear();
    if read_file(path, HEAD_BYTES, 32 * count, head) != 32 * count { return false; }
    let info, ok = platform::stat(path);
    if !ok { return false; }
    var column: u64 = 0;
    for k in count {
        let c = Chunk { column: bytes::u64le(head, 32 * k), offset: bytes::u64le(head, 32 * k + 8),
                        length: bytes::u64le(head, 32 * k + 16), checksum: bytes::u64le(head, 32 * k + 24) };
        if c.column < column || c.column >= COLUMNS || c.offset > info.size as u64 || c.length > info.size as u64 - c.offset {
            return false;
        }
        column = c.column;
        table.push(c);
    }
    return count > 0 && column == COLUMNS - 1;
}

// Reads a chunk into `scratch`; false when it cannot be read or its
// checksum differs.
fn read_chunk(path: const u8[:], c: Chunk, scratch: u8[>..]&) -> bool {
    scratch.clear();
    if read_file(path, c.offset as i64, c.length as i64, scratch) != c.length as i64 { return false; }
    let body_len, head_len = parse_uleb(scratch);
    if head_len == 0 || head_len + body_len != scratch.len { return false; }
    return hash_combine(hash(scratch[..head_len]), hash(scratch[head_len..])) == c.checksum;
}

// Appends column `k`'s chunks to `col`; false if one is missing, corrupt
// or not an image of T.
fn read_column<T>(path: const u8[:], table: const Chunk[:], k: i64, col: T[>..]&, scratch: u8[>..]&) -> bool {
    var any = false;
    for c in table {
        if c.column != k as u64 { continue; }
        any = true;
        if !read_chunk(path, c, scratch) { return false; }
        let part, ok = from_bytes<T[>..]>(scratch);
        if !ok { return false; }
        col.append(part);
    }
    return any;
}

// Fills the lookup and ped library from the snapshot when it was made from
// exactly the archives and caches `ix` was loaded from; false (both left
// empty) otherwise.
fn load_snapshot(ix: Index&, ml: ModelLookup&, lib: peds::PedLibrary&, game_root: const u8[:], index_dir: const u8[:]) -> bool {
    ml.models.clear();
    ml.archetypes.clear();
    lib.characters.clear();
    lib.pieces.clear();
    lib.names.clear();
    var path: u8[>..] = [];
    snapshot_path(path, index_dir, game_root);
    var table: Chunk[>..] = [];
    if !read_table(path, ix, table) { return false; }
    var scratch: u8[>..] = [];
    var then = GameState { .. };
    if !read_column(path, table, COL_STAMPS, then.stamps, scratch) || !read_column(path, table, COL_STATE_TEXT, then.text, scratch) {
        return false;
    }
    var now = GameState { .. };
    game_state(now, game_root, index_dir);
    if then.text != now.text || then.stamps != now.stamps { return false; }

    var models: ModelPair[>..] = [];
    var archetypes: world::ArchetypeDef[>..] = [];
    var good = read_column(path, table, COL_MODELS, models, scratch)
        && read_column(path, table, COL_MODEL_ARCHETYPES, archetypes, scratch)
        && read_column(path, table, COL_PED_CHARACTERS, lib.characters, scratch)
        && read_column(path, table, COL_PED_PIECES, lib.pieces, scratch)
        && read_column(path, table, COL_PED_NAMES, lib.names, scratch)
        && peds_consistent(lib, ix);
    for m in models { if m.model.entry < 0 || m.model.entry >= ix.entries.len { good = false; } }
    if !good {
        lib.characters.clear();
        lib.pieces.clear();
        lib.names.clear();
        return false;
    }
    lookup_from_pairs(ml, models, archetypes);
    return true;
}

fn peds_consistent(lib: peds::PedLibrary&, ix: Index&) -> bool {
    for c in lib.characters {
        if c.name_at < 0 || c.name_len < 0 || c.name_at + c.name_len > lib.names.len || c.first_piece < 0
            || c.piece_count < 0 || c.first_piece + c.piece_count > lib.pieces.len { return false; }
    }
    for p in lib.pieces { if p.entry < 0 || p.entry >= ix.entries.len { return false; } }
    return true;
}
