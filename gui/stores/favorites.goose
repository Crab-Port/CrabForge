// FavoritesStore: favorites (favorites.json), folder notes (notes.json),
// custom labels (labels.json) and color tags (colors.json), keyed by
// "archive@0xoffset" for an index entry, "store.ttpf#hash" for a texture
// and the tree path for a folder.

import std;
import json;
import gui.stores.textmap;
namespace stores;

// A favorite's fields after its key, joined by NUL in the favorites map:
// label, original name, type, location, size.
let FAV_LABEL = 0;
let FAV_ORIGINAL = 1;
let FAV_TYPE = 2;
let FAV_LOCATION = 3;
let FAV_SIZE = 4;

var favorites = TextMap { .. };
var notes = TextMap { .. };
var labels = TextMap { .. };
var colors = TextMap { .. };

// Bumped on every change, the C# Changed event: pages compare it with the
// version they last drew from.
var tags_version: i64 = 1;

struct Favorite { key: u8[], label: u8[], original: u8[], kind: u8[], size: u64, location: u8[] }

fn fav_field(packed: const u8[:], field: i64) -> const u8[:] {
    var at = 0;
    for i in field {
        let nul = find(packed[at..], "\0");
        if nul < 0 { return packed[0..0]; }
        at += nul + 1;
    }
    let end = find(packed[at..], "\0");
    return if end < 0 { packed[at..] } else { packed[at..at + end] };
}

fn fav_size(packed: const u8[:]) -> u64 {
    let v, ok = parse_uint(fav_field(packed, FAV_SIZE));
    return v;
}

fn pack_favorite(label: const u8[:], original: const u8[:], kind: const u8[:], location: const u8[:], size: u64) -> u8[>..] {
    var p: u8[>..] = [];
    format(p, label, "\0", original, "\0", kind, "\0", location, "\0", size);
    return p;
}

fn key_of_entry(out: u8[>..]&, archive: const u8[:], offset: u64) {
    format(out, archive, "@0x");
    format_uint(out, offset, 16);
}

// The texture's key: the store path relative to the game root ('/'
// separators; the bare file name without a root), '#', the hash in hex.
fn key_of_texture(out: u8[>..]&, store_path: const u8[:], hash: u64, game_root: const u8[:]) {
    var rel = store_path;
    if game_root.len == 0 {
        var cut = 0;
        for c, i in store_path { if c == '/' || c == '\\' { cut = i + 1; } }
        rel = store_path[cut..];
    } else if starts_with(store_path, game_root) {
        rel = store_path[game_root.len..];
        if rel.len > 0 && (rel[0] == '/' || rel[0] == '\\') { rel = rel[1..]; }
    }
    for c in rel { out.push(if c == '\\' { '/' } else { c }); }
    out.push('#');
    format_uint(out, hash, 16, 16, '0');
}

fn fav_count() -> i64 { favorites.count }

fn is_favorite(key: const u8[:]) -> bool { key.len > 0 && map_has(favorites, key) }

// The favorite's packed fields, and whether there is one.
fn favorite(key: const u8[:]) -> const u8[:], bool {
    if key.len == 0 { return favorites.text[0..0], false; }
    return map_get(favorites, key);
}

fn favorite_label(key: const u8[:]) -> const u8[:] {
    let p, ok = favorite(key);
    return fav_field(p, FAV_LABEL);
}

fn tag_of(m: const TextMap&, key: const u8[:]) -> const u8[:] {
    if key.len == 0 { return m.text[0..0]; }
    let v, ok = map_get(m, key);
    return v;
}

fn note_of(key: const u8[:]) -> const u8[:] { tag_of(notes, key) }
fn label_of(key: const u8[:]) -> const u8[:] { tag_of(labels, key) }
fn color_of(key: const u8[:]) -> const u8[:] { tag_of(colors, key) }

fn set_favorite(key: const u8[:], label: const u8[:], original: const u8[:], kind: const u8[:], size: u64, location: const u8[:]) {
    map_put(favorites, key, pack_favorite(label, original, kind, location, size));
    save_favorites();
    tags_version++;
}

fn remove_favorite(key: const u8[:]) -> bool {
    if key.len == 0 { return false; }
    let removed = map_remove(favorites, key);
    if removed { save_favorites(); tags_version++; }
    return removed;
}

fn set_note(key: const u8[:], note: const u8[:]) {
    if key.len == 0 { return; }
    let clean = trim(note);
    if clean.len == 0 { map_remove(notes, key); } else { map_put(notes, key, clean); }
    save_file("notes.json", map_json(notes));
    tags_version++;
}

// A favorite whose label changes keeps its other fields.
fn relabel_favorite(key: const u8[:], label: const u8[:]) -> bool {
    let p, ok = map_get(favorites, key);
    if !ok { return false; }
    let packed = pack_favorite(label, fav_field(p, FAV_ORIGINAL), fav_field(p, FAV_TYPE), fav_field(p, FAV_LOCATION), fav_size(p));
    map_put(favorites, key, packed);
    return true;
}

fn set_label(key: const u8[:], label: const u8[:]) {
    if key.len == 0 { return; }
    let clean = trim(label);
    if clean.len == 0 {
        map_remove(labels, key);
    } else {
        map_put(labels, key, clean);
        if relabel_favorite(key, clean) { save_favorites(); }
    }
    save_file("labels.json", map_json(labels));
    tags_version++;
}

struct TagUpdate { key: u8[], value: u8[] }

// SetLabelsAndColorsBatch: an empty value clears the key.
fn set_labels_and_colors(label_updates: const TagUpdate[:], color_updates: const TagUpdate[:]) {
    var labels_changed = false;
    var favs_changed = false;
    var colors_changed = false;
    for u in label_updates {
        if u.key.len == 0 { continue; }
        let clean = trim(u.value);
        if clean.len == 0 {
            if map_remove(labels, u.key) { labels_changed = true; }
        } else {
            map_put(labels, u.key, clean);
            labels_changed = true;
            if relabel_favorite(u.key, clean) { favs_changed = true; }
        }
    }
    if favs_changed { save_favorites(); }
    if labels_changed { save_file("labels.json", map_json(labels)); }
    for u in color_updates {
        if u.key.len == 0 { continue; }
        let clean = trim(u.value);
        if clean.len == 0 {
            if map_remove(colors, u.key) { colors_changed = true; }
        } else {
            map_put(colors, u.key, clean);
            colors_changed = true;
        }
    }
    if colors_changed { save_file("colors.json", map_json(colors)); }
    if labels_changed || favs_changed || colors_changed { tags_version++; }
}

// The number after which `base (n)` labels continue, counting labels,
// favorites and notes but not the keys being renamed.
fn next_number_for_base(base: const u8[:], exclude: const u8[:][:]) -> i64 {
    let clean = trim(base);
    if clean.len == 0 { return 1; }
    var prefix: u8[>..] = [];
    format(prefix, clean, " (");
    var best = 0;
    fn consider(key: const u8[:], label: const u8[:]) {
        for x in exclude { if x == key { return; } }
        let t = trim(label);
        if t.len == 0 { return; }
        if eq_ci(t, clean) { if best < 1 { best = 1; } return; }
        if starts_with_ci(t, prefix) && t.len > prefix.len && t[t.len - 1] == ')' {
            let n, ok = parse_int(t[prefix.len..t.len - 1]);
            if ok && n > best { best = n; }
        }
    }
    map_each(labels) { k, v => consider(k, v); };
    map_each(favorites) { k, v => consider(k, fav_field(v, FAV_LABEL)); };
    map_each(notes) { k, v => consider(k, v); };
    return best + 1;
}

// ImportTags: keys that are blank or rooted paths are skipped; without
// overwrite, keys already tagged keep their tag.
fn import_tags(m: TextMap&, from: const TextMap&, overwrite: bool, relabel: bool) -> i64 {
    var added = 0;
    var favs_changed = false;
    map_each(from) { k, v =>
        let skip = is_blank(k) || is_blank(v) || is_rooted(k) || (!overwrite && map_has(m, k));
        if !skip {
            map_put(m, k, trim(v));
            added++;
            if relabel && relabel_favorite(k, trim(v)) { favs_changed = true; }
        }
    };
    if favs_changed { save_favorites(); }
    return added;
}

// The favorites, sorted by label (OrderBy, stable, case-insensitive).
fn sorted_favorites() -> i64[>..] {
    var order: i64[>..] = [];
    for it, i in favorites.items { if it.live { order.push(i); } }
    stable_sort(order) { a, b =>
        compare_ci(fav_field(item_value(favorites, favorites.items[a]), FAV_LABEL),
                   fav_field(item_value(favorites, favorites.items[b]), FAV_LABEL)) < 0
    };
    return order;
}

fn save_favorites() {
    var out: u8[>..] = [];
    let order = sorted_favorites();
    if order.len == 0 { out.append("[]"); }
    else {
        out.push('[');
        for i, n in order {
            let it = favorites.items[i];
            let p = item_value(favorites, it);
            if n > 0 { out.push(','); }
            indent(out, 1);
            out.push('{');
            indent(out, 2); write_key(out, "Key"); json::format_string(out, item_key(favorites, it)); out.push(',');
            indent(out, 2); write_key(out, "Label"); json::format_string(out, fav_field(p, FAV_LABEL)); out.push(',');
            indent(out, 2); write_key(out, "OriginalName"); json::format_string(out, fav_field(p, FAV_ORIGINAL)); out.push(',');
            indent(out, 2); write_key(out, "Type"); json::format_string(out, fav_field(p, FAV_TYPE)); out.push(',');
            indent(out, 2); write_key(out, "Size"); format(out, fav_size(p)); out.push(',');
            indent(out, 2); write_key(out, "Location"); json::format_string(out, fav_field(p, FAV_LOCATION));
            indent(out, 1);
            out.push('}');
        }
        indent(out, 0);
        out.push(']');
    }
    save_file("favorites.json", out);
}

fn load_favorites() {
    map_clear(favorites);
    var text: u8[>..] = [];
    if load_file("favorites.json", text) {
        var doc: json::Node[>..] = [];
        var decoded: u8[>..] = [];
        let root, err = json::parse(text, doc, decoded);
        if root {
            json::each(root) { n =>
                let key = json_string(n, "Key");
                let size, has_size = json::as_i64(json::member(n, "Size"));
                if !is_blank(key) { map_put(favorites, key, pack_favorite(json_string(n, "Label"), json_string(n, "OriginalName"),
                                                      json_string(n, "Type"), json_string(n, "Location"),
                                                      if has_size && size > 0 { size as u64 } else { 0 })); }
            };
        }
    }
    load_map("notes.json", notes);
    load_map("labels.json", labels);
    load_map("colors.json", colors);
    tags_version++;
}
