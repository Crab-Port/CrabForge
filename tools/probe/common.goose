// What every probe shares: the loaded game index and model lookup, finding
// entries the way the C# LINQ queries did, loading their pages, and the
// .NET text formats the output was written in.

import std;
import os;
import math;
import vec;
import dictionary;
import core.bytes;
import core.fsutil;
import core.carve.kind;
import core.carve.carver;
import core.carve.resource;
import core.index.game_index;
import core.index.cache;
import core.index.indexer;
import core.index.model_lookup;
import core.world.map_placement;
import core.model.mesh;
import core.model.gltf_export;
namespace probe;

var ix = index::Index { .. };
var ml = index::ModelLookup { .. };
var game_root: u8[>..] = [];
var lookup_built = false;

// GameIndexer.LoadCached(root, GameIndexer.DefaultIndexDir).
fn load_index(root: const u8[:]) {
    game_root.clear();
    game_root.append(root);
    var dir: u8[>..] = [];
    index::default_index_dir(dir);
    index::load_cached(ix, root, dir);
    lookup_built = false;
}

// ModelLookup.Build(all), once.
fn lookup() {
    if lookup_built { return; }
    index::build_model_lookup(ml, ix);
    lookup_built = true;
}

fn entry(i: i64) -> index::Entry { ix.entries[i] }
fn name_of(i: i64) -> const u8[:] { index::name(ix, ix.entries[i]) }
fn archive_of(i: i64) -> const u8[:] { index::archive_path(ix, ix.entries[i]) }
fn tag_of(i: i64) -> const u8[:] { ix.entries[i].tag[..] }
fn is_block(i: i64) -> bool { let t = tag_of(i); t == "mp" || t == "it" }
fn is_model(i: i64) -> bool { let t = tag_of(i); t == "dr" || t == "ft" }

// Path.Combine(root, entry.Archive).
fn path_of(i: i64, out: u8[>..]&) { fsutil::join(out, game_root, archive_of(i)); }

// RageResource.Load(Path.Combine(root, e.Archive), e.ToCarved(), withGfx).
// False where the C# threw (unreadable or not inflating).
fn load_res(i: i64, with_gfx: bool, sys: u8[>..]&, gfx: u8[>..]&) -> bool {
    var path: u8[>..] = [];
    path_of(i, path);
    return carve::load(path, index::streams_of(ix, ix.entries[i]), sys, gfx, with_gfx);
}

// RageResource.ReadAll: the entry's bytes, every stream inflated.
fn read_all(i: i64, out: u8[>..]&) -> bool {
    var path: u8[>..] = [];
    path_of(i, path);
    return carve::read_all(path, index::to_carved(ix.entries[i]), ix.streams, out);
}

// Bad input never aborts: where the C# probe died with an unhandled
// exception, this prints one line on stderr, worded as the CLI words its
// errors, and the probe exits 1.
fn fail(message: const u8[:]) -> i32 {
    write_stderr(str(message, "\n"));
    return 1;
}

fn display_of(i: i64) -> u8[>..] { index::display(ix, ix.entries[i]) }

fn no_index() -> i32 { fail(str("No index for '", game_root, "'. Run 'crabforge index ", game_root, "' first.")) }

// `name` (a name or an "archive@0xoffset") matched no entry.
fn not_indexed(name: const u8[:]) -> i32 {
    if ix.entries.len == 0 { return no_index(); }
    return fail(str("'", name, "' is not in the index. Try 'crabforge search'."));
}

fn not_a_block(name: const u8[:]) -> i32 {
    if ix.entries.len == 0 { return no_index(); }
    return fail(str("'", name, "' is not an indexed map block. Try 'crabforge list ", game_root, " MapPlacements'."));
}

fn not_a_number(text: const u8[:]) -> i32 { fail(str("'", text, "' is not a number.")) }

fn unreadable(i: i64) -> i32 { fail(str(display_of(i), ": the resource could not be read.")) }

fn no_fields(i: i64) -> i32 { fail(str(display_of(i), " has no PSO field table.")) }

fn no_field(i: i64, hash: u32) -> i32 {
    var s = display_of(i);
    s.append(" has no field 0x");
    hex(s, hash, 8);
    s.push('.');
    return fail(s);
}

fn not_placement(i: i64) -> i32 { fail(str(display_of(i), " is not a placement resource.")) }

// Convert.ToUInt64(s.Replace("0x", ""), 16).
fn parse_hex(s: const u8[:]) -> u64, bool {
    var t: u8[>..] = [];
    format_replaced(t, s, "0x", "");
    if t.len == 0 { return 0, false; }
    return parse_uint(t, 16);
}

// int.Parse / float.Parse(invariant).
fn parse_i32(s: const u8[:]) -> i64, bool {
    let v, ok = parse_int(trim(s));
    if !ok || v < -2147483648 || v > 2147483647 { return 0, false; }
    return v, true;
}
fn parse_f32(s: const u8[:]) -> f32, bool {
    let v, ok = parse_flt(trim(s));
    return v as f32, ok;
}

// The first entry with archive "a" at offset "0xo", from "a@0xo"; -1 when none.
fn find_where(w: const u8[:]) -> i64 {
    let a, o, ok = split_once(w, '@');
    let off, hex_ok = parse_hex(o);
    if !ok || !hex_ok { return -1; }
    for e, i in ix.entries { if e.offset == off && archive_of(i) == a { return i; } }
    return -1;
}

// The first entry named `name` whose tag is one of `tags` ("dr ft").
fn find_named(name: const u8[:], tags: const u8[:]) -> i64 {
    for e, i in ix.entries {
        if e.tag.len > 0 && contains_word(tags, e.tag) && name_of(i) == name { return i; }
    }
    return -1;
}

fn contains_word(words: const u8[:], w: const u8[:]) -> bool {
    var hit = false;
    each_split(words, ' ') { if it == w { hit = true; } };
    return hit;
}

// The name of a lookup model (ModelRef.Name); false when the hash has none.
fn model_name(h: u32, out: u8[>..]&) -> bool {
    let m = ml.models.get(h);
    if !m { return false; }
    index::model_ref_name(out, ix, m);
    return true;
}

// lookup.Models.TryGetValue(h, out m) ? m.Name : $"0x{h:x8}" (or without 0x).
fn model_or_hex(out: u8[>..]&, h: u32, prefix: const u8[:] = "0x") {
    if !model_name(h, out) { out.append(prefix); hex(out, h, 8); }
}

fn distance2(a: float2, b: float2) -> f32 { let dx = a.x - b.x; let dy = a.y - b.y; sqrt(dx * dx + dy * dy) }
fn xy(p: float3) -> float2 { float2 { p.x, p.y } }
fn bounds_xy(i: i64) -> float2 { let b = ix.entries[i].bounds; float2 { b.x, b.y } }

// ---- .NET text ----

fn hex(out: u8[>..]&, v: u64, width: i64 = 0) { format_uint(out, v, 16, width, '0'); }

// Convert.ToHexString: upper case, two digits a byte.
fn hex_bytes(out: u8[>..]&, b: const u8[:]) {
    let digits = "0123456789ABCDEF";
    for c in b { out.push(digits[c >> 4]); out.push(digits[c & 15]); }
}

// {s,w}: right-aligned in w columns; {s,-w}: left-aligned.
fn align(out: u8[>..]&, s: const u8[:], width: i64) {
    let w = abs(width);
    if width > 0 { for k in w - s.len { out.push(' '); } }
    out.append(s);
    if width < 0 { for k in w - s.len { out.push(' '); } }
}

// {v:N0}.
fn n0(out: u8[>..]&, v: i64) { index::format_n0(out, v); }
fn n0s(v: i64) -> u8[>..] { var s: u8[>..] = []; n0(s, v); return s; }

// {v:Fd}: d decimals of the exact value, "-0" kept as .NET Core does.
fn fixed(out: u8[>..]&, v: f64, d: i64) {
    if is_nan(v) { out.append("NaN"); return; }
    if is_inf(v) { out.append(if v > 0.0 { "Infinity" } else { "-Infinity" }); return; }
    var t: u8[>..] = [];
    format_flt(t, abs(v), d);
    if v < 0.0 || (v == 0.0 && copysign(1.0, v) < 0.0) { out.push('-'); }
    out.append(t);
}
fn fs(v: f64, d: i64) -> u8[>..] { var s: u8[>..] = []; fixed(s, v, d); return s; }

// A float's default ToString().
fn netf(out: u8[>..]&, v: f32) {
    if is_nan(v) { out.append("NaN"); return; }
    if is_inf(v) { out.append(if v > 0.0 { "Infinity" } else { "-Infinity" }); return; }
    model::format_net_f32(out, v);
}
fn nf(v: f32) -> u8[>..] { var s: u8[>..] = []; netf(s, v); return s; }

fn net_bool(b: bool) -> const u8[:] { if b { "True" } else { "False" } }

fn kind_name(k: carve::Kind) -> const u8[:] {
    match k {
        Resource => "Resource", RageObj => "RageObj", Xml => "Xml", Rbf => "Rbf", Pso => "Pso", Gfx => "Gfx",
        Dds => "Dds", Png => "Png", Text => "Text", Bin => "Bin", Audio => "Audio", Video => "Video", Shader => "Shader",
    }
}

fn level_name(l: world::LodLevel) -> const u8[:] {
    match l {
        Hd => "Hd", Lod => "Lod", Slod1 => "Slod1", Slod2 => "Slod2", Slod3 => "Slod3",
        OrphanHd => "OrphanHd", Slod4 => "Slod4", Unknown => "Unknown",
    }
}

fn pass_name(p: model::MaterialPass) -> const u8[:] {
    match p { Opaque => "Opaque", Alpha => "Alpha", Decal => "Decal", Cutout => "Cutout" }
}

// Seconds since `t0`, from os::clock().
fn elapsed(t0: f64) -> f64 { clock() - t0 }

// Resident set size in bytes (Environment.WorkingSet), from /proc.
fn working_set() -> i64 {
    var text: u8[>..] = [];
    if !read_file("/proc/self/status", text) { return 0; }
    var kb = 0;
    each_split(text, '\n') {
        if starts_with(it, "VmRSS:") {
            let ws = words(it[6..]);
            if ws.len > 0 { let v, ok = parse_int(ws[0]); if ok { kb = v; } }
        }
    };
    return kb * 1024;
}

// ---- the PSO field table, in table order ----

// MapPlacement.ReadFields kept a Dictionary, which enumerates in insertion
// order; world::read_fields keeps no order, so the probes read their own.
struct FieldRow { hash: u32, offset: i64, size: i64 }

fn read_fields(r: carve::Res, out: FieldRow[>..]&) -> bool {
    let table = carve::sys_off(r, r.u64at(0x38));
    if table < 0 { return false; }
    let n: i64 = r.u16at(0x4c);
    if n == 0 || n > 1024 || table + n * 16 > r.sys.len { return false; }
    for i in n {
        let row = table + 16 * i;
        let hash = r.u32at(row);
        let size: i64 = min(r.u32at(row + 4), 0x7fffffff);
        let off = carve::sys_off(r, r.u64at(row + 8));
        if off < 0 || size <= 0 || off + size > r.sys.len { continue; }
        var seen = false;
        for f in out { if f.hash == hash { seen = true; } }
        if !seen { out.push(FieldRow { hash: hash, offset: off, size: size }); }
    }
    return true;
}

fn field_of(rows: const FieldRow[:], hash: u32) -> FieldRow, bool {
    for f in rows { if f.hash == hash { return f, true; } }
    return FieldRow { hash: 0, offset: 0, size: 0 }, false;
}

// ---- string tallies in first-seen order (Dictionary / GroupBy order) ----

struct TallyKey { at: i64, len: i64, value: i64, sample_at: i64 = 0, sample_len: i64 = 0 }

root struct Tally {
    text: u8[>..] = [],
    keys: TallyKey[>..] = [],
    slots: dictionary<u64, i64> = dictionary<u64, i64> {},   // hash -> first key with it
    next: i64[>..] = [],                                    // later keys sharing a hash
}

fn key_text(t: const Tally&, k: TallyKey) -> const u8[:] { t.text[k.at..k.at + k.len] }

fn find_key(t: Tally&, key: const u8[:]) -> i64 {
    let first = t.slots.get(hash(key));
    var i = if first { first } else { -1 };
    while i >= 0 {
        if key_text(t, t.keys[i]) == key { return i; }
        i = t.next[i];
    }
    return -1;
}

// The key's row, added with value 0 when new.
fn key_row(t: Tally&, key: const u8[:]) -> i64 {
    let found = find_key(t, key);
    if found >= 0 { return found; }
    let h = hash(key);
    let i = t.keys.len;
    t.keys.push(TallyKey { at: t.text.len, len: key.len, value: 0 });
    t.text.append(key);
    t.next.push(-1);
    let first = t.slots.get(h);
    if first {
        var j = first;
        while t.next[j] >= 0 { j = t.next[j]; }
        t.next[j] = i;
    } else {
        t.slots.insert(h, i);
    }
    return i;
}

fn add(t: Tally&, key: const u8[:], n: i64 = 1) { let i = key_row(t, key); t.keys[i].value += n; }

fn value_of(t: Tally&, key: const u8[:]) -> i64 { let i = find_key(t, key); if i >= 0 { t.keys[i].value } else { 0 } }

// TryAdd of a sample text for a key (the first one stays).
fn sample(t: Tally&, key: const u8[:], text: const u8[:]) {
    let i = key_row(t, key);
    if t.keys[i].sample_len > 0 { return; }
    t.keys[i].sample_at = t.text.len;
    t.keys[i].sample_len = text.len;
    t.text.append(text);
}

fn sample_text(t: const Tally&, k: TallyKey) -> const u8[:] { t.text[k.sample_at..k.sample_at + k.sample_len] }

// Row order for OrderByDescending(value), stable.
fn by_value_desc(t: const Tally&) -> i64[>..] {
    var o: i64[>..] = [];
    for k in t.keys.len { o.push(k); }
    stable_sort(o) { a, b => t.keys[a].value > t.keys[b].value };
    return o;
}

// Row order for OrderBy(key); ordinal, where .NET compared by culture.
fn by_key(t: const Tally&) -> i64[>..] {
    var o: i64[>..] = [];
    for k in t.keys.len { o.push(k); }
    stable_sort(o) { a, b => compare(key_text(t, t.keys[a]), key_text(t, t.keys[b])) < 0 };
    return o;
}

// A u32 -> count tally in first-seen order.
root struct Counts {
    keys: u32[>..] = [],
    values: i64[>..] = [],
    at: dictionary<u32, i64> = dictionary<u32, i64> {},
}

fn add(c: Counts&, key: u32, n: i64 = 1) {
    let i = c.at.get(key);
    if i { c.values[i] += n; return; }
    c.at.insert(key, c.keys.len);
    c.keys.push(key);
    c.values.push(n);
}

fn by_value_desc(c: const Counts&) -> i64[>..] {
    var o: i64[>..] = [];
    for k in c.keys.len { o.push(k); }
    stable_sort(o) { a, b => c.values[a] > c.values[b] };
    return o;
}

fn by_key(c: const Counts&) -> i64[>..] {
    var o: i64[>..] = [];
    for k in c.keys.len { o.push(k); }
    stable_sort(o) { a, b => c.keys[a] < c.keys[b] };
    return o;
}
