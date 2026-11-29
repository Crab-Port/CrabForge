// The game index: every carved file of every archive, named and
// categorised. One Index holds the whole game, possibly millions of
// entries, so an entry is a fixed-size row and its variable parts (name,
// streams, children, archetypes) are runs of shared arrays.

import std;
import vec;
import core.carve.kind;
import core.carve.carver;
import core.world.archetype_defs;
import core.index.asset_category;
namespace index;

struct Child { hash: u32, drawable: i32 }

// Its path is `Index.names[path_at..path_at + path_len]`, relative to the
// game root with '/' separators; its entries are rows `first_entry..`.
struct Archive {
    path_at: u32,
    path_len: u16,
    length: i64,
    stamp: i64,                // .NET LastWriteTimeUtc.Ticks
    first_entry: i64,
    entry_count: i64,
}

struct Entry {
    archive: i32,              // row of Index.archives
    offset: u64,
    size: u64,
    kind: carve::Kind,
    category: Category,
    sub: u8[..16],
    tag: u8[..2],              // empty: the C# null
    name_at: u32,
    name_len: u16,
    bounds: float4,
    first_stream: i64,
    stream_count: i32,
    first_child: i64,
    child_count: i32,
    first_arch: i64,
    arch_count: i32,
}

// Which index the query tables (query.goose) were built for.
struct QueryState { generation: i64 = -1, entries: i64 = -1, names: i64 = -1, ordered: bool = true }

// How many lookups were answered by scanning since the index changed.
struct ScanState { generation: i64 = -1, count: i64 = 0 }

// A name table slot: 32 bits of the name's hash << 32 | its first row + 1
// (0 = empty), and its first model row + 1 (0 for none).
struct NameSlot { key: u64, model: u32 }

root struct Index {
    archives: Archive[>..] = [],
    names: u8[>..] = [],
    entries: Entry[>..] = [],
    streams: carve::ZStream[>..] = [],
    children: Child[>..] = [],
    archetypes: world::ArchetypeDef[>..] = [],
    // Bumped whenever the index is replaced; call touch(ix) after
    // reordering or editing entries in place, so queries rebuild.
    generation: i64 = 0,
    // Query tables, derived from the columns above on first use.
    lower: u8[>..] = [],               // names, ASCII-lowercased, at the same offsets
    by_offset: u32[>..] = [],          // rows by name_at, kept only when rows are not in name order
    built: QueryState = QueryState { .. },
    display_slots: u64[>..] = [],      // per (name, tag): hash << 32 | first row + 1; 0 = empty
    name_slots: NameSlot[>..] = [],
    tables: QueryState = QueryState { .. },
    scans: ScanState = ScanState { .. },
}

fn touch(ix: Index&) { ix.generation += 1; }

let MAX_NAME = 65535;

// Appends text to `names`, cut at MAX_NAME bytes.
fn add_text(ix: Index&, text: const u8[:]) -> u32, u16 {
    let at = ix.names.len as u32;
    let n = min(text.len, MAX_NAME);
    ix.names.append(text[..n]);
    return at, n as u16;
}

fn name(ix: Index&, e: Entry) -> const u8[:] { ix.names[(e.name_at as i64)..e.name_at as i64 + e.name_len] }

fn archive_path(ix: Index&, e: Entry) -> const u8[:] {
    let a = ix.archives[e.archive];
    return ix.names[(a.path_at as i64)..a.path_at as i64 + a.path_len];
}

// "name.#tag", or the bare name when there is no tag.
fn display(ix: Index&, e: Entry) -> u8[>..] {
    var s: u8[>..] = [];
    s.append(name(ix, e));
    if e.tag.len > 0 { s.append(".#"); s.append(e.tag); }
    return s;
}

fn streams_of(ix: Index&, e: Entry) -> const carve::ZStream[:] {
    ix.streams[e.first_stream..e.first_stream + e.stream_count]
}

fn children_of(ix: Index&, e: Entry) -> const Child[:] {
    ix.children[e.first_child..e.first_child + e.child_count]
}

fn archetypes_of(ix: Index&, e: Entry) -> const world::ArchetypeDef[:] {
    ix.archetypes[e.first_arch..e.first_arch + e.arch_count]
}

fn has_bounds(e: Entry) -> bool { e.bounds.w > 0.0 }

fn is_raw(e: Entry) -> bool { e.stream_count == 0 }

// The entry as the carver would have produced it. Its streams are rows of
// `ix.streams`: pass that as the table to carve::load / carve::read_all.
fn to_carved(e: Entry) -> carve::Entry {
    carve::Entry {
        offset: e.offset, csize: e.size, usize: e.size,
        raw_size: if e.stream_count == 0 { e.size } else { 0 },
        first: e.first_stream, count: e.stream_count,
        kind: e.kind, sub: e.sub, ext: [],
    }
}

fn clear_index(ix: Index&) {
    ix.archives.clear();
    ix.names.clear();
    ix.entries.clear();
    ix.streams.clear();
    ix.children.clear();
    ix.archetypes.clear();
    ix.lower.clear();
    ix.by_offset.clear();
    ix.built = QueryState { .. };
    ix.display_slots.clear();
    ix.name_slots.clear();
    ix.tables = QueryState { .. };
    ix.scans = ScanState { .. };
    touch(ix);
}

// How long every array was, to undo a half-loaded archive.
struct Mark { archives: i64, names: i64, entries: i64, streams: i64, children: i64, archetypes: i64 }

fn mark(ix: Index&) -> Mark {
    Mark { archives: ix.archives.len, names: ix.names.len, entries: ix.entries.len,
           streams: ix.streams.len, children: ix.children.len, archetypes: ix.archetypes.len }
}

fn rollback(ix: Index&, m: Mark) {
    ix.archives.resize(m.archives);
    ix.names.resize(m.names);
    ix.entries.resize(m.entries);
    ix.streams.resize(m.streams);
    ix.children.resize(m.children);
    ix.archetypes.resize(m.archetypes);
}

// .NET's "N0": thousands separated by commas.
fn format_n0(out: u8[>..]&, n: i64) {
    var digits: u8[>..] = [];
    format(digits, n);
    let lead = if n < 0 { 1 } else { 0 };
    for c, i in digits {
        if i > lead && (digits.len - i) % 3 == 0 { out.push(','); }
        out.push(c);
    }
}
