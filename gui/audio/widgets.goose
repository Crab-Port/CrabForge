// Pieces the Audio and Radio pages draw the same way: a search box with
// its placeholder, the scan header over the group list, group rows, thin
// separators, and column headers laid out from the right as the C#
// DockPanel.Dock="Right" columns are.

import std;
import ui;
import gui.gate;
import gui.theme;
import gui.audio.rows;
import gui.audio.meta_cache;
namespace audioplay;

// Whether the search_box drawn last was being typed in, for its page's
// Down key (the C# search boxes' KeyDown handlers).
var search_typing = false;

// A one-line text field over `text`; the placeholder shows while it is
// empty and not being typed in. True when the text changed.
fn search_box(ctx: ui::Context, text: u8[..256]&, placeholder: const u8[:]) -> bool {
    let b = ui::widget_bounds(ctx);
    var before: u8[..256] = [];
    before.append(text);
    let st = ui::edit_string(ctx, ui::EDIT_FIELD, text, ui::FILTER_DEFAULT);
    search_typing = (st & ui::EDIT_ACTIVE) != 0;
    if text.len == 0 && (st & ui::EDIT_ACTIVE) == 0 {
        cell(ctx, b, b.x + 2.0, b.w - 4.0, placeholder, theme::pal.subtle, false);
    }
    return text != before;
}

fn separator(ctx: ui::Context) {
    ui::layout_row_dynamic(ctx, 5.0, 1);
    let state, r = ui::widget(ctx);
    if state != ui::WIDGET_INVALID {
        ui::stroke_line(ctx, r.x, r.y + 2.5, r.x + r.w, r.y + 2.5, 1.0, theme::pal.border);
    }
}

// The chrome header over a group list: title and Rescan, and while this
// owner's scan runs, its status, Cancel and a progress bar. Returns
// 1 for Rescan, 2 for Cancel, else 0.
fn scan_header(ctx: ui::Context, w: f32, title: const u8[:], rescan_tip: const u8[:], owner: i64, status: const u8[:]) -> i64 {
    let mine = scanning && scan_owner == owner;
    var action = 0;
    let h: f32 = if mine { 64.0 } else { 32.0 };
    ui::layout_space_begin(ctx, ui::STATIC, h, 5);
    let b = ui::layout_space_bounds(ctx);
    strip(ctx, b);
    ui::layout_space_push(ctx, ui::rect(4.0, 4.0, b.w - 80.0, 24.0));
    fitted_label_in(ctx, bold(ctx), title, theme::pal.text, false);
    ui::layout_space_push(ctx, ui::rect(b.w - 72.0, 4.0, 68.0, 24.0));
    let busy = scanning;
    if busy { theme::disable_begin(ctx); }
    if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, rescan_tip); }
    if ui::button_label(ctx, "Rescan") { action = 1; }
    if busy { theme::disable_end(ctx); }
    if mine {
        ui::layout_space_push(ctx, ui::rect(4.0, 32.0, b.w - 80.0, 20.0));
        fitted_label_in(ctx, small(ctx), status, theme::pal.subtle, false);
        ui::layout_space_push(ctx, ui::rect(b.w - 72.0, 31.0, 68.0, 22.0));
        if ui::button_label(ctx, "Cancel") { action = 2; }
        ui::layout_space_push(ctx, ui::rect(4.0, 56.0, b.w - 8.0, 4.0));
        var pct = scan_percent();
        ui::progress(ctx, pct, 100, false);
    }
    ui::layout_space_end(ctx);
    return action;
}

// The page's three columns (a fixed left one, the middle, and the preview
// pane when it is open), sized to what the page group really has inside so
// that it never needs scrollbars: the middle column's width and the row's
// height.
fn page_columns(ctx: ui::Context, w: f32, h: f32, left: f32, pane: f32) -> f32, f32 {
    let region = ui::window_get_content_region(ctx);
    let avail_w = min(w, region.w);
    let avail_h = min(h, region.h);
    let spacing: f32 = 4.0;
    let gaps: f32 = if pane > 0.0 { 2.0 * spacing } else { spacing };
    return max(100.0, avail_w - left - pane - gaps - 2.0), max(100.0, avail_h - spacing - 2.0);
}

// A group list row: glyph, name, count. True when clicked.
fn group_row(ctx: ui::Context, glyph: const u8[:], name: const u8[:], count: i64, selected: bool, tip: const u8[:]) -> bool {
    let state, r = row(ctx);
    guard state != ui::WIDGET_INVALID else { return false; }
    paint_row(ctx, state, r, selected, 0, false);
    cell(ctx, r, r.x, 30.0, glyph, theme::pal.glyph, false);
    let c = n0(count);
    let cw = ui::text_width(mono(ctx), c) + 2.0 * CELL_PAD + 2.0;
    cell(ctx, r, r.x + 22.0, r.w - 22.0 - cw, name, theme::pal.text, false);
    cell_in(ctx, mono(ctx), r, r.x + r.w - cw, cw, c, theme::pal.subtle, true);
    if state == ui::WIDGET_VALID && gate::hovering(ctx, r) { ui::tooltip(ctx, tip); }
    return hit(ctx, state, r).clicked;
}

// Column x positions for widths listed right to left after a stretching
// first column: xs[0] is the first column's left, xs[i] column i's.
fn columns(r: ui::Rect, right_widths: const f32[:], xs: f32[:]) {
    var x = r.x + r.w;
    for wi, i in right_widths {
        x -= wi;
        xs[i + 1] = x;
    }
    xs[0] = r.x;
}

// The list's scrollbar and its gap: the header leaves it out, as the C#
// header's right margin of 14 did, so header and rows line up.
let SCROLLBAR_ROOM: f32 = 14.0;

// The header strip over a details list; the rectangle returned is the
// part over the rows.
fn header_row(ctx: ui::Context) -> ui::Rect {
    ui::layout_row_dynamic(ctx, ROW_H + 4.0, 1);
    let state, r = ui::widget(ctx);
    ui::stroke_line(ctx, r.x, r.y + r.h - 0.5, r.x + r.w, r.y + r.h - 0.5, 1.0, theme::pal.border);
    return ui::rect(r.x, r.y, r.w - SCROLLBAR_ROOM, r.h);
}
