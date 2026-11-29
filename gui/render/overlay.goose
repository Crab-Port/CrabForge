// What the 3D pages draw over and beside their view, as MainWindow.axaml
// had it: the stats box, the busy bar, the info bar with its help line,
// the accent button, and a text field's placeholder.

import std;
import vec;
import math;
import gfx;
import ui;
import gui.theme;
namespace render;

let CLEAR = ui::Color { 0, 0, 0, 0 };

fn stats_box(ctx: ui::Context, r: ui::Rect, text: const u8[:]) {
    if text.len == 0 { return; }
    let mono = theme::fonts.mono;
    let box = ui::rect(r.x + 8.0, r.y + 8.0, min(ui::text_width(mono, text) + 16.0, r.w - 16.0), 20.0);
    ui::fill_rect(ctx, box, 3.0, ui::rgba(0, 0, 0, 128));
    ui::draw_text(ctx, ui::rect(box.x + 8.0, box.y + 3.0, box.w - 16.0, 14.0), text, mono, CLEAR, ui::rgba(255, 255, 255, 224));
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

fn info_bar(ctx: ui::Context, r: ui::Rect, info: const u8[:], help: const u8[:]) {
    let text = theme::fonts.text;
    let bar = ui::rect(r.x, r.y + r.h - 42.0, r.w, 42.0);
    ui::fill_rect(ctx, bar, 0.0, ui::rgba(0, 0, 0, 153));
    ui::draw_text(ctx, ui::rect(bar.x + 10.0, bar.y + 5.0, bar.w - 20.0, 16.0), info, text, CLEAR, ui::rgb(255, 255, 255));
    ui::draw_text(ctx, ui::rect(bar.x + 10.0, bar.y + 23.0, bar.w - 20.0, 16.0), help, text, CLEAR, ui::rgba(255, 255, 255, 176));
}

fn mix_color(a: ui::Color, b: ui::Color, t: f32) -> ui::Color {
    ui::rgb((a.r + (b.r - a.r as f32) * t) as i64, (a.g + (b.g - a.g as f32) * t) as i64, (a.b + (b.b - a.b as f32) * t) as i64)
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
        ui::draw_text(ctx, ui::rect(field.x + 6.0, field.y + (field.h - 15.0) * 0.5, field.w - 12.0, 15.0), placeholder,
                      theme::fonts.text, CLEAR, theme::pal.subtle);
    }
    return text != before;
}

// A row of a details list: the selectable name with its icon, and its kind
// on the right. Selected on a click, `true` on a double click.
fn list_row(ctx: ui::Context, w: f32, icon: const u8[:], name: const u8[:], kind: const u8[:], on: bool) -> bool, bool {
    ui::layout_row_begin(ctx, ui::STATIC, 20.0, 2);
    ui::layout_row_push(ctx, w - 92.0);
    var value = on;
    let bounds = ui::widget_bounds(ctx);
    let picked = ui::selectable_label(ctx, str(icon, "  ", name), ui::TEXT_LEFT, value);
    var twice = false;
    if ui::input_is_mouse_hovering_rect(ctx, bounds) {
        for e in gfx::events() {
            if e.kind == gfx::EVENT_MOUSE_BUTTON && e.down && e.clicks == 2 { twice = true; }
        }
    }
    ui::layout_row_push(ctx, 66.0);
    ui::label_colored(ctx, kind, ui::TEXT_RIGHT, theme::pal.subtle);
    ui::layout_row_end(ctx);
    return picked || twice, twice;
}
