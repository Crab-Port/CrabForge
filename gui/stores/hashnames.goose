// HashNamesStore (hashnames.json): names for texture hashes, keyed by
// upper-case hex (8 digits for 32-bit hashes, 16 for 64-bit).

import std;
import json;
import gui.stores.textmap;
namespace stores;

var hash_names = TextMap { .. };
var hash_names_loaded = false;
var hash_names_version: i64 = 1;

// NormalizeHexKey: drops "hash_" and "0x", needs 1 to 16 hex digits, and
// writes them as X8 or X16; empty when the token is not one.
fn normalize_hex_key(token: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    var s = trim(token);
    if starts_with_ci(s, "hash_") { s = s[5..]; }
    if starts_with_ci(s, "0x") { s = s[2..]; }
    if s.len < 1 || s.len > 16 { return out; }
    for c in s { if ascii::hex_value(c) < 0 { return out; } }
    let v, ok = parse_uint(s, 16);
    if !ok { return out; }
    var hex: u8[>..] = [];
    format_uint(hex, v, 16, if s.len > 8 { 16 } else { 8 }, '0');
    to_upper(hex);
    out.append(hex);
    return out;
}

fn ensure_hash_names() {
    if hash_names_loaded { return; }
    hash_names_loaded = true;
    var text: u8[>..] = [];
    guard load_file("hashnames.json", text) else { return; }
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(text, doc, decoded);
    read_hash_map(root);
}

fn read_hash_map(root: json::Node?) -> i64 {
    var added = 0;
    guard root else { return 0; }
    json::each(root) { n =>
        let v, ok = json::as_string(n);
        let k = normalize_hex_key(n.key);
        if ok && k.len > 0 && !is_blank(v) { map_put(hash_names, k, trim(v)); added++; }
    };
    return added;
}

// The name for a hash written in hex, or empty.
fn hash_name(hash_hex: const u8[:]) -> const u8[:] {
    ensure_hash_names();
    let k = normalize_hex_key(hash_hex);
    if k.len == 0 { return hash_names.text[0..0]; }
    let v, ok = map_get(hash_names, k);
    return v;
}

fn jenkins_oaat_lower(s: const u8[:]) -> u32 {
    var h: u32 = 0;
    for c in s {
        h += ascii_lower(c);
        h += h << 10;
        h ^= h >> 6;
    }
    h += h << 3;
    h ^= h >> 11;
    h += h << 15;
    return h;
}

fn fnv1a64_lower(s: const u8[:]) -> u64 {
    var h: u64 = 14695981039346656037;
    for c in s { h ^= ascii_lower(c); h *= 1099511628211; }
    return h;
}

// TryParseMappingLine: "hex<sep>name" where sep is the first of = TAB , or space.
fn parse_mapping_line(line: const u8[:], key: u8[>..]&, name: u8[>..]&) -> bool {
    var sep = -1;
    for c, i in line { if c == '=' || c == '\t' || c == ',' || c == ' ' { sep = i; break; } }
    if sep <= 0 || sep >= line.len - 1 { return false; }
    var right = trim(line[sep + 1..]);
    while right.len > 0 && (right[0] == '=' || right[0] == ',' || right[0] == '\t' || right[0] == ' ') { right = right[1..]; }
    right = trim(right);
    if right.len == 0 { return false; }
    let k = normalize_hex_key(trim(line[..sep]));
    if k.len == 0 { return false; }
    key.append(k);
    name.append(right);
    return true;
}

fn put_hex32(v: u32, name: const u8[:]) {
    var k: u8[>..] = [];
    format_uint(k, v, 16, 8, '0');
    to_upper(k);
    map_put(hash_names, k, name);
}

fn put_hex64(v: u64, name: const u8[:]) {
    var k: u8[>..] = [];
    format_uint(k, v, 16, 16, '0');
    to_upper(k);
    map_put(hash_names, k, name);
}

// ImportFile: a .json map, or lines of "hash name" pairs and plain names
// (indexed by their Jenkins one-at-a-time and FNV-1a 64 hashes). Returns
// added and total, and false when the file cannot be read.
fn import_hash_names(path: const u8[:]) -> i64, i64, bool {
    ensure_hash_names();
    var text: u8[>..] = [];
    if !read_file(path, text) { return 0, hash_names.count, false; }
    var added = 0;
    if ends_with(path, ".json") || ends_with(path, ".JSON") {
        var doc: json::Node[>..] = [];
        var decoded: u8[>..] = [];
        let root, err = json::parse(text, doc, decoded);
        if !root { return 0, hash_names.count, false; }
        added = read_hash_map(root);
    } else {
        each_split(text, '\n') {
            let line = trim(it);
            let comment = line.len == 0 || line[0] == '#' || starts_with(line, "//") || line[0] == ';';
            if !comment {
                var key: u8[>..] = [];
                var name: u8[>..] = [];
                if parse_mapping_line(line, key, name) {
                    map_put(hash_names, key, name);
                } else {
                    put_hex32(jenkins_oaat_lower(line), line);
                    put_hex64(fnv1a64_lower(line), line);
                }
                added++;
            }
        };
    }
    save_file("hashnames.json", map_json(hash_names));
    hash_names_version++;
    return added, hash_names.count, true;
}
