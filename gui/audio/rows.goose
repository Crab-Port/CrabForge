// The "details" list rows the audio and radio views draw: one widget per
// row, painted by hand so a row can carry a tag color and columns, and its
// clicks read from the input (select, Ctrl/Shift extend, double-click,
// right-click for the context menu).

import std;
import gfx;
import ui;
import gui.gate;
import gui.theme;
namespace audioplay;

let ROW_H: f32 = 22.0;
let CELL_PAD: f32 = 6.0;
let AMBER: u32 = 0xf59e0b;

struct RowHit { clicked: bool, double: bool, right: bool }

// MainWindow's ActivePaneBrush: the side of the page that has the keys
// while the audio preview is open.
let FOCUS_BAR_COLOR: u32 = 0x3b82f6;

fn color_of(v: u32, a: i64) -> ui::Color { ui::rgba((v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff, a) }

// "#RRGGBB" or "#AARRGGBB" (Avalonia's Color.Parse forms the stores keep).
fn parse_hex_color(text: const u8[:]) -> u32, bool {
    guard text.len > 1 && text[0] == '#' else { return 0, false; }
    let v, ok = parse_int(text[1..], 16);
    guard ok && (text.len == 7 || text.len == 9) else { return 0, false; }
    return ((v as! u64) & 0xffffff) as u32, true;
}

// The text cut to `w` points, with an ellipsis when it had to be cut.
fn fit(out: u8[>..]&, font: ui::Font, text: const u8[:], w: f32) {
    // The half point of slack keeps text measured to exactly `w` whole.
    if ui::text_width(font, text) <= w + 0.5 { out.append(text); return; }
    let dots = "\xe2\x80\xa6";
    var n = text.len;
    while n > 0 {
        n--;
        while n > 0 && (text[n] & 0xc0) == 0x80 { n--; }
        if ui::text_width(font, text[..n]) + ui::text_width(font, dots) <= w { break; }
    }
    out.append(text[..n]);
    out.append(dots);
}

// The C#'s RfMono and SemiBold, once main has loaded theme::fonts.
fn mono(ctx: ui::Context) -> ui::Font { if theme::fonts.mono.id != 0 { theme::fonts.mono } else { ui::font(ctx) } }
fn bold(ctx: ui::Context) -> ui::Font { if theme::fonts.bold.id != 0 { theme::fonts.bold } else { ui::font(ctx) } }
// FontSize="11" text that is not monospace.
fn small(ctx: ui::Context) -> ui::Font { if theme::fonts.small.id != 0 { theme::fonts.small } else { ui::font(ctx) } }

fn cell(ctx: ui::Context, r: ui::Rect, x: f32, w: f32, text: const u8[:], color: ui::Color, right: bool) {
    cell_in(ctx, ui::font(ctx), r, x, w, text, color, right);
}

fn cell_in(ctx: ui::Context, font: ui::Font, r: ui::Rect, x: f32, w: f32, text: const u8[:], color: ui::Color, right: bool) {
    guard w > 2.0 * CELL_PAD else { return; }
    var s: u8[>..] = [];
    fit(s, font, text, w - 2.0 * CELL_PAD);
    let tw = ui::text_width(font, s);
    let tx = if right { x + w - CELL_PAD - tw } else { x + CELL_PAD };
    ui::draw_text(ctx, ui::rect(tx, r.y, tw + 1.0, r.h), s, font, ui::rgba(0, 0, 0, 0), color);
}

// Takes a full-width row: its state and rectangle.
fn row(ctx: ui::Context) -> i64, ui::Rect {
    ui::layout_row_dynamic(ctx, ROW_H, 1);
    return ui::widget(ctx);
}

// The row's background: selection, hover, and its tag color (the C#
// TagRowBrush at 0x2E alpha, and the 3 px TagAccentBrush bar).
fn paint_row(ctx: ui::Context, state: i64, r: ui::Rect, selected: bool, tag: u32, has_tag: bool) {
    if selected {
        ui::fill_rect(ctx, r, 0.0, theme::with_alpha(theme::pal.accent, 90));
    } else if state == ui::WIDGET_VALID && gate::hovering(ctx, r) {
        ui::fill_rect(ctx, r, 0.0, theme::pal.hover);
    }
    if has_tag {
        ui::fill_rect(ctx, r, 0.0, color_of(tag, 0x2e));
        ui::fill_rect(ctx, ui::rect(r.x, r.y, 3.0, r.h), 0.0, color_of(tag, 255));
    }
}

fn hit(ctx: ui::Context, state: i64, r: ui::Rect) -> RowHit {
    guard state == ui::WIDGET_VALID else { return RowHit { clicked: false, double: false, right: false }; }
    return RowHit {
        clicked: gate::click_in(ctx, ui::BUTTON_LEFT, r),
        double: gate::click_in(ctx, ui::BUTTON_DOUBLE, r),
        right: gate::click_in(ctx, ui::BUTTON_RIGHT, r),
    };
}

// A press of either button in `area`: the C#'s PointerPressed on a whole
// list or pane, scroll bar and empty space included.
fn pressed_in(ctx: ui::Context, area: ui::Rect) -> bool {
    gate::click_down_in(ctx, ui::BUTTON_LEFT, area) || gate::click_down_in(ctx, ui::BUTTON_RIGHT, area)
}

// The 2 px focus bar (the C# *FocusBar borders) along the top of `r`.
fn focus_bar(ctx: ui::Context, r: ui::Rect) {
    ui::fill_rect(ctx, ui::rect(r.x, r.y, r.w, 2.0), 0.0, color_of(FOCUS_BAR_COLOR, 255));
}

// ListBox.ScrollIntoView: list view `id`, `area_h` high, scrolls just enough
// to show row `index`. Called before the list view begins.
fn scroll_into_view(ctx: ui::Context, id: const u8[:], area_h: f32, index: i64) {
    guard index >= 0 else { return; }
    let pitch = ROW_H + ui::style(ctx).window.spacing.y;
    let s = ui::group_get_scroll(ctx, id);
    let top = index * pitch;
    let view_h = area_h - 8.0;
    // Scroll offsets are whole units; the fraction of a pixel is dropped.
    if top < s.y { ui::group_set_scroll(ctx, id, 0, top as! i64); }
    else if top + pitch > s.y + view_h { ui::group_set_scroll(ctx, id, 0, max(0.0, top + pitch - view_h) as! i64); }
}

// A column header: SemiBold text on the surface.
fn header_cell(ctx: ui::Context, r: ui::Rect, x: f32, w: f32, text: const u8[:], right: bool) {
    cell_in(ctx, bold(ctx), r, x, w, text, theme::pal.text, right);
}

// One-line strip in the chrome color with a bottom border, for tool rows.
fn strip(ctx: ui::Context, r: ui::Rect) {
    ui::fill_rect(ctx, r, 0.0, theme::pal.chrome);
    ui::stroke_line(ctx, r.x, r.y + r.h - 0.5, r.x + r.w, r.y + r.h - 0.5, 1.0, theme::pal.border);
}

fn ctrl_down() -> bool { gfx::key_down("Left Ctrl") || gfx::key_down("Right Ctrl") }
fn shift_down() -> bool { gfx::key_down("Left Shift") || gfx::key_down("Right Shift") }

// Multi-selection over a list of `n` rows: `marks[i]` says whether row i is
// selected, `anchor` is the row a Shift-click extends from, and the result
// the row that is now the current one.
fn click_select(marks: bool[>..]&, anchor: i64&, i: i64, right: bool) -> i64 {
    if right {
        if !marks[i] { for &m in marks { m = false; } marks[i] = true; anchor = i; }
        return i;
    }
    if ctrl_down() {
        marks[i] = !marks[i];
        anchor = i;
        return i;
    }
    if shift_down() && anchor >= 0 && anchor < marks.len {
        for &m in marks { m = false; }
        let lo = min(anchor, i);
        let hi = max(anchor, i);
        for k in lo..hi + 1 { marks[k] = true; }
        return i;
    }
    for &m in marks { m = false; }
    marks[i] = true;
    anchor = i;
    return i;
}

// A flat glyph button in the next widget slot (the C# "tool" buttons).
fn icon_button(ctx: ui::Context, glyph: const u8[:], color: ui::Color, tip: const u8[:]) -> bool {
    let state, r = ui::widget(ctx);
    guard state != ui::WIDGET_INVALID else { return false; }
    let live = state == ui::WIDGET_VALID;
    let over = live && gate::hovering(ctx, r);
    if over {
        ui::fill_rect(ctx, r, 3.0, theme::pal.hover);
        if tip.len > 0 { ui::tooltip(ctx, tip); }
    }
    let font = ui::font(ctx);
    let tw = ui::text_width(font, glyph);
    ui::draw_text(ctx, ui::rect(r.x + (r.w - tw) * 0.5, r.y, tw + 1.0, r.h), glyph, font, ui::rgba(0, 0, 0, 0), color);
    return live && gate::click_in(ctx, ui::BUTTON_LEFT, r);
}

// A text label in the next widget slot, cut to fit with an ellipsis.
fn fitted_label(ctx: ui::Context, text: const u8[:], color: ui::Color, right: bool) {
    fitted_label_in(ctx, ui::font(ctx), text, color, right);
}

fn fitted_label_in(ctx: ui::Context, font: ui::Font, text: const u8[:], color: ui::Color, right: bool) {
    let state, r = ui::widget(ctx);
    guard state != ui::WIDGET_INVALID else { return; }
    cell_in(ctx, font, r, r.x - CELL_PAD, r.w + 2.0 * CELL_PAD, text, color, right);
}
