// PresetStore (presets.json): named rename patterns and color actions,
// each with an optional key combination.

import std;
import json;
import gui.stores.textmap;
import gui.stores.keys;
namespace stores;

let CLEAR_COLOR_TOKEN = "CLEAR";

let COLOR_NAMES: const (const u8[:])[7] = ["Red", "Orange", "Yellow", "Green", "Blue", "Purple", "Pink"];
let COLOR_HEXES: const (const u8[:])[7] = ["#EF4444", "#F59E0B", "#EAB308", "#22C55E", "#3B82F6", "#A855F7", "#EC4899"];

// Empty strings are the C# nulls.
struct Preset { id: u8[..64], name: u8[..128], rename: u8[..256], color: u8[..16], keybind: u8[..64] }

var presets: Preset[>..];
var presets_version: i64 = 1;

fn preset(id: const u8[:], name: const u8[:], rename: const u8[:], color: const u8[:], keybind: const u8[:]) -> Preset {
    var p = Preset { id: [], name: [], rename: [], color: [], keybind: [] };
    p.id.append(id[..min(id.len, 64)]);
    p.name.append(name[..min(name.len, 128)]);
    p.rename.append(rename[..min(rename.len, 256)]);
    p.color.append(color[..min(color.len, 16)]);
    p.keybind.append(keybind[..min(keybind.len, 64)]);
    return p;
}

fn preset_index(id: const u8[:]) -> i64 {
    for p, i in presets { if p.id == id { return i; } }
    return -1;
}

fn add_or_update_preset(p: Preset) {
    let i = preset_index(p.id);
    if i >= 0 { presets[i] = p; } else { presets.push(p); }
    save_presets();
    presets_version++;
}

fn delete_preset(id: const u8[:]) -> bool {
    let i = preset_index(id);
    if i < 0 { return false; }
    remove_at(presets, i);
    save_presets();
    presets_version++;
    return true;
}

// Guid.NewGuid().ToString("N")[..8]: eight random hex digits.
fn new_preset_id() -> u8[>..] {
    var raw: u8[4] = [0; 4];
    if !random_bytes(raw) { let s = random_seed(); for i in 4 { raw[i] = ((s >> (8 * i)) & 0xff) as! u8; } }
    var out: u8[>..] = [];
    for b in raw { format_uint(out, b, 16, 2, '0'); }
    return out;
}

fn color_swatch_hex(p: const Preset&) -> const u8[:] {
    if p.color.len == 0 || p.color == CLEAR_COLOR_TOKEN { return p.color[0..0]; }
    return p.color;
}

// FormatKeybind: "Ctrl+Alt+Shift+Key", digits as 0-9, other keys by name.
fn format_keybind(avalonia_key_name: const u8[:], ctrl: bool, alt: bool, shift: bool) -> u8[>..] {
    var out: u8[>..] = [];
    if ctrl { out.append("Ctrl+"); }
    if alt { out.append("Alt+"); }
    if shift { out.append("Shift+"); }
    let k = avalonia_key_name;
    if k.len == 2 && k[0] == 'D' && is_digit_name(k[1..]) { out.append(k[1..]); } else { out.append(k); }
    return out;
}

struct Keybind { sdl: u8[..32], ctrl: bool, alt: bool, shift: bool, ok: bool }

// The parts of a keybind string, as Matches reads them.
fn parse_keybind(text: const u8[:]) -> Keybind {
    var kb = Keybind { sdl: [], ctrl: false, alt: false, shift: false, ok: false };
    if is_blank(text) { return kb; }
    var token: const u8[:] = text[0..0];
    for raw in split(text, '+') {
        let part = trim(raw);
        if part.len == 0 { continue; }
        if eq_ci(part, "Ctrl") || eq_ci(part, "Control") { kb.ctrl = true; }
        else if eq_ci(part, "Alt") { kb.alt = true; }
        else if eq_ci(part, "Shift") { kb.shift = true; }
        else { token = part; }
    }
    if token.len == 0 { return kb; }
    let name = sdl_key(token);
    if name.len == 0 || name.len > 32 { return kb; }
    kb.sdl.append(name);
    kb.ok = true;
    return kb;
}

fn save_presets() {
    var out: u8[>..] = [];
    if presets.len == 0 { out.append("[]"); }
    else {
        out.push('[');
        for p, n in presets {
            if n > 0 { out.push(','); }
            indent(out, 1);
            out.push('{');
            indent(out, 2); write_key(out, "Id"); json::format_string(out, p.id); out.push(',');
            indent(out, 2); write_key(out, "Name"); json::format_string(out, p.name); out.push(',');
            indent(out, 2); write_key(out, "RenamePattern"); write_opt_string(out, p.rename); out.push(',');
            indent(out, 2); write_key(out, "ColorHex"); write_opt_string(out, p.color); out.push(',');
            indent(out, 2); write_key(out, "Keybind"); write_opt_string(out, p.keybind);
            indent(out, 1);
            out.push('}');
        }
        indent(out, 0);
        out.push(']');
    }
    save_file("presets.json", out);
}

// Reads presets from a JSON array node, skipping those without an id or name.
fn read_presets(node: json::Node?, out: Preset[>..]&) {
    guard node else { return; }
    json::each(node) { n =>
        let id = json_string(n, "Id");
        let name = json_string(n, "Name");
        if !is_blank(id) && !is_blank(name) {
            out.push(preset(id, name, json_string(n, "RenamePattern"), json_string(n, "ColorHex"), json_string(n, "Keybind")));
        }
    };
}

fn load_presets() {
    presets.clear();
    var text: u8[>..] = [];
    if load_file("presets.json", text) {
        var doc: json::Node[>..] = [];
        var decoded: u8[>..] = [];
        let root, err = json::parse(text, doc, decoded);
        read_presets(root, presets);
    }
    presets_version++;
}
