// The Audio page (MainWindow.axaml's IsAudioMode panel): the audio groups
// on the left, the filtered list of .awc entries, and the shared audio
// preview on the right while it is open. The data is gui/audio/library.goose.

import std;
import gfx;
import ui;
import gui.gate;
import gui.theme;
import gui.icons;
import gui.game;
import gui.dialog;
import core.index.game_index;
import gui.audio.text;
import gui.audio.rows;
import gui.audio.widgets;
import gui.audio.meta_cache;
import gui.audio.player;
import gui.audio.pane;
import gui.explorer.rows;
import gui.audio.actions;
import gui.audio.library;
namespace audioview;

let PANE_W: f32 = 340.0;
let GROUPS_W: f32 = 260.0;
// Group | Tracks | Length | Format | Size | Archive, right to left.
let COL_WIDTHS: f32[6] = [160.0, 82.0, 135.0, 64.0, 56.0, 155.0];

var shown_generation = -1;
var last_frame: i64 = -10;
// Which list has the keys (the C# keyboard focus): FOCUS_* by the last click.
let FOCUS_NONE = 0;
let FOCUS_GROUPS = 1;
let FOCUS_LIST = 2;
var focus = FOCUS_NONE;
// The entry list's row to scroll into view on the next draw, or -1.
var scroll_to: i64 = -1;

fn draw(ctx: ui::Context, w: f32, h: f32) {
    // Not drawn last frame: the mode was just switched to.
    if last_frame < audioplay::frame_no - 1 || shown_generation != game::generation { activate(); }
    last_frame = audioplay::frame_no;
    audiolib::tick();
    audioplay::actions_tick(ctx);

    let pane = audioplay::is_open();
    let list_w, row_h = audioplay::page_columns(ctx, w, h, GROUPS_W, if pane { PANE_W } else { 0.0 });
    ui::layout_row_begin(ctx, ui::STATIC, row_h, if pane { 3 } else { 2 });
    ui::layout_row_push(ctx, GROUPS_W);
    if ui::group_begin(ctx, "audio-groups", ui::WINDOW_NO_SCROLLBAR) {
        groups(ctx, GROUPS_W - 8.0, row_h - 8.0);
        ui::group_end(ctx);
    }
    ui::layout_row_push(ctx, list_w);
    if ui::group_begin(ctx, "audio-list", ui::WINDOW_NO_SCROLLBAR) {
        let region = ui::window_get_content_region(ctx);
        entries(ctx, list_w - 8.0, row_h - 8.0);
        // AudioListFocusBar, over the toolbar: the list has the keys while the preview is open.
        if pane && !audioplay::pane_active { audioplay::focus_bar(ctx, region); }
        ui::group_end(ctx);
    }
    if pane {
        ui::layout_row_push(ctx, PANE_W);
        if ui::group_begin(ctx, "audio-pane", ui::WINDOW_NO_SCROLLBAR) {
            audioplay::draw_pane(ctx, PANE_W - 8.0, row_h - 8.0);
            audioplay::pane_requests();
            ui::group_end(ctx);
        }
    }
    ui::layout_row_end(ctx);
}

// The mode was switched to: AudioLibrary.Activate, and the preview loads
// the selected entry again (OnIsAudioModeChanged).
fn activate() {
    shown_generation = game::generation;
    audiolib::activate();
    if audiolib::selected >= 0 { open_preview(audiolib::selected); }
}

fn open_preview(i: i64) { audioplay::open_entry(audiolib::entry(audiolib::items[i])); }

fn groups(ctx: ui::Context, w: f32, h: f32) {
    let act = audioplay::scan_header(ctx, w, "Audio Groups", "Re-inspect all AWC headers from disk", audioplay::SCAN_AUDIO,
                                     audiolib::scan_status);
    if act == 1 { audiolib::rescan(); }
    if act == 2 { audioplay::scan_cancel(); }
    for node in audiolib::GROUP_NODES {
        if audioplay::group_row(ctx, audiolib::group_glyph(node), audiolib::group_name(node), audiolib::counts[node],
                                node == audiolib::group, audiolib::group_tip(node)) {
            focus = FOCUS_GROUPS;
            audiolib::set_group(node);
        }
    }
}

// The group list's own Up/Down (a ListBox's): the group above or below.
fn group_arrow(delta: i64) { audiolib::set_group(clamp(audiolib::group + delta, 0, audiolib::GROUP_NODES - 1)); }

// The entry list has the keys: the last click went to it, not the pane.
fn list_has_keys() -> bool { focus == FOCUS_LIST && !audioplay::pane_has_focus() }

// StepAudioFile: the entry above or below the current one (the first or
// last when none is), alone in the selection, scrolled into view.
fn step_file(delta: i64) {
    let n = audiolib::filtered.len;
    guard n > 0 else { return; }
    var cur = -1;
    for f, k in audiolib::filtered { if f == audiolib::selected { cur = k; } }
    let next = if cur < 0 { if delta > 0 { 0 } else { n - 1 } } else { clamp(cur + delta, 0, n - 1) };
    let target = audiolib::filtered[next];
    for f in audiolib::filtered { audiolib::items[f].mark = false; }
    audiolib::items[target].mark = true;
    audiolib::anchor = target;
    set_current(target);
    scroll_to = next;
}

fn entries(ctx: ui::Context, w: f32, h: f32) {
    toolbar(ctx, w);
    let hr = audioplay::header_row(ctx);
    var xs: f32[7] = [0.0; 7];
    audioplay::columns(hr, COL_WIDTHS, xs);
    let names = ["Name", "Archive", "Size", "Format", "Length", "Tracks", "Group"];
    let right = [false, false, true, false, true, true, false];
    for i in 7 {
        let cw = if i == 0 { xs[6] - xs[0] } else { COL_WIDTHS[i - 1] };
        audioplay::header_cell(ctx, hr, xs[i] + (if i == 0 { 4.0 } else { 0.0 }), cw, names[i], right[i]);
    }

    let list_h = max(40.0, h - 30.0 - hr.h - 12.0);
    ui::layout_row_dynamic(ctx, list_h, 1);
    let bounds = ui::widget_bounds(ctx);
    // AudioLibraryList's PointerPressed: a press anywhere in it takes the keys from the pane.
    if audioplay::pressed_in(ctx, bounds) {
        focus = FOCUS_LIST;
        audioplay::pane_active = false;
    }
    if scroll_to >= 0 {
        audioplay::scroll_into_view(ctx, "audio-entries", list_h, scroll_to);
        scroll_to = -1;
    }
    let view, open = ui::list_view_begin(ctx, "audio-entries", 0, audioplay::ROW_H as i64, audiolib::filtered.len);
    if open {
        for k in view.begin..view.end { entry_row(ctx, k); }
        ui::list_view_end(ctx);
    }
    keys(ctx);
    context_menu(ctx, bounds);
}

fn toolbar(ctx: ui::Context, w: f32) {
    let info_w = ui::text_width(audioplay::small(ctx), audiolib::list_info) + 12.0;
    ui::layout_row_begin(ctx, ui::STATIC, 26.0, 5);
    ui::layout_row_push(ctx, max(80.0, w - 155.0 - 112.0 - 120.0 - info_w - 20.0));
    if audioplay::search_box(ctx, audiolib::search, "Filter by name, custom label, archive, or offset (0x...)...") {
        audiolib::search_edited();
    }
    // AudioSearchBox's Down: into the list, its first entry selected when none is.
    if audioplay::search_typing && gfx::key_pressed("Down") && audiolib::filtered.len > 0 && !gate::keys_blocked() {
        if audiolib::selected < 0 { step_file(1); }
        ui::edit_unfocus(ctx);
        focus = FOCUS_LIST;
        audioplay::pane_active = false;
    }
    ui::layout_row_push(ctx, 155.0);
    // The tooltip goes after the box: Nuklear opens no combo box while a tooltip is up.
    let over_sort = ui::widget_is_hovered(ctx);
    var sort = audiolib::sort_by;
    if gate::combobox(ctx, audiolib::SORT_OPTIONS, sort, 22, float2 { 155.0, 140.0 }) { audiolib::set_sort(sort); }
    if over_sort { ui::tooltip(ctx, "Sort audio entries"); }
    ui::layout_row_push(ctx, 112.0);
    if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, "Show multichannel streaming AWCs only"); }
    if ui::checkbox_label(ctx, "Streams only", audiolib::only_streams) { audiolib::apply_filter(); }
    ui::layout_row_push(ctx, 120.0);
    if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, "Hide entries that already have a label, color, or favorite"); }
    if ui::checkbox_label(ctx, "Untagged only", audiolib::only_untagged) { audiolib::apply_filter(); }
    ui::layout_row_push(ctx, info_w);
    audioplay::fitted_label_in(ctx, audioplay::small(ctx), audiolib::list_info, theme::pal.subtle, false);
    ui::layout_row_end(ctx);
}

fn entry_row(ctx: ui::Context, k: i64) {
    let i = audiolib::filtered[k];
    let it = audiolib::items[i];
    let e = audiolib::entry(it);
    let state, r = audioplay::row(ctx);
    guard state != ui::WIDGET_INVALID else { return; }
    audioplay::paint_row(ctx, state, r, it.mark || i == audiolib::selected, it.tags.color, it.tags.has_color);
    var xs: f32[7] = [0.0; 7];
    audioplay::columns(r, COL_WIDTHS, xs);
    let sub = theme::pal.subtle;
    audioplay::cell(ctx, r, xs[1], COL_WIDTHS[0], index::archive_path(game::ix, e), sub, false);
    audioplay::cell(ctx, r, xs[2], COL_WIDTHS[1], audioplay::size_text(e.size), sub, true);
    let mono = audioplay::mono(ctx);
    audioplay::cell_in(ctx, mono, r, xs[3], COL_WIDTHS[2], audiolib::format_text(it.meta), sub, false);
    audioplay::cell_in(ctx, mono, r, xs[4], COL_WIDTHS[3], audioplay::duration_text(it.meta.max_track_seconds), sub, true);
    audioplay::cell_in(ctx, mono, r, xs[5], COL_WIDTHS[4], audiolib::tracks_text(it.meta), sub, true);
    audioplay::cell(ctx, r, xs[6], COL_WIDTHS[5], audiolib::group_label(it.meta), sub, false);
    var x = r.x + 4.0;
    if it.tags.favorite {
        audioplay::cell(ctx, r, x - audioplay::CELL_PAD, 26.0, icons::STAR, audioplay::color_of(audioplay::AMBER, 255), false);
        x += 18.0;
    }
    audioplay::cell(ctx, r, x - audioplay::CELL_PAD, 28.0, icons::FILE_AUDIO, theme::pal.file_glyph, false);
    x += 20.0;
    audioplay::cell(ctx, r, x - audioplay::CELL_PAD, xs[6] - x + audioplay::CELL_PAD, audiolib::display(it), theme::pal.text, false);

    let hit = audioplay::hit(ctx, state, r);
    if hit.clicked || hit.right { select(i, hit.right); }
    if hit.double { open_item(i); }
}

fn marks_of(out: bool[>..]&) { for i in audiolib::filtered { out.push(audiolib::items[i].mark); } }

// A click: the multi-selection changes, and the current item opens in the
// preview when it changed (MainViewModel's SelectedItem handler).
fn select(i: i64, right: bool) {
    var marks: bool[>..] = [];
    marks_of(marks);
    var pos = -1;
    for f, k in audiolib::filtered { if f == i { pos = k; } }
    guard pos >= 0 else { return; }
    var anchor_pos = -1;
    for f, k in audiolib::filtered { if f == audiolib::anchor { anchor_pos = k; } }
    let cur = audioplay::click_select(marks, anchor_pos, pos, right);
    for f, k in audiolib::filtered { audiolib::items[f].mark = marks[k]; }
    audiolib::anchor = if anchor_pos >= 0 { audiolib::filtered[anchor_pos] } else { -1 };
    set_current(audiolib::filtered[cur]);
}

fn set_current(i: i64) {
    if i == audiolib::selected { return; }
    audiolib::selected = i;
    open_preview(i);
}

// AudioLibraryList's KeyDown: Enter opens, F2 renames, while the list has
// the keys. Its arrows and W/S are the window's (gui/main_keys.goose).
fn keys(ctx: ui::Context) {
    guard list_has_keys() && !ui::wants_keyboard(ctx) && !gate::keys_blocked() && audiolib::filtered.len > 0 else { return; }
    if ui::input_is_key_pressed(ctx, ui::KEY_ENTER) && audiolib::selected >= 0 { open_item(audiolib::selected); }
    if gfx::key_pressed("F2") { rename_selected(); }
}

fn open_item(i: i64) { audioplay::open_row(audiolib::items[i].row); }

fn action_rows(out: explorer::Row[>..]&) {
    var sel: i64[>..] = [];
    audiolib::selected_items(sel);
    for i in sel { audioplay::push_action_row(out, audiolib::items[i].row); }
}

fn rename_selected() {
    var rows: explorer::Row[>..] = [];
    action_rows(rows);
    audioplay::open_rename(rows);
}

fn context_menu(ctx: ui::Context, bounds: ui::Rect) {
    guard ui::contextual_begin(ctx, 0, float2 { 230.0, 420.0 }, gate::trigger(ctx, bounds)) else { return; }
    let outer = gate::enter_popup(ctx);
    ui::layout_row_dynamic(ctx, 22.0, 1);
    let cur = audiolib::selected;
    if ui::contextual_item_label(ctx, "Open", ui::TEXT_LEFT) && cur >= 0 { open_item(cur); }
    if ui::contextual_item_label(ctx, "Reveal in Archive", ui::TEXT_LEFT) && cur >= 0 {
        audioplay::reveal_row(audiolib::items[cur].row);
    }
    if ui::contextual_item_label(ctx, "Export Selected WAV...", ui::TEXT_LEFT) { audioplay::ask_export_wav(); }
    audioplay::separator(ctx);
    if ui::contextual_item_label(ctx, "Rename...", ui::TEXT_LEFT) { rename_selected(); }
    var rows: explorer::Row[>..] = [];
    action_rows(rows);
    audioplay::tag_menu_items(ctx, rows);
    ui::layout_row_dynamic(ctx, 22.0, 1);
    if ui::contextual_item_label(ctx, "Add / Rename Favorite...", ui::TEXT_LEFT) && rows.len > 0 {
        audioplay::open_favorite(rows[0]);
    }
    if ui::contextual_item_label(ctx, "Remove from Favorites", ui::TEXT_LEFT) && rows.len > 0 {
        audioplay::unfavorite(rows[0]);
    }
    audioplay::separator(ctx);
    if ui::contextual_item_label(ctx, "Copy Name", ui::TEXT_LEFT) {
        var sel: i64[>..] = [];
        audiolib::selected_items(sel);
        var names: u8[>..] = [];
        for i, k in sel {
            if k > 0 { names.push('\n'); }
            names.append(audiolib::display(audiolib::items[i]));
        }
        if names.len > 0 { gfx::set_clipboard(names); }
    }
    gate::leave(outer);
    ui::contextual_end(ctx);
}
