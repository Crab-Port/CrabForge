// Where the GUI keeps its files (favorites.json, keybindings.json, thumbs/,
// volume.txt, ...): %LOCALAPPDATA%\CrabForge on Windows, $XDG_DATA_HOME or
// ~/.local/share/CrabForge elsewhere. The fork promised existing RageForge
// data keeps working, so a file missing from CrabForge is read from the old
// RageForge folder; writes always go to CrabForge.

import std;
import os;
import core.fsutil;
namespace settings;

// Set by test programs to a scratch folder, so tests never touch a real
// profile whatever the environment says.
var base_override: u8[>..];

fn base(out: u8[>..]&) {
    if base_override.len > 0 { out.append(base_override); return; }
    if env("LOCALAPPDATA", out) && out.len > 0 { return; }
    out.clear();
    if env("XDG_DATA_HOME", out) && out.len > 0 && out[0] == '/' { return; }
    out.clear();
    env("HOME", out);
    out.append("/.local/share");
}

fn app_dir(out: u8[>..]&, app: const u8[:]) {
    var b: u8[>..] = [];
    base(b);
    fsutil::join(out, b, app);
}

// The path to write `name` to, its folder created.
fn write_path(name: const u8[:]) -> u8[>..] {
    var dir: u8[>..] = [];
    app_dir(dir, "CrabForge");
    make_dir(dir);
    var out: u8[>..] = [];
    fsutil::join(out, dir, name);
    return out;
}

// The path to read `name` from: CrabForge's copy, else the old RageForge one.
fn read_path(name: const u8[:]) -> u8[>..] {
    var dir: u8[>..] = [];
    app_dir(dir, "CrabForge");
    var out: u8[>..] = [];
    fsutil::join(out, dir, name);
    if file_exists(out) || is_dir(out) { return out; }
    var old_dir: u8[>..] = [];
    app_dir(old_dir, "RageForge");
    var old: u8[>..] = [];
    fsutil::join(old, old_dir, name);
    if file_exists(old) || is_dir(old) {
        out.clear();
        out.append(old);
    }
    return out;
}

fn load(name: const u8[:], out: u8[>..]&) -> bool { read_file(read_path(name), out) }
fn save(name: const u8[:], data: const u8[:]) -> bool { write_file_atomic(write_path(name), data) }
