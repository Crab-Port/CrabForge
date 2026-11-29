// Open Game Folder: a path field, Browse (the system picker), and the
// folders opened before. Opening saves lastfolder.txt and the recent list.

import std;
import os;
import ui;
import gui.theme;
import gui.icons;
import gui.game;
import gui.dialog;
import gui.stores.settings_stores;
import gui.dialogs.common;
namespace dialogs;

var of_path: u8[..512];
var of_recent: u8[>..];
var of_error: u8[..256];
var of_browsing = false;
// Index right after opening (the first-launch "Select Folder & Scan").
var of_scan_after = false;

fn open_folder_dialog(scan_after: bool) {
    of_scan_after = scan_after;
    of_recent = stores::recent_folders();
    let last = stores::last_folder();
    if of_recent.len == 0 && last.len > 0 { format(of_recent, last, "\n"); }
    of_path.clear();
    let start = if game::root.len > 0 { str(game::root) } else { str(last) };
    of_path.append(start[..min(start.len, 512)]);
    of_error.clear();
    open(OPEN_FOLDER);
}

var picker_open = false;
var picker_scan_after = false;

// File > Open Game Folder: the system's folder picker, or this dialog when
// it cannot open one.
fn pick_game_folder(scan_after: bool) {
    if picker_open { return; }
    let start = if game::root.len > 0 { str(game::root) } else { stores::last_folder() };
    if dialog::open_folder(start) {
        picker_open = true;
        picker_scan_after = scan_after;
        return;
    }
    open_folder_dialog(scan_after);
}

// Each frame while the picker is open: opens what it chose.
fn poll_folder_picker() {
    if !picker_open { return; }
    var path: u8[>..] = [];
    let r = dialog::poll(path);
    if r == 0 { return; }
    picker_open = false;
    if r > 0 && !open_game_folder(path, picker_scan_after) { game::set_status("Pick a folder on a local or mapped drive."); }
}

// OpenGameFolderAsync.
fn open_game_folder(path: const u8[:], scan_after: bool) -> bool {
    let p = trim(path);
    if !is_dir(p) { return false; }
    stores::save_last_folder(p);
    stores::add_recent_folder(p);
    game::open_folder(p);
    if scan_after && game::ix.entries.len == 0 { game::start_indexing(); }
    return true;
}

fn try_open(ctx: ui::Context, path: const u8[:]) {
    if open_game_folder(path, of_scan_after) { close(ctx); return; }
    of_error.clear();
    let e = str("Not a folder: ", trim(path));
    of_error.append(e[..min(e.len, 256)]);
}

fn draw_open_folder(ctx: ui::Context, w: f32, h: f32) {
    let dw: f32 = 560.0;
    let dh: f32 = 380.0;
    if of_browsing {
        var picked: u8[>..] = [];
        let r = dialog::poll(picked);
        if r != 0 { of_browsing = false; }
        if r > 0 { of_path.clear(); of_path.append(picked[..min(picked.len, 512)]); }
    }
    if !begin(ctx, "Game folder (contains the .rpf archives)", w, h, dw, dh) { end_closed(ctx); return; }
    ui::layout_row_dynamic(ctx, 20.0, 1);
    bold(ctx, "Folder");
    ui::layout_row_begin(ctx, ui::STATIC, 28.0, 2);
    ui::layout_row_push(ctx, dw - 130.0);
    let state = field(ctx, of_path);
    ui::layout_row_push(ctx, 92.0);
    if ui::button_label(ctx, "Browse...") && !of_browsing { of_browsing = dialog::open_folder(of_path); }
    ui::layout_row_end(ctx);
    ui::layout_row_dynamic(ctx, 20.0, 1);
    if of_error.len > 0 { ui::label_colored(ctx, of_error, ui::TEXT_LEFT, ui::rgb_hex("#EF4444")); } else { ui::spacing(ctx, 1); }
    ui::layout_row_dynamic(ctx, 20.0, 1);
    subtle(ctx, "Recent folders");
    ui::layout_row_dynamic(ctx, dh - 190.0, 1);
    if ui::group_begin(ctx, "recent_folders", ui::WINDOW_BORDER) {
        ui::layout_row_dynamic(ctx, 22.0, 1);
        var any = false;
        each_split(of_recent, '\n') {
            if it.len > 0 {
                any = true;
                if ui::select_label(ctx, str(icons::FOLDER, "  ", it), ui::TEXT_LEFT, trim(of_path) == it) {
                    of_path.clear();
                    of_path.append(it[..min(it.len, 512)]);
                }
            }
        };
        if !any { subtle(ctx, "No folder opened yet."); }
        ui::group_end(ctx);
    }
    let labels = ["Cancel", "Open"];
    let b = right_buttons(ctx, dw, "", labels);
    if b == 1 || committed(state) { try_open(ctx, of_path); }
    else if b == 0 || escape() { close(ctx); }
    end(ctx);
}
