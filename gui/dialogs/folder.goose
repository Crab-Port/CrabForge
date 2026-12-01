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
import gui.gate;
import gui.dialogs.common;
namespace dialogs;

var of_path: u8[..256];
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
    of_path.append(start[..min(start.len, 256)]);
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

// Not in the C#, which only had the system's picker: a path box with
// Browse, the folders opened before, Cancel and Open, laid out as its
// dialogs were (Margin 16, Spacing 12).
fn draw_open_folder(ctx: ui::Context, w: f32, h: f32) {
    let dw: f32 = 560.0;
    let dh: f32 = 380.0;
    if of_browsing {
        var picked: u8[>..] = [];
        let r = dialog::poll(picked);
        if r != 0 { of_browsing = false; }
        if r > 0 { of_path.clear(); of_path.append(picked[..min(picked.len, 256)]); }
    }
    if !begin_fixed(ctx, "Game folder (contains the .rpf archives)", w, h, dw, dh) { end_closed(ctx); return; }
    var s = stack(ctx, 16.0, 16.0, dw, 12.0);
    text_row(ctx, s, "Folder", theme::fonts.bold, theme::pal.text);
    let browse_w = theme::button_w(theme::COMPACT, "", "Browse...");
    row(ctx, s, 26.0);
    at(ctx, s, 0.0, 1.0, s.w - browse_w - 6.0, 24.0);
    let state = field(ctx, of_path, "");
    at(ctx, s, s.w - browse_w, 0.0, browse_w, 26.0);
    if theme::compact(ctx, "", "Browse...", "", true) && !of_browsing { of_browsing = dialog::open_folder(of_path); }
    row_end(ctx);
    if of_error.len > 0 { text_row(ctx, s, of_error, theme::fonts.text, theme::hex(RED)); }
    text_row(ctx, s, "Recent folders", theme::fonts.text, theme::pal.subtle);
    let list_h = max(60.0, dh - s.y - 12.0 - 12.0 - theme::DIALOG.h - 16.0);
    let row_h = ui::info(theme::fonts.text).height + 10.0;
    row(ctx, s, list_h);
    at(ctx, s, 0.0, 0.0, s.w, list_h);
    var st = ui::style(ctx);
    st.window.group_padding = float2 { 1.0, 1.0 };
    ui::push_style(ctx, st);
    if ui::group_begin(ctx, "recent_folders", 0) {
        var any = false;
        each_split(of_recent, '\n') {
            if it.len > 0 {
                any = true;
                ui::layout_row_dynamic(ctx, row_h, 1);
                let rs, r = ui::widget(ctx);
                if rs != ui::WIDGET_INVALID {
                    let live = rs == ui::WIDGET_VALID;
                    theme::row_fill(ctx, r, trim(of_path) == it, live && gate::hovering(ctx, r), false);
                    theme::icon_at(ctx, r.x + 8.0, r, icons::FOLDER, theme::pal.glyph);
                    var t: u8[>..] = [];
                    fit_text(t, theme::fonts.text, it, r.w - 37.0);
                    theme::text_at(ctx, r.x + 29.0, r, t, theme::fonts.text, theme::pal.text);
                    if live && gate::click_in(ctx, ui::BUTTON_LEFT, r) {
                        of_path.clear();
                        of_path.append(it[..min(it.len, 256)]);
                    }
                }
            }
        };
        if !any {
            ui::layout_row_dynamic(ctx, row_h, 1);
            let rs, r = ui::widget(ctx);
            if rs != ui::WIDGET_INVALID { theme::text_at(ctx, r.x + 8.0, r, "No folder opened yet.", theme::fonts.text, theme::pal.subtle); }
        }
        ui::group_end(ctx);
    }
    ui::pop_style(ctx);
    at(ctx, s, 0.0, 0.0, s.w, list_h);
    outline(ctx);
    row_end(ctx);
    let labels = ["Cancel", "Open"];
    let b = button_row(ctx, s, 0.0, "", labels, true);
    if b == 1 || committed(state) { try_open(ctx, of_path); }
    else if b == 0 || escape() { close(ctx); }
    end(ctx);
}
