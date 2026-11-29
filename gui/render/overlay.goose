// What the 3D pages draw over and beside their view, as MainWindow.axaml
// had it: the stats box, the busy bar, the info bar with its help line,
// the accent button, and a text field's placeholder.

import std;
import vec;
import math;
import gfx;
import ui;
import gui.theme;
import gui.render.speed;
import gui.gate;
namespace render;

let CLEAR = ui::Color { 0, 0, 0, 0 };
let ELLIPSIS = "\xe2\x80\xa6";

fn line_height(f: ui::Font) -> f32 { ceil(ui::info(f).height) }

// `text` cut to `w` with an ellipsis, as TextTrimming="CharacterEllipsis"
// does; whole when it fits. Cut between UTF-8 characters.
fn fit_text(f: ui::Font, text: const u8[:], w: f32) -> u8[>..] {
    var out: u8[>..] = [];
    if ui::text_width(f, text) <= w {
        out.append(text);
        return out;
    }
    let room = w - ui::text_width(f, ELLIPSIS);
    var lo = 0;
    var hi = text.len;
    while lo < hi {
        let mid = (lo + hi + 1) / 2;
        if ui::text_width(f, text[..mid]) <= room { lo = mid; } else { hi = mid - 1; }
    }
    while lo > 0 && lo < text.len && (text[lo] & 0xc0) == 0x80 { lo--; }
    out.append(text[..lo]);
    out.append(ELLIPSIS);
    return out;
}

// Text cut to fit its box, drawn at the box's top.
fn draw_fitted(ctx: ui::Context, r: ui::Rect, text: const u8[:], f: ui::Font, color: ui::Color) {
    ui::draw_text(ctx, r, fit_text(f, text, r.w), f, CLEAR, color);
}

// The original's stats readout: monospace on a dark box, top left.
fn stats_box(ctx: ui::Context, r: ui::Rect, text: const u8[:]) {
    if text.len == 0 { return; }
    let mono = theme::fonts.mono;
    let h = line_height(mono);
    let box = ui::rect(r.x + 8.0, r.y + 8.0, min(ui::text_width(mono, text) + 16.0, r.w - 16.0), h + 6.0);
    ui::fill_rect(ctx, box, 3.0, ui::rgba(0, 0, 0, 128));
    draw_fitted(ctx, ui::rect(box.x + 8.0, box.y + 3.0, box.w - 16.0, h), text, mono, ui::rgba(255, 255, 255, 224));
}

// The original's indeterminate progress bar, 220 by 4 at the top centre.
fn busy_bar(ctx: ui::Context, r: ui::Rect) {
    let track = ui::rect(r.x + (r.w - 220.0) * 0.5, r.y + 12.0, 220.0, 4.0);
    ui::fill_rect(ctx, track, 2.0, ui::rgba(255, 255, 255, 40));
    let t = fract(gfx::time() * 0.8) as f32;
    let x0 = track.x + max(0.0, (t * 1.4 - 0.4) * track.w);
    let x1 = track.x + min(track.w, t * 1.4 * track.w);
    if x1 > x0 { ui::fill_rect(ctx, ui::rect(x0, track.y, x1 - x0, track.h), 2.0, theme::pal.accent); }
}

// The bottom bar: the scene's info line (12 px) over the controls' help
// (11 px), padded 10 by 5.
fn info_bar(ctx: ui::Context, r: ui::Rect, info: const u8[:], help: const u8[:]) {
    let text = theme::fonts.text;
    let small = theme::fonts.small;
    let ht = line_height(text);
    let hs = line_height(small);
    let h = 5.0 + ht + 2.0 + hs + 5.0;
    let bar = ui::rect(r.x, r.y + r.h - h, r.w, h);
    ui::fill_rect(ctx, bar, 0.0, ui::rgba(0, 0, 0, 153));
    draw_fitted(ctx, ui::rect(bar.x + 10.0, bar.y + 5.0, bar.w - 20.0, ht), info, text, ui::rgb(255, 255, 255));
    draw_fitted(ctx, ui::rect(bar.x + 10.0, bar.y + 5.0 + ht + 2.0, bar.w - 20.0, hs), help, small, ui::rgba(255, 255, 255, 176));
}

fn mix_color(a: ui::Color, b: ui::Color, t: f32) -> ui::Color {
    ui::rgb(round(a.r + (b.r - a.r as f32) * t) as i64, round(a.g + (b.g - a.g as f32) * t) as i64,
            round(a.b + (b.b - a.b as f32) * t) as i64)
}

// The original's Classes="accent" button: the accent colour, white text.
fn accent_button(ctx: ui::Context, text: const u8[:]) -> bool {
    var b = ui::style(ctx).button;
    let white = ui::rgb(255, 255, 255);
    b.normal = ui::style_item_color(theme::pal.accent);
    b.hover = ui::style_item_color(mix_color(theme::pal.accent, white, 0.12));
    b.active = ui::style_item_color(mix_color(theme::pal.accent, ui::rgb(0, 0, 0), 0.15));
    b.border_color = theme::pal.accent;
    b.text_normal = white;
    b.text_hover = white;
    b.text_active = white;
    return ui::button_label_styled(ctx, b, text);
}

// A text field over `text` with `placeholder` shown while it is empty;
// true when the text changed.
fn search_field(ctx: ui::Context, text: u8[..256]&, placeholder: const u8[:]) -> bool {
    let field = ui::widget_bounds(ctx);
    let before = text;
    ui::edit_string(ctx, ui::EDIT_FIELD, text, ui::FILTER_DEFAULT);
    if text.len == 0 {
        let h = line_height(theme::fonts.text);
        draw_fitted(ctx, ui::rect(field.x + 6.0, field.y + (field.h - h) * 0.5, field.w - 12.0, h), placeholder,
                    theme::fonts.text, theme::pal.subtle);
    }
    return text != before;
}

// A combo box's tooltip, drawn after the box: Nuklear opens no combo box
// while a tooltip of the same window is already up that frame.
fn combo_tip(ctx: ui::Context, hovered: bool, tip: const u8[:]) {
    if hovered { ui::tooltip(ctx, tip); }
}

// The views' movement speed as a combo box in the next place of the row:
// "Speed 1x" closed, the presets when open. One setting for every view.
fn speed_combo(ctx: ui::Context) {
    let hovered = ui::widget_is_hovered(ctx);
    let row_h = line_height(theme::fonts.text) + 6.0;
    let size = float2 { max(ui::widget_width(ctx), 90.0), SPEEDS.len * (row_h + 4.0) + 8.0 };
    if ui::combo_begin_label(ctx, str("Speed ", SPEED_LABELS[current_speed()]), size) {
        let outer = gate::enter_popup(ctx);
        ui::layout_row_dynamic(ctx, row_h, 1);
        for label, i in SPEED_LABELS {
            if ui::combo_item_label(ctx, label, ui::TEXT_LEFT) { set_speed(i); }
        }
        gate::leave(outer);
        ui::combo_end(ctx);
    }
    combo_tip(ctx, hovered, "Movement speed for WASD; Shift goes 4 times faster, Ctrl 4 times slower");
}

// The height of a details list's row, for list_view_begin.
fn list_row_height() -> i64 { (line_height(theme::fonts.text) + 8.0) as i64 }

// The width a kind column needs for the widest of `kinds`.
fn kind_width(kinds: const u8[:][:]) -> f32 {
    var w: f32 = 0.0;
    for k in kinds { w = max(w, ui::text_width(theme::fonts.text, k)); }
    return w + 12.0;
}

// A row of a details list `w` wide (the list's content width): the
// selectable name with its icon, cut with an ellipsis, and its kind on the
// right in a column `kind_w` wide. Selected on a click, `true` on a double
// click.
fn list_row(ctx: ui::Context, w: f32, kind_w: f32, icon: const u8[:], name: const u8[:], kind: const u8[:], on: bool) -> bool, bool {
    let row_h = list_row_height() - 2.0;
    ui::layout_row_begin(ctx, ui::STATIC, row_h, 2);
    let spacing = ui::style(ctx).window.spacing.x;
    let name_w = max(20.0, w - kind_w - spacing - 1.0);
    ui::layout_row_push(ctx, name_w);
    var value = on;
    let bounds = ui::widget_bounds(ctx);
    let label = str(icon, "  ", name);
    let picked = ui::selectable_label(ctx, fit_text(theme::fonts.text, label, name_w - 8.0), ui::TEXT_LEFT, value);
    let twice = gate::click_in(ctx, ui::BUTTON_DOUBLE, bounds);
    ui::layout_row_push(ctx, kind_w);
    ui::label_colored(ctx, kind, ui::TEXT_RIGHT, theme::pal.subtle);
    ui::layout_row_end(ctx);
    return picked || twice, twice;
}
