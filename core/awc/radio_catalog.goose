// The optional researched radio catalog: a JSON file naming songs by
// hash, describing recordings by archive and offset, and listing stations.
//
// Strings live in the catalog's own text pool and records refer to them as
// CatalogText runs, so every record stays fixed-size and indexable.
// Malformed input gives false wherever the C#'s JsonDocument threw.

import std;
import json;
import math;
import os;
import dictionary;
namespace awc;

struct CatalogText { at: i64, len: i64 }

struct RadioCatalogName { hash: u32, title: CatalogText, artist: CatalogText, station: CatalogText }

// `next` chains recordings at the same offset in other archives; -1 ends it.
struct RadioCatalogRecording {
    archive: CatalogText,
    offset: u64,
    role: CatalogText,
    native_name: CatalogText,
    hash_b: u32,
    has_hash_b: bool,
    duration_ms: i32,
    has_duration: bool,
    next: i64,
}

struct RadioCatalogStation { key: CatalogText, name: CatalogText, kind: CatalogText, first_member: i64, member_count: i64 }

root struct RadioCatalogData {
    pool: u8[>..] = [],
    names: RadioCatalogName[>..] = [],
    recordings: RadioCatalogRecording[>..] = [],
    stations: RadioCatalogStation[>..] = [],
    members: u64[>..] = [],
    name_index: dictionary<u32, i64> = dictionary<u32, i64> {},
    recording_index: dictionary<u64, i64> = dictionary<u64, i64> {},
}

fn text(c: const RadioCatalogData&, t: CatalogText) -> const u8[:] { c.pool[t.at..t.at + t.len] }

fn station_members(c: const RadioCatalogData&, s: RadioCatalogStation) -> const u64[:] {
    c.members[s.first_member..s.first_member + s.member_count]
}

fn name_by_hash(c: RadioCatalogData&, hash: u32) -> RadioCatalogName? {
    let i = c.name_index.get(hash);
    if i { return c.names[i]; }
    return null;
}

fn recording_at(c: RadioCatalogData&, archive: const u8[:], offset: u64) -> RadioCatalogRecording? {
    let head = c.recording_index.get(offset);
    guard head else { return null; }
    var i: i64 = head;
    while i >= 0 {
        if c.text(c.recordings[i].archive) == archive { return c.recordings[i]; }
        i = c.recordings[i].next;
    }
    return null;
}

fn try_load(c: RadioCatalogData&, path: const u8[:]) -> bool {
    var bytes: u8[>..] = [];
    if !read_file(path, bytes) { return false; }
    return try_parse(c, bytes);
}

// Fills a fresh catalog from JSON text; false for text the C# rejected.
fn try_parse(c: RadioCatalogData&, json_text: const u8[:]) -> bool {
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(json_text, doc, decoded);
    guard root else { return false; }
    guard is_object(root) else { return false; }
    let names = last_member(root, "names");
    let recordings = last_member(root, "recordings");
    let stations = last_member(root, "stations");
    guard names && recordings && stations else { return false; }
    guard is_array(names) && is_array(recordings) && is_array(stations) else { return false; }

    var bad = false;
    json::each(names) { row =>
        let hash, has_hash, ok = row_hash(row);
        bad = bad || !ok;
        if ok && has_hash {
            let artist = text_of(row, "artist");
            let name = RadioCatalogName { hash: hash, title: keep(c, text_of(row, "title")),
                                          artist: keep(c, artist), station: keep(c, text_of(row, "station")) };
            let i = c.name_index.get(hash);
            if !i {
                c.name_index.insert(hash, c.names.len);
                c.names.push(name);
            } else if is_blank(c.text(c.names[i].artist)) && !is_blank(artist) {
                c.names[i] = name;
            }
        }
    };
    if bad { return false; }

    json::each(recordings) { row =>
        if !bad {
            let offset, has_offset, ok = row_u64(row, "offset");
            let archive = text_of(row, "archive");
            if !ok { bad = true; }
            else if has_offset && archive.len > 0 {
                let hash_b, has_hash_b, hash_ok = row_hash(row);
                let ms, has_duration, duration_ok = duration_ms(row);
                if !hash_ok || !duration_ok { bad = true; }
                else {
                    put_recording(c, RadioCatalogRecording {
                        archive: keep(c, archive), offset: offset,
                        role: keep(c, text_of(row, "role")), native_name: keep(c, text_of(row, "native_name")),
                        hash_b: hash_b, has_hash_b: has_hash_b, duration_ms: ms, has_duration: has_duration, next: -1,
                    });
                }
            }
        }
    };
    if bad { return false; }

    json::each(stations) { row =>
        if !bad && !is_object(row) { bad = true; }
        if !bad {
            let key = text_of(row, "key");
            let name = text_of(row, "name");
            if key.len > 0 && name.len > 0 {
                let first = c.members.len;
                let members = last_member(row, "members");
                if members {
                    if !is_array(members) { bad = true; }
                    else {
                        json::each(members) { m =>
                            let v, is_uint, number = as_u64(m);
                            if !number { bad = true; }
                            else if is_uint { c.members.push(v); }
                        };
                    }
                }
                c.stations.push(RadioCatalogStation { key: keep(c, key), name: keep(c, name), kind: keep(c, text_of(row, "kind")),
                                                      first_member: first, member_count: c.members.len - first });
            }
        }
    };
    return !bad;
}

// recordings[(archive, offset)] = r: replaces a recording with the same key in place.
fn put_recording(c: RadioCatalogData&, r: RadioCatalogRecording) {
    let head = c.recording_index.get(r.offset);
    var first: i64 = -1;
    if head { first = head; }
    var i = first;
    while i >= 0 {
        if c.text(c.recordings[i].archive) == c.text(r.archive) {
            let next = c.recordings[i].next;
            c.recordings[i] = r;
            c.recordings[i].next = next;
            return;
        }
        i = c.recordings[i].next;
    }
    c.recording_index.insert(r.offset, c.recordings.len);
    c.recordings.push(r);
    c.recordings[c.recordings.len - 1].next = first;
}

fn keep(c: RadioCatalogData&, s: const u8[:]) -> CatalogText {
    let at = c.pool.len;
    c.pool.append(s);
    return CatalogText { at: at, len: s.len };
}

fn is_blank(s: const u8[:]) -> bool { trim(s).len == 0 }

fn is_object(n: json::Node&) -> bool {
    match n.val {
        Obj => true,
        _ => false,
    }
}

fn is_array(n: json::Node&) -> bool {
    match n.val {
        Arr => true,
        _ => false,
    }
}

// JsonElement.TryGetProperty matched the last of repeated names; json::member finds the first.
fn last_member(n: json::Node&, key: const u8[:]) -> json::Node? {
    var found: json::Node? = null;
    json::each(n) { m => if m.key == key { found .= m; } };
    return found;
}

// Text(row, name): the string member, or "" when absent or not a string.
fn text_of(row: json::Node&, key: const u8[:]) -> const u8[:] {
    let s, ok = json::as_string(last_member(row, key));
    return s;
}

// TryGetUInt64: a number without fraction or exponent, not negative.
// Returns the value, whether it is one, and false where the C# threw (not a number).
fn as_u64(n: json::Node&) -> u64, bool, bool {
    match n.val {
        Int i => { return (if i.v >= 0 { i.v } else { 0 }) as u64, i.v >= 0, true; },
        Num => { return 0, false, true; },
        _ => { return 0, false, false; },
    }
}

fn row_u64(row: json::Node&, key: const u8[:]) -> u64, bool, bool {
    if !is_object(row) { return 0, false, false; }
    let m = last_member(row, key);
    guard m else { return 0, false, true; }
    return as_u64(m);
}

// TryHash: "hash32" or else "hash_b", a hex string with an optional 0x.
// Returns the hash, whether there was one, and false where the C# threw.
fn row_hash(row: json::Node&) -> u32, bool, bool {
    if !is_object(row) { return 0, false, false; }
    var m = last_member(row, "hash32");
    if !m { m .= last_member(row, "hash_b"); }
    guard m else { return 0, false, true; }
    let raw, is_string = json::as_string(m);
    if !is_string {
        match m.val {
            Null => { return 0, false, true; },
            _ => { return 0, false, false; },
        }
    }
    let t = trim(raw);
    let digits = trim(if t.len >= 2 && t[0] == '0' && (t[1] == 'x' || t[1] == 'X') { t[2..] } else { t });
    if digits.len == 0 || ascii::hex_value(digits[0]) < 0 { return 0, false, true; }
    let v, ok = parse_uint(digits, 16);
    if !ok || v > 0xFFFFFFFF { return 0, false, true; }
    return v as u32, true, true;
}

// duration_hint_s in (0, 86400) seconds, rounded to ms half to even as Math.Round did.
fn duration_ms(row: json::Node&) -> i32, bool, bool {
    let m = last_member(row, "duration_hint_s");
    guard m else { return 0, false, true; }
    let seconds, number = json::as_f64(m);
    if !number { return 0, false, false; }
    if !(seconds > 0.0 && seconds < 86400.0) { return 0, false, true; }
    let x = seconds * 1000.0;
    var r = floor(x);
    let frac = x - r;
    if frac > 0.5 || (frac == 0.5 && r % 2.0 != 0.0) { r += 1.0; }
    return r as i32, true, true;
}
