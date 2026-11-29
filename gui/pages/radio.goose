// The Radio page (MainWindow.axaml's IsRadioMode panel): bank groups and
// stations on the left; banks, songs or a station's playlist on the right;
// the shared audio preview beside them while it is open. The data is
// gui/radio/model.goose.

import std;
import gfx;
import ui;
import gui.gate;
import gui.theme;
import gui.icons;
import gui.game;
import core.index.game_index;
import gui.explorer.rows;
import gui.audio.text;
import gui.audio.rows;
import gui.audio.widgets;
import gui.audio.meta_cache;
import gui.audio.player;
import gui.audio.pane;
import gui.audio.actions;
import gui.radio.types;
import gui.radio.model;
namespace radioview;

let PANE_W: f32 = 340.0;
let LEFT_W: f32 = 260.0;
// Type | Tracks | Length | Size | Archive, right to left.
let BANK_COLS: f32[5] = [155.0, 78.0, 64.0, 58.0, 115.0];
// Artist | Duration | Size | Archive, right to left.
let SONG_COLS: f32[4] = [155.0, 82.0, 70.0, 170.0];
// #, Title (the rest), Artist, Kind, Duration, Size, Archive, left to right.
let TRACK_COLS: f32[7] = [40.0, 0.0, 170.0, 64.0, 70.0, 82.0, 155.0];

var shown_generation = -1;
var last_frame: i64 = -10;
// Which list has the keys (the C# keyboard focus): FOCUS_* by the last click.
let FOCUS_NONE = 0;
let FOCUS_BANKS = 1;
let FOCUS_SONGS = 2;
let FOCUS_TRACKS = 3;
let FOCUS_STATIONS = 4;
let FOCUS_GROUPS = 5;
var focus = FOCUS_NONE;
// Rows to scroll into view on the next draw, or -1.
var bank_scroll_to: i64 = -1;
var song_scroll_to: i64 = -1;
var track_scroll_to: i64 = -1;
var station_scroll_to: i64 = -1;

// `f` has the keys: the last click went to that list, not the pane.
fn has_keys(f: i64) -> bool { focus == f && !audioplay::pane_has_focus() }

// SetAudioPaneActive(false, focusControl: true): the list on show takes the keys.
fn focus_active_list() {
    focus = if radio::songs_mode { FOCUS_SONGS } else if radio::playlist_mode { FOCUS_TRACKS } else { FOCUS_BANKS };
}

// The position of `row` in `view`, or -1.
fn position(view: const i64[:], row: i64) -> i64 {
    for f, k in view { if f == row { return k; } }
    return -1;
}

// StepRadioBank / StepRadioSong: the next one (the first or last when none
// is) in the list as shown.
fn stepped(view: const i64[:], current: i64, delta: i64) -> i64 {
    let cur = position(view, current);
    return if cur < 0 { if delta > 0 { 0 } else { view.len - 1 } } else { clamp(cur + delta, 0, view.len - 1) };
}

// The bank at position `k` of the bank list selected alone, and shown.
fn take_bank(k: i64) {
    let target = radio::bank_view[k];
    for f in radio::bank_view { radio::banks[f].mark = false; }
    radio::banks[target].mark = true;
    radio::bank_anchor = target;
    radio::set_bank(target);
    bank_scroll_to = k;
}

fn step_bank(delta: i64) {
    guard radio::bank_view.len > 0 else { return; }
    take_bank(stepped(radio::bank_view, radio::selected_bank, delta));
}

// In Radio mode the song's bank loads in the preview (MainViewModel's
// SelectedSong handler); elsewhere only the selection moves.
fn step_song(delta: i64, in_radio: bool) {
    guard radio::song_view.len > 0 else { return; }
    let k = stepped(radio::song_view, radio::selected_song, delta);
    if in_radio { radio::set_song(radio::song_view[k]); } else { radio::selected_song = radio::song_view[k]; }
    song_scroll_to = k;
}

// Avalonia's ListBox Up/Down: the neighbour of the selected row, the
// first row when none is.
fn arrowed(view: const i64[:], current: i64, delta: i64) -> i64 {
    let cur = position(view, current);
    return if cur < 0 { 0 } else { clamp(cur + delta, 0, view.len - 1) };
}

// The arrows of the list that has the keys.
fn list_arrow(delta: i64) {
    if focus == FOCUS_BANKS && radio::bank_view.len > 0 {
        take_bank(arrowed(radio::bank_view, radio::selected_bank, delta));
    } else if focus == FOCUS_SONGS && radio::song_view.len > 0 {
        song_scroll_to = arrowed(radio::song_view, radio::selected_song, delta);
        radio::set_song(radio::song_view[song_scroll_to]);
    } else if focus == FOCUS_TRACKS && radio::playlist_view.len > 0 {
        track_scroll_to = arrowed(radio::playlist_view, radio::selected_track, delta);
        radio::set_track(radio::playlist_view[track_scroll_to]);
    } else if focus == FOCUS_STATIONS && radio::station_view.len > 0 {
        radio::set_station(radio::station_view[arrowed(radio::station_view, radio::selected_station, delta)]);
        station_scroll_to = position(radio::station_view, radio::selected_station);
    }
}

fn draw(ctx: ui::Context, w: f32, h: f32) {
    if last_frame < audioplay::frame_no - 1 || shown_generation != game::generation { activate(); }
    last_frame = audioplay::frame_no;
    radio::tick();
    audioplay::actions_tick(ctx);
    if audioplay::station_folder_ready {
        audioplay::station_folder_ready = false;
        radio::export_station(audioplay::station_folder);
    }

    let pane = audioplay::is_open();
    let right_w, row_h = audioplay::page_columns(ctx, w, h, LEFT_W, if pane { PANE_W } else { 0.0 });
    ui::layout_row_begin(ctx, ui::STATIC, row_h, if pane { 3 } else { 2 });
    ui::layout_row_push(ctx, LEFT_W);
    if ui::group_begin(ctx, "radio-left", ui::WINDOW_NO_SCROLLBAR) {
        left(ctx, LEFT_W - 8.0, row_h - 8.0);
        ui::group_end(ctx);
    }
    ui::layout_row_push(ctx, right_w);
    if ui::group_begin(ctx, "radio-right", ui::WINDOW_NO_SCROLLBAR) {
        let region = ui::window_get_content_region(ctx);
        if radio::playlist_mode { playlist(ctx, right_w - 8.0, row_h - 8.0); }
        else if radio::songs_mode { songs(ctx, right_w - 8.0, row_h - 8.0); }
        else { banks(ctx, right_w - 8.0, row_h - 8.0); }
        // RadioListFocusBar / RadioSongFocusBar: the banks or songs have the keys
        // while the preview is open (the playlist view has no bar).
        if pane && !audioplay::pane_active && !radio::playlist_mode { audioplay::focus_bar(ctx, region); }
        ui::group_end(ctx);
    }
    if pane {
        ui::layout_row_push(ctx, PANE_W);
        if ui::group_begin(ctx, "radio-pane", ui::WINDOW_NO_SCROLLBAR) {
            audioplay::draw_pane(ctx, PANE_W - 8.0, row_h - 8.0);
            audioplay::pane_requests();
            ui::group_end(ctx);
        }
    }
    ui::layout_row_end(ctx);
}

// OnIsRadioModeChanged: Radio.Activate, and the selected bank loads again.
fn activate() {
    shown_generation = game::generation;
    radio::activate();
    if radio::selected_bank >= 0 { radio::open_ref(radio::ref_of_row(radio::banks[radio::selected_bank].row)); }
}

// --- left column ---------------------------------------------------------------

fn left(ctx: ui::Context, w: f32, h: f32) {
    let act = audioplay::scan_header(ctx, w, "Radio Banks",
                                     "Clear the song cache and re-scan radio headers, songs, and nested AWC data",
                                     audioplay::SCAN_RADIO, radio::scan_status);
    if act == 1 { radio::rescan(); }
    if act == 2 { audioplay::scan_cancel(); }
    for node in radio::GROUP_NAMES.len {
        if audioplay::group_row(ctx, radio::group_glyph(node), radio::GROUP_NAMES[node], radio::counts[node],
                                node == radio::group, radio::group_tip(node)) {
            focus = FOCUS_GROUPS;
            audioplay::pane_active = false;
            radio::click_group(node);
        }
    }
    audioplay::separator(ctx);

    ui::layout_row_begin(ctx, ui::STATIC, 22.0, 2);
    ui::layout_row_push(ctx, w - 70.0);
    audioplay::fitted_label_in(ctx, audioplay::bold(ctx), "Stations", theme::pal.text, false);
    ui::layout_row_push(ctx, 62.0);
    audioplay::fitted_label_in(ctx, audioplay::small(ctx), audioplay::n0(radio::stations.len), theme::pal.subtle, true);
    ui::layout_row_end(ctx);
    ui::layout_row_dynamic(ctx, 26.0, 1);
    if audioplay::search_box(ctx, radio::station_search, "Search stations...") { radio::apply_station_filter(); }

    let used = (if audioplay::scanning && audioplay::scan_owner == audioplay::SCAN_RADIO { 64.0 } else { 32.0 }) +
               5.0 * (audioplay::ROW_H + 4.0) + 9.0 + 26.0 + 30.0 + 2.0 * 30.0 + 24.0;
    ui::layout_row_dynamic(ctx, max(40.0, h - used), 1);
    let b = ui::widget_bounds(ctx);
    // RadioStationList's PointerPressed: a press anywhere in it takes the keys from the pane.
    if audioplay::pressed_in(ctx, b) {
        focus = FOCUS_STATIONS;
        audioplay::pane_active = false;
    }
    var clicked = -1;
    var twice = false;
    if station_scroll_to >= 0 {
        audioplay::scroll_into_view(ctx, "radio-stations", b.h, station_scroll_to);
        station_scroll_to = -1;
    }
    let view, open = ui::list_view_begin(ctx, "radio-stations", 0, audioplay::ROW_H as i64, radio::station_view.len);
    if open {
        for k in view.begin..view.end {
            let i = radio::station_view[k];
            let hit = station_row(ctx, i);
            if hit.clicked { clicked = i; }
            if hit.double { twice = true; }
        }
        ui::list_view_end(ctx);
    }
    // Acted on once the loop is done: renaming a bank sorts station_view again.
    if clicked >= 0 {
        radio::set_station(clicked);
        // The station list's Tapped handler: a station without its playlist on show gets it.
        if radio::selected_station >= 0 && !radio::playlist_mode { radio::show_station_playlist(); }
    }
    if twice && radio::can_rename_bank() { radio::rename_bank_to_station(); }
    if gate::hovering(ctx, b) && radio::station_view.len > 0 {
        ui::tooltip(ctx, "Click a station to show its labeled-bank songs or filter banks. Double-click to rename the selected bank.");
    }

    ui::layout_row_dynamic(ctx, 26.0, 1);
    let can = radio::can_rename_bank();
    if !can { theme::disable_begin(ctx); }
    if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, "Rename the selected bank to the selected station name"); }
    if ui::button_label(ctx, "Rename Selected Bank") { radio::rename_bank_to_station(); }
    if !can { theme::disable_end(ctx); }
    let can_host = radio::can_label_bank_as_host();
    if !can_host { theme::disable_begin(ctx); }
    if ui::widget_is_hovered(ctx) {
        ui::tooltip(ctx, "Label the selected bank as host lines for the selected station and add it to that station's Host Lines");
    }
    if ui::button_label(ctx, "Label as Host Lines") { radio::label_bank_as_host(); }
    if !can_host { theme::disable_end(ctx); }
}

fn station_row(ctx: ui::Context, i: i64) -> audioplay::RowHit {
    let s = radio::stations[i];
    let state, r = audioplay::row(ctx);
    guard state != ui::WIDGET_INVALID else { return audioplay::RowHit { .. }; }
    audioplay::paint_row(ctx, state, r, i == radio::selected_station, 0, false);
    var badge: u8[>..] = [];
    var tip: u8[>..] = [];
    if s.track_count > 0 {
        badge.append(audioplay::n0(s.track_count));
        format(tip, audioplay::n0(s.track_count), " station playlist entry/entries");
    } else if s.song_count > 0 {
        badge.append(audioplay::n0(s.song_count));
        format(tip, audioplay::n0(s.song_count), " resolved song(s) in labeled bank(s)");
    } else if s.bank_count > 0 {
        badge.append(audioplay::n0(s.bank_count));
        format(tip, audioplay::n0(s.bank_count), " labeled bank(s)");
    }
    var bw: f32 = 0.0;
    if badge.len > 0 {
        bw = ui::text_width(audioplay::mono(ctx), badge) + 12.0;
        let pill = ui::rect(r.x + r.w - bw - 4.0, r.y + 3.0, bw, r.h - 6.0);
        ui::fill_rect(ctx, pill, 8.0, theme::pal.border);
        audioplay::cell_in(ctx, audioplay::mono(ctx), r, pill.x, bw, badge, theme::pal.subtle, false);
        if gate::hovering(ctx, pill) { ui::tooltip(ctx, tip); }
        else if state == ui::WIDGET_VALID && gate::hovering(ctx, r) { ui::tooltip(ctx, radio::txt(s.key)); }
    } else if state == ui::WIDGET_VALID && gate::hovering(ctx, r) {
        ui::tooltip(ctx, radio::txt(s.key));
    }
    audioplay::cell(ctx, r, r.x, r.w - bw - 6.0, radio::txt(s.name), theme::pal.text, false);
    return audioplay::hit(ctx, state, r);
}

// --- banks ---------------------------------------------------------------------

fn banks(ctx: ui::Context, w: f32, h: f32) {
    let info_w = ui::text_width(audioplay::small(ctx), radio::list_info) + 12.0;
    ui::layout_row_begin(ctx, ui::STATIC, 26.0, 5);
    ui::layout_row_push(ctx, max(80.0, w - 145.0 - 120.0 - 110.0 - info_w - 20.0));
    if audioplay::search_box(ctx, radio::search, "Filter banks...") { radio::search_edited(); }
    // RadioBankSearchBox's Down: into the list, its first bank selected when none is.
    if audioplay::search_typing && gfx::key_pressed("Down") && radio::bank_view.len > 0 && !gate::keys_blocked() {
        if radio::selected_bank < 0 { take_bank(0); }
        ui::edit_unfocus(ctx);
        focus = FOCUS_BANKS;
        audioplay::pane_active = false;
    }
    ui::layout_row_push(ctx, 145.0);
    // The tooltip goes after the box: Nuklear opens no combo box while a tooltip is up.
    let over_sort = ui::widget_is_hovered(ctx);
    var sort = radio::sort_by;
    if gate::combobox(ctx, radio::SORT_OPTIONS, sort, 22, float2 { 145.0, 120.0 }) { radio::set_sort(sort); }
    if over_sort { ui::tooltip(ctx, "Sort radio banks"); }
    ui::layout_row_push(ctx, 120.0);
    if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, "Hide banks that already have a label, color, or favorite"); }
    if ui::checkbox_label(ctx, "Untagged only", radio::only_untagged) { radio::apply_filter(); }
    ui::layout_row_push(ctx, 110.0);
    if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, "Decode every track of the selected bank to ordered WAV files"); }
    if ui::button_label(ctx, "Export WAVs...") { export_station(); }
    ui::layout_row_push(ctx, info_w);
    audioplay::fitted_label_in(ctx, audioplay::small(ctx), radio::list_info, theme::pal.subtle, false);
    ui::layout_row_end(ctx);

    let hr = audioplay::header_row(ctx);
    var xs: f32[6] = [0.0; 6];
    audioplay::columns(hr, BANK_COLS, xs);
    let names = ["Name", "Archive", "Size", "Length", "Tracks", "Type"];
    let right = [false, false, true, true, true, false];
    for i in 6 {
        let cw = if i == 0 { xs[5] - xs[0] } else { BANK_COLS[i - 1] };
        audioplay::header_cell(ctx, hr, xs[i] + (if i == 0 { 4.0 } else { 0.0 }), cw, names[i], right[i]);
    }

    let list_h = max(40.0, h - 30.0 - hr.h - 12.0);
    ui::layout_row_dynamic(ctx, list_h, 1);
    let bounds = ui::widget_bounds(ctx);
    // RadioBankList's PointerPressed.
    if audioplay::pressed_in(ctx, bounds) {
        focus = FOCUS_BANKS;
        audioplay::pane_active = false;
    }
    if radio::station_filter_empty {
        empty_station_hint(ctx, bounds);
        return;
    }
    if bank_scroll_to >= 0 {
        audioplay::scroll_into_view(ctx, "radio-banks", list_h, bank_scroll_to);
        bank_scroll_to = -1;
    }
    let view, open = ui::list_view_begin(ctx, "radio-banks", 0, audioplay::ROW_H as i64, radio::bank_view.len);
    if open {
        for k in view.begin..view.end { bank_row(ctx, radio::bank_view[k]); }
        ui::list_view_end(ctx);
    }
    if has_keys(FOCUS_BANKS) { bank_keys(ctx); }
    bank_menu(ctx, bounds);
}

// StationFilterEmpty: the hint and Show All Banks, centered over the list.
fn empty_station_hint(ctx: ui::Context, b: ui::Rect) {
    let state, r = ui::widget(ctx);
    guard state != ui::WIDGET_INVALID else { return; }
    let mid = r.y + r.h * 0.5;
    audioplay::cell(ctx, ui::rect(r.x, mid - 34.0, r.w, 22.0), r.x + 24.0, r.w - 48.0, radio::station_filter_hint, theme::pal.subtle, false);
    let bw: f32 = 130.0;
    let br = ui::rect(r.x + (r.w - bw) * 0.5, mid - 4.0, bw, 26.0);
    let over = state == ui::WIDGET_VALID && gate::hovering(ctx, br);
    ui::fill_rect(ctx, br, 4.0, if over { theme::pal.hover } else { theme::pal.card });
    ui::stroke_rect(ctx, br, 4.0, 1.0, theme::pal.border);
    let font = ui::font(ctx);
    let label = "Show All Banks";
    let tw = ui::text_width(font, label);
    ui::draw_text(ctx, ui::rect(br.x + (bw - tw) * 0.5, br.y, tw + 1.0, br.h), label, font, ui::rgba(0, 0, 0, 0), theme::pal.text);
    if over && gate::click_in(ctx, ui::BUTTON_LEFT, br) { radio::set_station(-1); }
}

fn bank_row(ctx: ui::Context, i: i64) {
    let b = radio::banks[i];
    let e = radio::bank_entry(b);
    let state, r = audioplay::row(ctx);
    guard state != ui::WIDGET_INVALID else { return; }
    audioplay::paint_row(ctx, state, r, b.mark || i == radio::selected_bank, b.tags.color, b.tags.has_color);
    var xs: f32[6] = [0.0; 6];
    audioplay::columns(r, BANK_COLS, xs);
    let sub = theme::pal.subtle;
    audioplay::cell(ctx, r, xs[1], BANK_COLS[0], index::archive_path(game::ix, e), sub, false);
    audioplay::cell(ctx, r, xs[2], BANK_COLS[1], audioplay::size_text(e.size), sub, true);
    let mono = audioplay::mono(ctx);
    audioplay::cell_in(ctx, mono, r, xs[3], BANK_COLS[2], audioplay::duration_text(b.meta.max_track_seconds), sub, true);
    audioplay::cell_in(ctx, mono, r, xs[4], BANK_COLS[3], radio::tracks_text(b.meta), sub, true);
    audioplay::cell(ctx, r, xs[5], BANK_COLS[4], radio::type_text(b), sub, false);
    name_cell(ctx, r, xs[5], b.tags.favorite, radio::txt(b.display));
    let hit = audioplay::hit(ctx, state, r);
    if hit.clicked || hit.right { select_bank(i, hit.right); }
    if hit.double { audioplay::open_row(b.row); }
}

fn name_cell(ctx: ui::Context, r: ui::Rect, end: f32, favorite: bool, name: const u8[:]) {
    var x = r.x + 4.0;
    if favorite {
        audioplay::cell(ctx, r, x - audioplay::CELL_PAD, 26.0, icons::STAR, audioplay::color_of(audioplay::AMBER, 255), false);
        x += 18.0;
    }
    audioplay::cell(ctx, r, x - audioplay::CELL_PAD, 28.0, icons::FILE_AUDIO, theme::pal.file_glyph, false);
    x += 20.0;
    audioplay::cell(ctx, r, x - audioplay::CELL_PAD, end - x + audioplay::CELL_PAD, name, theme::pal.text, false);
}

fn select_bank(i: i64, right: bool) {
    var marks: bool[>..] = [];
    for k in radio::bank_view { marks.push(radio::banks[k].mark); }
    var pos = -1;
    var anchor_pos = -1;
    for f, k in radio::bank_view {
        if f == i { pos = k; }
        if f == radio::bank_anchor { anchor_pos = k; }
    }
    guard pos >= 0 else { return; }
    let cur = audioplay::click_select(marks, anchor_pos, pos, right);
    for f, k in radio::bank_view { radio::banks[f].mark = marks[k]; }
    radio::bank_anchor = if anchor_pos >= 0 { radio::bank_view[anchor_pos] } else { -1 };
    radio::set_bank(radio::bank_view[cur]);
}

// RadioBankList's KeyDown: F2 renames. Its arrows are list_arrow's.
fn bank_keys(ctx: ui::Context) {
    guard !ui::wants_keyboard(ctx) && !gate::keys_blocked() && radio::bank_view.len > 0 else { return; }
    if gfx::key_pressed("F2") { rename_banks(); }
}

// SelectedActionRows in Radio mode: the selected banks, or in Songs mode the
// selected song's bank. A bank nested in a raw radio bank is no index row,
// so it has no row here.
fn bank_action_rows(out: explorer::Row[>..]&) {
    if radio::songs_mode {
        if radio::selected_song >= 0 { audioplay::push_action_row(out, radio::songs[radio::selected_song].bank.row); }
        return;
    }
    var sel: i64[>..] = [];
    radio::selected_banks(sel);
    for i in sel { audioplay::push_action_row(out, radio::banks[i].row); }
}

fn rename_banks() {
    var rows: explorer::Row[>..] = [];
    bank_action_rows(rows);
    audioplay::open_rename(rows);
}

fn export_station() {
    if radio::selected_bank < 0 { game::set_status("Select a radio bank first."); return; }
    audioplay::ask_station_folder();
}

fn bank_menu(ctx: ui::Context, bounds: ui::Rect) {
    guard ui::contextual_begin(ctx, 0, float2 { 230.0, 420.0 }, gate::trigger(ctx, bounds)) else { return; }
    let outer = gate::enter_popup(ctx);
    ui::layout_row_dynamic(ctx, 22.0, 1);
    let cur = radio::selected_bank;
    if ui::contextual_item_label(ctx, "Open", ui::TEXT_LEFT) && cur >= 0 { audioplay::open_row(radio::banks[cur].row); }
    if ui::contextual_item_label(ctx, "Reveal in Archive", ui::TEXT_LEFT) && cur >= 0 { audioplay::reveal_row(radio::banks[cur].row); }
    if ui::contextual_item_label(ctx, "Export Station WAVs...", ui::TEXT_LEFT) { export_station(); }
    audioplay::separator(ctx);
    if ui::contextual_item_label(ctx, "Rename...", ui::TEXT_LEFT) { rename_banks(); }
    if ui::contextual_item_label(ctx, "Label as Host Lines", ui::TEXT_LEFT) { radio::label_bank_as_host(); }
    var rows: explorer::Row[>..] = [];
    bank_action_rows(rows);
    audioplay::tag_menu_items(ctx, rows);
    ui::layout_row_dynamic(ctx, 22.0, 1);
    if ui::contextual_item_label(ctx, "Add / Rename Favorite...", ui::TEXT_LEFT) && rows.len > 0 { audioplay::open_favorite(rows[0]); }
    if ui::contextual_item_label(ctx, "Remove from Favorites", ui::TEXT_LEFT) && rows.len > 0 { audioplay::unfavorite(rows[0]); }
    audioplay::separator(ctx);
    if ui::contextual_item_label(ctx, "Copy Name", ui::TEXT_LEFT) {
        var sel: i64[>..] = [];
        radio::selected_banks(sel);
        var names: u8[>..] = [];
        for i, k in sel {
            if k > 0 { names.push('\n'); }
            names.append(radio::txt(radio::banks[i].display));
        }
        if names.len > 0 { gfx::set_clipboard(names); }
    }
    gate::leave(outer);
    ui::contextual_end(ctx);
}

// --- songs ---------------------------------------------------------------------

fn songs(ctx: ui::Context, w: f32, h: f32) {
    let info_w = min(w * 0.5, ui::text_width(audioplay::small(ctx), radio::song_info) + 16.0);
    ui::layout_row_begin(ctx, ui::STATIC, 26.0, 2);
    ui::layout_row_push(ctx, max(80.0, w - info_w - 8.0));
    if audioplay::search_box(ctx, radio::song_search, "Filter songs by name, artist, archive, or 0xHASH...") { radio::apply_song_filter(); }
    // RadioSongSearchBox's Down: into the list, its first song selected when none is.
    if audioplay::search_typing && gfx::key_pressed("Down") && radio::song_view.len > 0 && !gate::keys_blocked() {
        if radio::selected_song < 0 { radio::set_song(radio::song_view[0]); }
        song_scroll_to = position(radio::song_view, radio::selected_song);
        ui::edit_unfocus(ctx);
        focus = FOCUS_SONGS;
        audioplay::pane_active = false;
    }
    ui::layout_row_push(ctx, info_w);
    audioplay::fitted_label_in(ctx, audioplay::small(ctx), radio::song_info, theme::pal.subtle, false);
    ui::layout_row_end(ctx);
    var extra: f32 = 0.0;
    if radio::loading_songs {
        ui::layout_row_dynamic(ctx, 18.0, 1);
        audioplay::fitted_label_in(ctx, audioplay::small(ctx), radio::song_scan_status, theme::pal.subtle, false);
        ui::layout_row_dynamic(ctx, 6.0, 1);
        var pct = radio::song_scan_progress as! i64;
        ui::progress(ctx, pct, 100, false);
        extra = 32.0;
    }

    let hr = audioplay::header_row(ctx);
    var xs: f32[5] = [0.0; 5];
    audioplay::columns(hr, SONG_COLS, xs);
    let names = ["Song", "Archive", "Size", "Duration", "Artist"];
    let right = [false, false, true, true, false];
    for i in 5 {
        let cw = if i == 0 { xs[4] - xs[0] } else { SONG_COLS[i - 1] };
        audioplay::header_cell(ctx, hr, xs[i] + (if i == 0 { 4.0 } else { 0.0 }), cw, names[i], right[i]);
    }
    ui::layout_row_dynamic(ctx, max(40.0, h - 30.0 - hr.h - 12.0 - extra), 1);
    let bounds = ui::widget_bounds(ctx);
    // RadioSongList's PointerPressed.
    if audioplay::pressed_in(ctx, bounds) {
        focus = FOCUS_SONGS;
        audioplay::pane_active = false;
    }
    if song_scroll_to >= 0 {
        audioplay::scroll_into_view(ctx, "radio-songs", bounds.h, song_scroll_to);
        song_scroll_to = -1;
    }
    let view, open = ui::list_view_begin(ctx, "radio-songs", 0, audioplay::ROW_H as i64, radio::song_view.len);
    if open {
        for k in view.begin..view.end { song_row(ctx, radio::song_view[k]); }
        ui::list_view_end(ctx);
    }
    if has_keys(FOCUS_SONGS) { song_keys(ctx); }
    song_menu(ctx, bounds);
}

fn song_row(ctx: ui::Context, i: i64) {
    let s = radio::songs[i];
    let state, r = audioplay::row(ctx);
    guard state != ui::WIDGET_INVALID else { return; }
    audioplay::paint_row(ctx, state, r, i == radio::selected_song, 0, false);
    var xs: f32[5] = [0.0; 5];
    audioplay::columns(r, SONG_COLS, xs);
    let sub = theme::pal.subtle;
    audioplay::cell(ctx, r, xs[1], SONG_COLS[0], radio::txt(s.archive), sub, false);
    audioplay::cell(ctx, r, xs[2], SONG_COLS[1], radio::song_size_text(s.size_bytes), sub, true);
    audioplay::cell_in(ctx, audioplay::mono(ctx), r, xs[3], SONG_COLS[2], audioplay::ms_text(s.duration_ms), sub, true);
    audioplay::cell(ctx, r, xs[4], SONG_COLS[3], radio::dash_or(radio::txt(s.artist)), sub, false);
    var x = r.x + 4.0;
    audioplay::cell(ctx, r, x - audioplay::CELL_PAD, 28.0, icons::FILE_AUDIO, theme::pal.file_glyph, false);
    x += 20.0;
    audioplay::cell(ctx, r, x - audioplay::CELL_PAD, xs[4] - x + audioplay::CELL_PAD, radio::txt(s.display), theme::pal.text, false);
    if state == ui::WIDGET_VALID && gate::hovering(ctx, r) {
        var st: u8[>..] = [];
        radio::stream_text(st, s.stream_id);
        ui::tooltip(ctx, st);
    }
    let hit = audioplay::hit(ctx, state, r);
    if hit.clicked || hit.right { radio::set_song(i); }
    if hit.double { audioplay::play(); }
}

// RadioSongList's KeyDown: Enter plays. Its arrows are list_arrow's.
fn song_keys(ctx: ui::Context) {
    guard !ui::wants_keyboard(ctx) && !gate::keys_blocked() && radio::song_view.len > 0 else { return; }
    if ui::input_is_key_pressed(ctx, ui::KEY_ENTER) { audioplay::play(); }
}

fn song_menu(ctx: ui::Context, bounds: ui::Rect) {
    guard ui::contextual_begin(ctx, 0, float2 { 200.0, 120.0 }, gate::trigger(ctx, bounds)) else { return; }
    let outer = gate::enter_popup(ctx);
    ui::layout_row_dynamic(ctx, 22.0, 1);
    if ui::contextual_item_label(ctx, "Play", ui::TEXT_LEFT) { audioplay::play(); }
    if ui::contextual_item_label(ctx, "Export WAV...", ui::TEXT_LEFT) { audioplay::ask_export_wav(); }
    audioplay::separator(ctx);
    if ui::contextual_item_label(ctx, "Copy Name", ui::TEXT_LEFT) && radio::selected_song >= 0 {
        gfx::set_clipboard(radio::txt(radio::songs[radio::selected_song].display));
    }
    gate::leave(outer);
    ui::contextual_end(ctx);
}

// --- station playlist ------------------------------------------------------------

fn playlist(ctx: ui::Context, w: f32, h: f32) {
    ui::layout_space_begin(ctx, ui::STATIC, 44.0, 3);
    let b = ui::layout_space_bounds(ctx);
    audioplay::strip(ctx, b);
    ui::layout_space_push(ctx, ui::rect(4.0, 2.0, b.w - 170.0, 20.0));
    audioplay::fitted_label_in(ctx, audioplay::bold(ctx), radio::selected_station_name(), theme::pal.text, false);
    ui::layout_space_push(ctx, ui::rect(4.0, 22.0, b.w - 170.0, 18.0));
    audioplay::fitted_label_in(ctx, audioplay::small(ctx), radio::station_playlist_info, theme::pal.subtle, false);
    ui::layout_space_push(ctx, ui::rect(b.w - 156.0, 9.0, 150.0, 26.0));
    let over_kind = ui::widget_is_hovered(ctx);
    var kind = radio::station_kind;
    if gate::combobox(ctx, radio::KIND_OPTIONS, kind, 22, float2 { 150.0, 124.0 }) { radio::set_station_kind(kind); }
    if over_kind { ui::tooltip(ctx, "Filter station playlist entries"); }
    ui::layout_space_end(ctx);

    let hr = audioplay::header_row(ctx);
    var xs: f32[8] = [0.0; 8];
    track_columns(hr, xs);
    let names = ["#", "Title", "Artist", "Kind", "Duration", "Size", "Archive"];
    let right = [false, false, false, false, true, true, false];
    let chevron = if radio::station_desc { icons::CHEVRON_DOWN } else { icons::CHEVRON_UP };
    let chevron_w = ui::text_width(ui::font(ctx), chevron) + 4.0;
    for i in 7 {
        let cell = ui::rect(xs[i], hr.y, xs[i + 1] - xs[i], hr.h);
        if gate::hovering(ctx, cell) { ui::fill_rect(ctx, cell, 0.0, theme::pal.hover); }
        let x = xs[i] + (if i == 0 { 4.0 } else { 0.0 });
        let sorted = radio::station_sort == i;
        // The bold font has no Lucide glyphs: the sort mark is drawn in the text font beside the label.
        let label_w = cell.w - (if sorted { chevron_w } else { 0.0 });
        audioplay::header_cell(ctx, hr, x, label_w, names[i], right[i]);
        if sorted {
            let tw = ui::text_width(audioplay::bold(ctx), names[i]);
            let cx = if right[i] { x + label_w - audioplay::CELL_PAD + 4.0 } else { x + audioplay::CELL_PAD + tw + 4.0 };
            ui::draw_text(ctx, ui::rect(cx, hr.y, chevron_w, hr.h), chevron, ui::font(ctx), ui::rgba(0, 0, 0, 0), theme::pal.text);
        }
        if gate::click_in(ctx, ui::BUTTON_LEFT, cell) { radio::sort_station_by(i); }
    }

    let list_h = max(40.0, h - 44.0 - hr.h - 12.0);
    ui::layout_row_dynamic(ctx, list_h, 1);
    // RadioStationTrackList's PointerPressed.
    if audioplay::pressed_in(ctx, ui::widget_bounds(ctx)) {
        focus = FOCUS_TRACKS;
        audioplay::pane_active = false;
    }
    if track_scroll_to >= 0 {
        audioplay::scroll_into_view(ctx, "radio-playlist", list_h, track_scroll_to);
        track_scroll_to = -1;
    }
    let view, open = ui::list_view_begin(ctx, "radio-playlist", 0, audioplay::ROW_H as i64, radio::playlist_view.len);
    if open {
        for k in view.begin..view.end { track_row(ctx, radio::playlist_view[k]); }
        ui::list_view_end(ctx);
    }
    if has_keys(FOCUS_TRACKS) { track_keys(ctx); }
}

// The Grid's columns "40,*,170,64,70,82,155": xs[i] is column i's left, xs[7] the right edge.
fn track_columns(r: ui::Rect, xs: f32[:]) {
    var fixed: f32 = 0.0;
    for wi in TRACK_COLS { fixed += wi; }
    let star = max(40.0, r.w - fixed);
    var x = r.x;
    for i in 7 {
        xs[i] = x;
        x += if i == 1 { star } else { TRACK_COLS[i] };
    }
    xs[7] = x;
}

fn track_row(ctx: ui::Context, i: i64) {
    let t = radio::playlist[i];
    let state, r = audioplay::row(ctx);
    guard state != ui::WIDGET_INVALID else { return; }
    audioplay::paint_row(ctx, state, r, i == radio::selected_track, 0, false);
    var xs: f32[8] = [0.0; 8];
    track_columns(r, xs);
    let sub = theme::pal.subtle;
    var num: u8[>..] = [];
    format(num, t.number);
    audioplay::cell_in(ctx, audioplay::mono(ctx), r, xs[0] + 4.0, xs[1] - xs[0], num, sub, false);
    audioplay::cell(ctx, r, xs[1], xs[2] - xs[1], radio::txt(t.title), theme::pal.text, false);
    audioplay::cell(ctx, r, xs[2], xs[3] - xs[2], radio::dash_or(radio::txt(t.artist)), sub, false);
    audioplay::cell(ctx, r, xs[3], xs[4] - xs[3], radio::txt(t.kind), sub, false);
    audioplay::cell_in(ctx, audioplay::mono(ctx), r, xs[4], xs[5] - xs[4], audioplay::ms_text(t.duration_ms), sub, true);
    audioplay::cell(ctx, r, xs[5], xs[6] - xs[5], radio::song_size_text(t.size_bytes), sub, true);
    audioplay::cell(ctx, r, xs[6], xs[7] - xs[6], radio::txt(t.archive), sub, false);
    let hit = audioplay::hit(ctx, state, r);
    if hit.clicked || hit.right { radio::set_track(i); }
    if hit.double { audioplay::play(); }
}

// RadioStationTrackList's KeyDown: Enter plays. Its arrows are list_arrow's.
fn track_keys(ctx: ui::Context) {
    guard !ui::wants_keyboard(ctx) && !gate::keys_blocked() && radio::playlist_view.len > 0 else { return; }
    if ui::input_is_key_pressed(ctx, ui::KEY_ENTER) { audioplay::play(); }
}
