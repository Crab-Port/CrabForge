// What every store shares: where its file lives, a string-to-string map
// that keeps insertion order (as .NET's Dictionary enumerates), and the
// JSON writing System.Text.Json does with WriteIndented.

import std;
import dictionary;
import json;
import gui.settings;
namespace stores;

// Tests point the stores at a folder of their own so they never touch the
// user's files; empty means the settings folder.
var test_dir: u8[>..];

fn load_file(name: const u8[:], out: u8[>..]&) -> bool {
    if test_dir.len > 0 { return read_file(str(test_dir, "/", name), out); }
    return settings::load(name, out);
}

fn save_file(name: const u8[:], data: const u8[:]) -> bool {
    if test_dir.len > 0 { return write_file_atomic(str(test_dir, "/", name), data); }
    return settings::save(name, data);
}

fn delete_store_file(name: const u8[:]) {
    if test_dir.len > 0 { delete_file(str(test_dir, "/", name)); return; }
    delete_file(settings::write_path(name));
}

fn fnv64(s: const u8[:]) -> u64 {
    var h: u64 = 14695981039346656037;
    for c in s { h ^= c; h *= 1099511628211; }
    return h;
}

struct MapItem { key_at: i64, key_len: i64, val_at: i64, val_len: i64, next: i64, live: bool }

// Keys and values live in `text`; a key's chain of hash collisions runs
// through `next`. Removing a key only marks it dead, so `items` stays in
// insertion order.
root struct TextMap {
    text: u8[>..] = [],
    items: MapItem[>..] = [],
    heads: dictionary<u64, i64> = dictionary<u64, i64> {},
    count: i64 = 0,
}

fn item_key(m: const TextMap&, it: MapItem) -> const u8[:] { m.text[it.key_at..it.key_at + it.key_len] }
fn item_value(m: const TextMap&, it: MapItem) -> const u8[:] { m.text[it.val_at..it.val_at + it.val_len] }

fn map_find(m: const TextMap&, key: const u8[:]) -> i64 {
    let head = m.heads.get(fnv64(key));
    if !head { return -1; }
    var i: i64 = head;
    while i >= 0 {
        let it = m.items[i];
        if it.live && item_key(m, it) == key { return i; }
        i = it.next;
    }
    return -1;
}

fn map_has(m: const TextMap&, key: const u8[:]) -> bool { map_find(m, key) >= 0 }

// The value, and whether the key is there.
fn map_get(m: const TextMap&, key: const u8[:]) -> const u8[:], bool {
    let i = map_find(m, key);
    if i < 0 { return m.text[0..0], false; }
    return item_value(m, m.items[i]), true;
}

fn map_put(m: TextMap&, key: const u8[:], value: const u8[:]) {
    let i = map_find(m, key);
    let va = m.text.len;
    m.text.append(value);
    if i >= 0 {
        m.items[i].val_at = va;
        m.items[i].val_len = value.len;
        return;
    }
    let ka = m.text.len;
    m.text.append(key);
    let h = fnv64(key);
    var next: i64 = -1;
    let old = m.heads.get(h);
    if old { next = old; }
    m.heads.insert(h, m.items.len);
    m.items.push(MapItem { key_at: ka, key_len: key.len, val_at: va, val_len: value.len, next: next, live: true });
    m.count++;
}

fn map_remove(m: TextMap&, key: const u8[:]) -> bool {
    let i = map_find(m, key);
    if i < 0 { return false; }
    m.items[i].live = false;
    m.count--;
    return true;
}

fn map_clear(m: TextMap&) {
    m.text.clear();
    m.items.clear();
    m.heads.clear();
    m.count = 0;
}

// F(key, value) for every live entry, in insertion order.
fn map_each<F>(m: const TextMap&) {
    for it in m.items {
        if it.live { F(item_key(m, it), item_value(m, it)); }
    }
}

fn is_blank(s: const u8[:]) -> bool { trim(s).len == 0 }

fn ascii_lower(c: u8) -> u8 { if c >= 'A' && c <= 'Z' { c + 32 } else { c } }

fn eq_ci(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len { if ascii_lower(a[i]) != ascii_lower(b[i]) { return false; } }
    return true;
}

fn ascii_upper(c: u8) -> u8 { if c >= 'a' && c <= 'z' { c - 32 } else { c } }

// StringComparison.OrdinalIgnoreCase, ASCII-folded. .NET folds to upper
// case, which puts '_' (0x5F) after the letters: prop_roof before p_phone.
fn compare_ci(a: const u8[:], b: const u8[:]) -> i64 {
    for i in min(a.len, b.len) {
        let x = ascii_upper(a[i]);
        let y = ascii_upper(b[i]);
        if x != y { return if x < y { -1 } else { 1 }; }
    }
    return if a.len < b.len { -1 } else if a.len > b.len { 1 } else { 0 };
}

fn contains_ci(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if needle.len > hay.len { return false; }
    let first = ascii_lower(needle[0]);
    for i in hay.len - needle.len + 1 {
        if ascii_lower(hay[i]) != first { continue; }
        var ok = true;
        for k in 1..needle.len {
            if ascii_lower(hay[i + k]) != ascii_lower(needle[k]) { ok = false; break; }
        }
        if ok { return true; }
    }
    return false;
}

fn starts_with_ci(s: const u8[:], p: const u8[:]) -> bool { s.len >= p.len && eq_ci(s[..p.len], p) }

// Path.IsPathRooted on either platform's spelling.
fn is_rooted(p: const u8[:]) -> bool {
    if p.len > 0 && (p[0] == '/' || p[0] == '\\') { return true; }
    return p.len > 1 && p[1] == ':';
}

// --- writing, as System.Text.Json with WriteIndented: two spaces a level,
// "key": value, empty containers as {} and [] ---

fn indent(out: u8[>..]&, depth: i64) {
    out.push('\n');
    for i in depth * 2 { out.push(' '); }
}

fn write_key(out: u8[>..]&, key: const u8[:]) {
    json::format_string(out, key);
    out.append(": ");
}

// A whole string map as one JSON object.
fn write_map(out: u8[>..]&, m: const TextMap&, depth: i64) {
    if m.count == 0 { out.append("{}"); return; }
    out.push('{');
    var first = true;
    map_each(m) { k, v =>
        if !first { out.push(','); }
        first = false;
        indent(out, depth + 1);
        write_key(out, k);
        json::format_string(out, v);
    };
    indent(out, depth);
    out.push('}');
}

fn map_json(m: const TextMap&) -> u8[>..] {
    var out: u8[>..] = [];
    write_map(out, m, 0);
    return out;
}

// --- reading ---

// Fills `m` from a JSON object of strings; entries whose key or value is
// blank are skipped, as the C# loaders skip them.
fn read_map(node: json::Node?, m: TextMap&) {
    guard node else { return; }
    json::each(node) { n =>
        let v, ok = json::as_string(n);
        if ok && !is_blank(n.key) && !is_blank(v) { map_put(m, n.key, v); }
    };
}

fn load_map(name: const u8[:], m: TextMap&) {
    map_clear(m);
    var text: u8[>..] = [];
    guard load_file(name, text) else { return; }
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(text, doc, decoded);
    read_map(root, m);
}

fn json_string(n: json::Node?, key: const u8[:]) -> const u8[:] {
    let s, ok = json::as_string(json::member(n, key));
    return s;
}

fn json_bool(n: json::Node?, key: const u8[:], fallback: bool) -> bool {
    let b, ok = json::as_bool(json::member(n, key));
    return if ok { b } else { fallback };
}

fn json_f64(n: json::Node?, key: const u8[:], fallback: f64) -> f64 {
    let v, ok = json::as_f64(json::member(n, key));
    return if ok { v } else { fallback };
}

// A .NET string? field: the text, or JSON null when empty.
fn write_opt_string(out: u8[>..]&, s: const u8[:]) {
    if s.len == 0 { out.append("null"); } else { json::format_string(out, s); }
}
