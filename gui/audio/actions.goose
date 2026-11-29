// What the Audio and Radio context menus and the preview's title buttons
// do: the Explorer's row actions (gui/explorer/actions.goose) applied to
// index rows, the shared Favorite dialog under purposes of our own, the
// viewer, Reveal in Archive, and the WAV save pickers.

import std;
import os;
import gfx;
import ui;
import gui.theme;
import gui.game;
import gui.dialog;
import gui.app_hooks;
import gui.stores.favorites;
import gui.stores.presets;
import gui.dialogs.common;
import gui.dialogs.favorite;
import gui.dialogs.presets;
import gui.explorer.rows;
import gui.explorer.actions;
import core.fsutil;
import core.index.game_index;
import gui.audio.text;
import gui.audio.rows;
import gui.audio.player;
import gui.audio.pane;
namespace audioplay;

// Purposes for dialogs::open_favorite, apart from the Explorer's 1..4.
let P_AUDIO_RENAME = 301;
let P_AUDIO_BATCH = 302;
let P_AUDIO_FAVORITE = 303;

// What the open file picker is for.
let MY_PICK_NONE = 0;
let MY_PICK_WAV = 1;
let MY_PICK_STATION = 2;

var act_pending: explorer::Row[>..];
var my_pick = MY_PICK_NONE;
// Set when the station-export folder was picked, for the radio to take.
var station_folder: u8[>..];
var station_folder_ready = false;
// Which expanding item of the context menu is open: 0 none, 1 colors, 2 presets.
var menu_expand = 0;

fn entry_row(row: i64) -> explorer::Row { explorer::Row { kind: explorer::RK_ENTRY, ref: row } }

fn push_action_row(out: explorer::Row[>..]&, row: i64) { if row >= 0 { out.push(entry_row(row)); } }

// RenameSelectedAsync: several rows get the batch rename, one the rename.
fn open_rename(rows: const explorer::Row[:]) {
    guard rows.len > 0 else { return; }
    act_pending.clear();
    act_pending.append(rows);
    if rows.len > 1 {
        dialogs::open_batch_rename(P_AUDIO_BATCH, rows.len, n0(rows.len));
        return;
    }
    let key = explorer::row_key_text(rows[0]);
    let name = explorer::row_name_text(rows[0]);
    let packed, fav = stores::favorite(key);
    let current = if fav { stores::fav_field(packed, stores::FAV_LABEL) } else { stores::label_of(key) };
    let has_custom = trim(current).len > 0 && current != name;
    dialogs::open_rename(P_AUDIO_RENAME, current, name, has_custom);
}

// FavoriteRowAsync.
fn open_favorite(r: explorer::Row) {
    let key = explorer::row_key_text(r);
    guard key.len > 0 else { return; }
    let name = explorer::row_name_text(r);
    let packed, fav = stores::favorite(key);
    let label = stores::label_of(key);
    let initial = if fav { stores::fav_field(packed, stores::FAV_LABEL) } else if label.len > 0 { label } else { name[..] };
    act_pending.clear();
    act_pending.push(r);
    dialogs::open_favorite(P_AUDIO_FAVORITE, initial, name, fav);
}

fn unfavorite(r: explorer::Row) { explorer::remove_favorite(r); }

// MainViewModel.Open: the viewer window, the preview stopped first.
fn open_row(row: i64) {
    guard row >= 0 else { return; }
    stop();
    hooks::open_entry(row);
}

fn reveal_row(row: i64) { if row >= 0 { explorer::reveal(entry_row(row)); } }

// ExportAudioPreviewWavAsync: a save picker for the preview's track.
fn ask_export_wav() {
    guard has_track() && my_pick == MY_PICK_NONE else { return; }
    var name: u8[>..] = [];
    suggested_wav_name(name);
    var home: u8[>..] = [];
    env("HOME", home);
    var start: u8[>..] = [];
    fsutil::join(start, home, name);
    if dialog::save_file(start, "WAV audio", "wav") { my_pick = MY_PICK_WAV; }
}

// ExportRadioStationWavsAsync's folder picker.
fn ask_station_folder() {
    guard my_pick == MY_PICK_NONE else { return; }
    var start: u8[>..] = [];
    env("HOME", start);
    if dialog::open_folder(start) { my_pick = MY_PICK_STATION; }
}

// The preview pane's title buttons, for a page that shows it.
fn pane_requests() {
    if want_export { ask_export_wav(); }
    if want_favorite && open {
        let r = row_of_current();
        if r >= 0 { open_favorite(entry_row(r)); }
    }
}

// The index row of the entry the preview shows, or -1 for a nested AWC.
fn row_of_current() -> i64 {
    guard current.name_len > 0 else { return -1; }
    let a = game::ix.archives[current.archive];
    for k in a.first_entry..a.first_entry + a.entry_count {
        if game::ix.entries[k].offset == current.offset { return k; }
    }
    return -1;
}

// Each frame: the Favorite dialog's answers and the picker's.
fn actions_tick(ctx: ui::Context) {
    let a, got = dialogs::take_favorite(P_AUDIO_RENAME);
    if got && act_pending.len == 1 {
        if a == dialogs::FAV_SAVE { explorer::set_custom_label(act_pending[0], dialogs::fav_label); }
        else if a == dialogs::FAV_REMOVE { explorer::set_custom_label(act_pending[0], ""); }
    }
    let b, got_b = dialogs::take_favorite(P_AUDIO_BATCH);
    if got_b {
        if b == dialogs::FAV_SAVE { explorer::batch_rename(act_pending, dialogs::fav_label); }
        else if b == dialogs::FAV_REMOVE { explorer::batch_rename(act_pending, ""); }
    }
    let f, got_f = dialogs::take_favorite(P_AUDIO_FAVORITE);
    if got_f && act_pending.len == 1 {
        if f == dialogs::FAV_SAVE { explorer::set_favorite(act_pending[0], dialogs::fav_label); }
        else if f == dialogs::FAV_REMOVE { explorer::remove_favorite(act_pending[0]); }
    }
    if open && is_favorite_stale() { refresh_title(); }
    guard my_pick != MY_PICK_NONE else { return; }
    var path: u8[>..] = [];
    let r = dialog::poll(path);
    if r == 0 { return; }
    let purpose = my_pick;
    my_pick = MY_PICK_NONE;
    if r < 0 { return; }
    if purpose == MY_PICK_WAV { export_selected_wav(path); }
    if purpose == MY_PICK_STATION {
        station_folder.clear();
        station_folder.append(path);
        station_folder_ready = true;
    }
}

// The context menu's Set Color and Apply Preset: each opens in place, its
// items applied to `rows` (SelectedActionRows).
fn tag_menu_items(ctx: ui::Context, rows: const explorer::Row[:]) {
    ui::layout_row_dynamic(ctx, 22.0, 1);
    var colors_open = menu_expand == 1;
    if ui::selectable_label(ctx, "Set Color", ui::TEXT_LEFT, colors_open) { menu_expand = if colors_open { 1 } else { 0 }; }
    if menu_expand == 1 {
        for name, i in stores::COLOR_NAMES {
            let b = ui::widget_bounds(ctx);
            let hex = str(stores::COLOR_HEXES[i]);
            if ui::contextual_item_label(ctx, str("      ", name), ui::TEXT_LEFT) { menu_expand = 0; explorer::set_color(rows, hex); }
            let c, ok = parse_hex_color(hex);
            ui::fill_rect(ctx, ui::rect(b.x + 8.0, b.y + b.h * 0.5 - 5.0, 10.0, 10.0), 2.0, color_of(c, 255));
        }
        if ui::contextual_item_label(ctx, "      Clear Color", ui::TEXT_LEFT) { menu_expand = 0; explorer::set_color(rows, ""); }
    }
    var presets_open = menu_expand == 2;
    if ui::selectable_label(ctx, "Apply Preset", ui::TEXT_LEFT, presets_open) { menu_expand = if presets_open { 2 } else { 0 }; }
    if menu_expand == 2 {
        if stores::presets.len == 0 {
            ui::widget_disable_begin(ctx);
            ui::contextual_item_label(ctx, "      (No presets yet)", ui::TEXT_LEFT);
            ui::widget_disable_end(ctx);
        }
        for p in stores::presets {
            var label: u8[>..] = [];
            format(label, "      ", p.name);
            if trim(p.keybind).len > 0 { format(label, "  [", p.keybind, "]"); }
            let b = ui::widget_bounds(ctx);
            if ui::contextual_item_label(ctx, label, ui::TEXT_LEFT) { menu_expand = 0; explorer::apply_preset(rows, p); }
            if trim(p.color).len > 0 && p.color != stores::CLEAR_COLOR_TOKEN {
                let c, ok = parse_hex_color(p.color);
                if ok { ui::fill_rect(ctx, ui::rect(b.x + 8.0, b.y + b.h * 0.5 - 5.0, 10.0, 10.0), 2.0, color_of(c, 255)); }
            }
        }
        if ui::contextual_item_label(ctx, "      Manage Presets...", ui::TEXT_LEFT) { menu_expand = 0; dialogs::open_presets(); }
    }
}
