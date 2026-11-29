// The system folder picker (native/dialog.c). Asynchronous: open it, then
// poll each frame until it answers.

import std;
namespace dialog;

extern fn cf_folder_dialog(start: const u8&) -> i32;
extern fn cf_folder_dialog_poll(out: u8&, cap: i64) -> i32;

// False when a dialog is already open.
fn open_folder(start: const u8[:]) -> bool {
    var z: u8[>..] = [];
    z.append(start);
    z.push(0);
    return cf_folder_dialog(z[0]) != 0;
}

// 1 and the folder when chosen, -1 when cancelled, 0 while still open.
fn poll(out: u8[>..]&) -> i64 {
    var buf: u8[4096] = [0; 4096];
    let n = cf_folder_dialog_poll(buf[0], 4096);
    if n > 0 { out.append(buf[..n]); return 1; }
    return if n < 0 { -1 } else { 0 };
}
