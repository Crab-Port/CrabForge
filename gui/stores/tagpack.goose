// TagPack: a portable .json of labels, colors, notes and presets, exported
// and imported through Tools > Export / Import Labels & Colors.

import std;
import json;
import gui.stores.textmap;
import gui.stores.favorites;
import gui.stores.presets;
namespace stores;

let TAG_PACK_FORMAT_VERSION = 1;

// The pack being exported or the one just read for import.
var pack_labels = TextMap { .. };
var pack_colors = TextMap { .. };
var pack_notes = TextMap { .. };
var pack_presets: Preset[>..];
var pack_name: u8[>..];
var pack_has_presets = false;

fn clear_pack() {
    map_clear(pack_labels);
    map_clear(pack_colors);
    map_clear(pack_notes);
    pack_presets.clear();
    pack_name.clear();
    pack_has_presets = false;
}

// BuildExport: copies the stores' tags whose key `allowed` accepts (no
// filter when it accepts all) into the pack.
fn build_pack<F>(include_labels: bool, include_colors: bool, include_notes: bool, include_presets: bool, name: const u8[:]) {
    clear_pack();
    pack_name.append(trim(name));
    fn copy_tags(from: const TextMap&, to: TextMap&) {
        map_each(from) { k, v => if !is_blank(k) && !is_blank(v) && !is_rooted(k) && F(k) { map_put(to, k, v); } };
    }
    if include_labels { copy_tags(labels, pack_labels); }
    if include_colors { copy_tags(colors, pack_colors); }
    if include_notes { copy_tags(notes, pack_notes); }
    if include_presets && presets.len > 0 { pack_presets.append(presets); pack_has_presets = true; }
}

fn pack_total() -> i64 { pack_labels.count + pack_colors.count + pack_notes.count + pack_presets.len }

fn write_pack_map(out: u8[>..]&, key: const u8[:], m: const TextMap&) {
    indent(out, 1);
    write_key(out, key);
    if m.count == 0 { out.append("null"); } else { write_map(out, m, 1); }
}

fn pack_json() -> u8[>..] {
    var out: u8[>..] = [];
    out.push('{');
    indent(out, 1); write_key(out, "FormatVersion"); json::format_int(out, TAG_PACK_FORMAT_VERSION); out.push(',');
    indent(out, 1); write_key(out, "Name"); write_opt_string(out, pack_name); out.push(',');
    write_pack_map(out, "Labels", pack_labels); out.push(',');
    write_pack_map(out, "Colors", pack_colors); out.push(',');
    write_pack_map(out, "Notes", pack_notes); out.push(',');
    indent(out, 1); write_key(out, "Presets");
    if !pack_has_presets { out.append("null"); }
    else {
        out.push('[');
        for p, n in pack_presets {
            if n > 0 { out.push(','); }
            indent(out, 2);
            out.push('{');
            indent(out, 3); write_key(out, "Id"); json::format_string(out, p.id); out.push(',');
            indent(out, 3); write_key(out, "Name"); json::format_string(out, p.name); out.push(',');
            indent(out, 3); write_key(out, "RenamePattern"); write_opt_string(out, p.rename); out.push(',');
            indent(out, 3); write_key(out, "ColorHex"); write_opt_string(out, p.color); out.push(',');
            indent(out, 3); write_key(out, "Keybind"); write_opt_string(out, p.keybind);
            indent(out, 2);
            out.push('}');
        }
        indent(out, 1);
        out.push(']');
    }
    indent(out, 0);
    out.push('}');
    return out;
}

fn save_pack(path: const u8[:]) -> bool { write_file(path, pack_json()) }

// LoadFromFile: false when the file cannot be read or is not a JSON object.
fn load_pack(path: const u8[:]) -> bool {
    clear_pack();
    var text: u8[>..] = [];
    guard read_file(path, text) else { return false; }
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(text, doc, decoded);
    guard root else { return false; }
    let is_object = match root.val { Obj => true, _ => false };
    guard is_object else { return false; }
    pack_name.append(json_string(root, "Name"));
    read_map(json::member(root, "Labels"), pack_labels);
    read_map(json::member(root, "Colors"), pack_colors);
    read_map(json::member(root, "Notes"), pack_notes);
    let ps = json::member(root, "Presets");
    if ps { read_presets(ps, pack_presets); pack_has_presets = true; }
    return true;
}

struct ImportCounts { labels: i64, colors: i64, notes: i64, presets: i64 }

// ApplyImport.
fn apply_pack(overwrite: bool, do_labels: bool, do_colors: bool, do_notes: bool, do_presets: bool) -> ImportCounts {
    var c = ImportCounts { labels: 0, colors: 0, notes: 0, presets: 0 };
    if do_labels {
        c.labels = import_tags(labels, pack_labels, overwrite, true);
        if c.labels > 0 { save_file("labels.json", map_json(labels)); }
    }
    if do_colors {
        c.colors = import_tags(colors, pack_colors, overwrite, false);
        if c.colors > 0 { save_file("colors.json", map_json(colors)); }
    }
    if do_notes {
        c.notes = import_tags(notes, pack_notes, overwrite, false);
        if c.notes > 0 { save_file("notes.json", map_json(notes)); }
    }
    if c.labels + c.colors + c.notes > 0 { tags_version++; }
    if do_presets {
        for p in pack_presets {
            if is_blank(p.name) { continue; }
            var existing = -1;
            for q, i in presets { if (q.id == p.id) || eq_ci(q.name, p.name) { existing = i; break; } }
            if existing >= 0 && !overwrite { continue; }
            var save = p;
            if existing >= 0 {
                save.id.clear();
                save.id.append(presets[existing].id);
            } else if is_blank(p.id) {
                save.id.clear();
                save.id.append(new_preset_id());
            }
            add_or_update_preset(save);
            c.presets++;
        }
    }
    return c;
}
