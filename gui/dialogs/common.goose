// The dialogs are Nuklear popups over the main window, one open at a time;
// while one is, the window under it takes no input, as a modal dialog.
// Each dialog file draws its own; a dialog that answers its opener leaves
// the answer in its namespace for the opener to take.

import std;
import vec;
import gfx;
import ui;
import gui.theme;
namespace dialogs;

let NONE = 0;
let FAVORITE = 1;
let KEYBINDINGS = 2;
let PRESETS = 3;
let TAG_PACK = 4;
let CHANGELOG = 5;
let INDEX_PROMPT = 6;
let OPEN_FOLDER = 7;
let CUSTOM_TAGS = 8;

var active: i64 = 0;
// The first frame a dialog draws, so it can focus its text field.
var fresh = false;

fn open(which: i64) {
    active = which;
    fresh = true;
}

fn close(ctx: ui::Context) {
    active = NONE;
    ui::popup_close(ctx);
}

fn is_open() -> bool { active != NONE }

// Begins the active dialog's popup, `dw` by `dh`, centered in the window
// (`w` by `h`) a little above the middle.
fn begin(ctx: ui::Context, title: const u8[:], w: f32, h: f32, dw: f32, dh: f32) -> bool {
    let x = max(0.0, (w - dw) / 2.0);
    let y = max(0.0, (h - dh) / 3.0);
    let flags = ui::WINDOW_TITLE | ui::WINDOW_BORDER | ui::WINDOW_NO_SCROLLBAR;
    return ui::popup_begin(ctx, ui::POPUP_STATIC, title, flags, ui::rect(x, y, dw, dh));
}

fn end(ctx: ui::Context) {
    fresh = false;
    ui::popup_end(ctx);
}

fn escape() -> bool { gfx::key_pressed("Escape") }
fn enter() -> bool { gfx::key_pressed("Return") || gfx::key_pressed("Keypad Enter") }

fn bold(ctx: ui::Context, text: const u8[:]) {
    ui::style_push_font(ctx, theme::fonts.bold);
    ui::label(ctx, text, ui::TEXT_LEFT);
    ui::style_pop_font(ctx);
}

fn subtle(ctx: ui::Context, text: const u8[:]) { ui::label_colored(ctx, text, ui::TEXT_LEFT, theme::pal.subtle); }

fn wrapped(ctx: ui::Context, text: const u8[:], color: ui::Color) { ui::label_colored_wrap(ctx, text, color); }

// A one-line text field, focused the first frame its dialog shows.
fn field(ctx: ui::Context, text: u8[..512]&) -> i64 {
    // Opened with its text selected (NameBox.SelectAll).
    let flags = ui::EDIT_FIELD | ui::EDIT_SIG_ENTER | (if fresh { ui::EDIT_AUTO_SELECT } else { 0 });
    if fresh { ui::edit_focus(ctx, flags); }
    return ui::edit_string(ctx, flags, text, ui::FILTER_DEFAULT);
}

fn committed(state: i64) -> bool { (state & ui::EDIT_COMMITTED) != 0 }

// A row of buttons at the right: the widths of `labels`; the index clicked or -1.
fn button_w(label: const u8[:]) -> f32 { max(92.0, ui::text_width(theme::fonts.text, label) + 28.0) }

fn right_buttons(ctx: ui::Context, total_w: f32, left: const u8[:], labels: const u8[:][:]) -> i64 {
    ui::layout_row_begin(ctx, ui::STATIC, 28.0, labels.len + 2);
    var clicked = -1;
    let lw = if left.len > 0 { button_w(left) } else { 0.0 };
    ui::layout_row_push(ctx, lw);
    if left.len > 0 { if ui::button_label(ctx, left) { clicked = 100; } } else { ui::spacing(ctx, 1); }
    var used = lw + 8.0 * (labels.len + 1);
    for l in labels { used += button_w(l); }
    ui::layout_row_push(ctx, max(0.0, total_w - used - 24.0));
    ui::spacing(ctx, 1);
    for l, i in labels {
        ui::layout_row_push(ctx, button_w(l));
        if ui::button_label(ctx, l) { clicked = i; }
    }
    ui::layout_row_end(ctx);
    return clicked;
}

fn swatch(ctx: ui::Context, hex: const u8[:]) -> bool { ui::button_color(ctx, ui::rgb_hex(hex)) }

// A 10 by 10 square of the color in the next place of the row; nothing for no color.
fn swatch_dot(ctx: ui::Context, hex: const u8[:]) {
    let state, r = ui::widget(ctx);
    if hex.len == 0 || state == ui::WIDGET_INVALID { return; }
    ui::fill_rect(ctx, ui::rect(r.x + 1.0, r.y + (r.h - 10.0) / 2.0, 10.0, 10.0), 2.0, ui::rgb_hex(hex));
}
