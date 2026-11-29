// The system's file and folder pickers (native/dialog.c). Asynchronous and
// one at a time: open one, then poll each frame until it answers.

import std;
namespace dialog;

extern fn cf_dialog(kind: i32, start: const u8&, name: const u8&, pattern: const u8&) -> i32;
extern fn cf_dialog_poll(out: u8&, cap: i64) -> i32;

fn open_kind(kind: i32, start: const u8[:], name: const u8[:], pattern: const u8[:]) -> bool {
    var z: u8[>..] = [];
    z.append(start);
    z.push(0);
    let s = z.len;
    z.append(name);
    z.push(0);
    let p = z.len;
    z.append(pattern);
    z.push(0);
    return cf_dialog(kind, z[0], z[s], z[p]) != 0;
}

// Each returns false when a dialog is already open. `start` is a folder or
// (for save) a suggested file path; `pattern` lists extensions, "wav;wave".
fn open_folder(start: const u8[:]) -> bool { open_kind(0, start, "", "") }
fn open_file(start: const u8[:], name: const u8[:] = "", pattern: const u8[:] = "") -> bool { open_kind(1, start, name, pattern) }
fn save_file(start: const u8[:], name: const u8[:] = "", pattern: const u8[:] = "") -> bool { open_kind(2, start, name, pattern) }

// 1 and the chosen path, -1 when cancelled, 0 while still open (or none).
fn poll(out: u8[>..]&) -> i64 {
    var buf: u8[4096] = [0; 4096];
    let n = cf_dialog_poll(buf[0], 4096);
    if n > 0 { out.append(buf[..n]); return 1; }
    return if n < 0 { -1 } else { 0 };
}
