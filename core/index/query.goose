// Finding entries: exact names in O(1) through two hash tables, and
// substring search in one pass over a lowercased copy of the names pool.
// The tables live in the Index, are built on first use (the pool for the
// first search, the hash tables for the first lookup) and rebuilt after
// the index changes. Matching is the C#'s StringComparison
// .OrdinalIgnoreCase, which on the ASCII text every index name is made of
// folds A-Z only.

import std;
import core.index.asset_category;
import core.index.game_index;
namespace index;

fn fold(c: u8) -> u8 { if c >= 'A' && c <= 'Z' { c + 32 } else { c } }

fn fold_into(out: u8[>..]&, text: const u8[:]) {
    out.clear();
    out.append(text);
    for &c in out { c = fold(c); }
}

fn tag_code(tag: const u8[:]) -> u64 {
    var code = tag.len as u64;
    for c, i in tag { code |= (fold(c) as u64) << (8 * (i + 1)); }
    return code;
}

fn display_hash(name_hash: u64, tag: const u8[:]) -> u64 { hash_combine(name_hash, tag_code(tag)) }

fn lower_name(ix: Index&, e: Entry) -> const u8[:] { ix.lower[(e.name_at as i64)..e.name_at as i64 + e.name_len] }

fn tags_equal(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for c, i in a { if fold(c) != fold(b[i]) { return false; } }
    return true;
}

fn is_current(b: QueryState, ix: Index&) -> bool {
    b.generation == ix.generation && b.entries == ix.entries.len && b.names == ix.names.len
}

// The lowercased pool, and the rows in pool order when they are not.
fn pool_ready(ix: Index&) {
    if is_current(ix.built, ix) { return; }
    ix.lower.clear();
    ix.lower.append(ix.names);
    for &c in ix.lower { c = fold(c); }
    var ordered = true;
    var last_at: u32 = 0;
    for e in ix.entries {
        if e.name_at < last_at { ordered = false; break; }
        last_at = e.name_at;
    }
    ix.by_offset.clear();
    if !ordered {
        for i in ix.entries.len { ix.by_offset.push(i as u32); }
        stable_sort(ix.by_offset) { a, b => ix.entries[a].name_at < ix.entries[b].name_at };
    }
    ix.built = QueryState { generation: ix.generation, entries: ix.entries.len, names: ix.names.len, ordered: ordered };
}

// The name and display tables. A slot keeps 32 bits of its key's hash
// beside the row, so a probe only reads an entry when those agree.
fn tables_ready(ix: Index&) {
    pool_ready(ix);
    if is_current(ix.tables, ix) { return; }
    let n = ix.entries.len;
    let cap = next_pow2(max(16, n + n / 3 + 1));
    let mask = cap - 1;
    ix.display_slots.clear();
    ix.display_slots.resize(cap, 0);
    ix.name_slots.clear();
    ix.name_slots.resize(cap, NameSlot { key: 0, model: 0 });

    for e, i in ix.entries {
        let row = (i + 1) as u32;
        let key = lower_name(ix, e);
        let h = hash(key);
        let tag = h >> 32 << 32;

        var s = (h & (mask as u64)) as i64;
        loop {
            let v = ix.name_slots[s].key;
            if v == 0 { ix.name_slots[s].key = tag | row; break; }
            if v >> 32 << 32 == tag && lower_name(ix, ix.entries[(v & 0xffffffff) as i64 - 1]) == key { break; }
            s = (s + 1) & mask;
        }
        if is_model(e.category) && ix.name_slots[s].model == 0 { ix.name_slots[s].model = row; }

        let dh = display_hash(h, e.tag);
        let dtag = dh >> 32 << 32;
        var d = (dh & (mask as u64)) as i64;
        loop {
            let v = ix.display_slots[d];
            if v == 0 { ix.display_slots[d] = dtag | row; break; }
            if v >> 32 << 32 == dtag {
                let other = ix.entries[(v & 0xffffffff) as i64 - 1];
                if tags_equal(other.tag, e.tag) && lower_name(ix, other) == key { break; }
            }
            d = (d + 1) & mask;
        }
    }
    ix.tables = QueryState { generation: ix.generation, entries: n, names: ix.names.len, ordered: ix.built.ordered };
}

// The name table's slot for a folded name, -1 when absent.
fn name_slot(ix: Index&, key: const u8[:]) -> i64 {
    let mask = ix.name_slots.len - 1;
    let h = hash(key);
    let tag = h >> 32 << 32;
    var s = (h & (mask as u64)) as i64;
    loop {
        let v = ix.name_slots[s].key;
        if v == 0 { return -1; }
        if v >> 32 << 32 == tag && lower_name(ix, ix.entries[(v & 0xffffffff) as i64 - 1]) == key { return s; }
        s = (s + 1) & mask;
    }
}

// The first entry whose name is the folded `key` and whose tag is `tag`; -1 if none.
fn display_row(ix: Index&, key: const u8[:], tag: const u8[:]) -> i64 {
    let mask = ix.display_slots.len - 1;
    let dh = display_hash(hash(key), tag);
    let dtag = dh >> 32 << 32;
    var d = (dh & (mask as u64)) as i64;
    loop {
        let v = ix.display_slots[d];
        if v == 0 { return -1; }
        if v >> 32 << 32 == dtag {
            let row = (v & 0xffffffff) as i64 - 1;
            let e = ix.entries[row];
            if tags_equal(e.tag, tag) && lower_name(ix, e) == key { return row; }
        }
        d = (d + 1) & mask;
    }
}

// The first entry, in index order, whose display name ("name.#tag", or
// the name when it has no tag) is `text`; -1 if none.
fn find_display(ix: Index&, text: const u8[:]) -> i64 {
    tables_ready(ix);
    var q: u8[>..] = [];
    fold_into(q, text);
    var best = display_row(ix, q, "");
    // Every way `text` can split into a name, ".#" and a tag of one or two bytes.
    for cut in max(0, q.len - 4)..q.len - 2 {
        if q[cut] != '.' || q[cut + 1] != '#' { continue; }
        let row = display_row(ix, q[..cut], q[cut + 2..]);
        if row >= 0 && (best < 0 || row < best) { best = row; }
    }
    return best;
}

// The first entry named `text`, or with `model_only` the first such model; -1 if none.
fn find_name(ix: Index&, text: const u8[:], model_only: bool = false) -> i64 {
    tables_ready(ix);
    var q: u8[>..] = [];
    fold_into(q, text);
    let s = name_slot(ix, q);
    if s < 0 { return -1; }
    if model_only { return ix.name_slots[s].model as i64 - 1; }
    return (ix.name_slots[s].key & 0xffffffff) as i64 - 1;
}

// Lookups answered by one scan before the tables are built: a single
// lookup (the CLI's show) costs less than building them.
let SCANNED_LOOKUPS = 2;

fn eq_fold(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for c, i in a { if fold(c) != fold(b[i]) { return false; } }
    return true;
}

// lookup in one pass over the entries, with no tables.
fn scan_lookup(ix: Index&, text: const u8[:]) -> i64 {
    var model_row = -1;
    var name_row = -1;
    for e, i in ix.entries {
        let n = name(ix, e);
        if n.len == text.len {
            if !eq_fold(n, text) { continue; }
            if e.tag.len == 0 { return i; }
            if name_row < 0 { name_row = i; }
            if model_row < 0 && is_model(e.category) { model_row = i; }
        } else if e.tag.len > 0 && n.len + 2 + e.tag.len == text.len && text[n.len] == '.' && text[n.len + 1] == '#'
                  && eq_fold(n, text[..n.len]) && tags_equal(e.tag, text[n.len + 2..]) {
            return i;
        }
    }
    return if model_row >= 0 { model_row } else { name_row };
}

// The C# CLI's Find: the entry with display name `text`, else a model
// named `text`, else anything named `text`; -1 if none. The first few
// after a change scan; later ones use the tables.
fn lookup(ix: Index&, text: const u8[:]) -> i64 {
    if !is_current(ix.tables, ix) {
        if ix.scans.generation != ix.generation { ix.scans = ScanState { generation: ix.generation, count: 0 }; }
        if ix.scans.count < SCANNED_LOOKUPS {
            ix.scans.count += 1;
            return scan_lookup(ix, text);
        }
    }
    let d = find_display(ix, text);
    if d >= 0 { return d; }
    let m = find_name(ix, text, true);
    if m >= 0 { return m; }
    return find_name(ix, text);
}

fn row_of_position(ix: Index&, p: i64) -> i64 { if ix.built.ordered { p } else { ix.by_offset[p] } }

fn offset_at(ix: Index&, p: i64) -> i64 { ix.entries[row_of_position(ix, p)].name_at }

// The last position at or after `from` (rows in pool order) whose name
// starts at or before pool offset `at`, found by galloping from `from`:
// hits arrive in pool order, so dense hits cost a step or two and sparse
// ones a logarithm. -1 when every name starts after `at`.
fn position_at(ix: Index&, from: i64, at: i64) -> i64 {
    let n = ix.entries.len;
    if from >= n || offset_at(ix, from) > at { return if from > 0 && offset_at(ix, from - 1) <= at { from - 1 } else { -1 }; }
    var lo = from;
    var step = 1;
    while lo + step < n && offset_at(ix, lo + step) <= at {
        lo += step;
        step *= 2;
    }
    var hi = min(n, lo + step);
    while hi - lo > 1 {
        let mid = (lo + hi) / 2;
        if offset_at(ix, mid) <= at { lo = mid; } else { hi = mid; }
    }
    return lo;
}

// Every entry whose name contains `text` (case-insensitively), in index
// order: F(row) for each. Returns how many.
fn search<F>(ix: Index&, text: const u8[:]) -> i64 {
    pool_ready(ix);
    if text.len == 0 {
        for i in ix.entries.len { F(i); }
        return ix.entries.len;
    }
    var q: u8[>..] = [];
    fold_into(q, text);
    let first = byte_set(q[..1]);
    let last = byte_set(q[q.len - 1..]);
    let ordered = ix.built.ordered;
    var hits: i64[>..] = [];
    var count = 0;
    var pos = 0;
    var cursor = 0;
    let pool = ix.lower[..];
    while pos + q.len <= pool.len {
        let k = if q.len == 1 { find_any(pool[pos..], first) } else { find_pair(pool[pos..], first, q.len - 1, last) };
        if k < 0 { break; }
        let at = pos + k;
        if q.len > 2 && pool[at + 1..at + q.len - 1] != q[1..q.len - 1] { pos = at + 1; continue; }
        let p = position_at(ix, cursor, at);
        if p < 0 { pos = at + 1; continue; }
        cursor = p;
        let row = row_of_position(ix, p);
        let e = ix.entries[row];
        let end = e.name_at as i64 + e.name_len;
        if at + q.len > end {
            pos = max(at + 1, end);
            continue;
        }
        count++;
        if ordered { F(row); } else { hits.push(row); }
        pos = end;
    }
    if !ordered {
        sort(hits);
        for r in hits { F(r); }
    }
    return count;
}

// The bytes the query tables take beside the index.
fn query_bytes(ix: Index&) -> i64 {
    ix.lower.len + 4 * ix.by_offset.len + 8 * ix.display_slots.len + 12 * ix.name_slots.len
}
