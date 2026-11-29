// Drawing helpers the Explorer and Favorites lists share: text cut with an
// ellipsis to its column, text fields with a placeholder, and buttons with
// a tooltip.

import std;
import vec;
import gfx;
import ui;
import gui.theme;
namespace explorer;

let ELLIPSIS = "\xe2\x80\xa6";

fn ctrl_down() -> bool { gfx::key_down("Left Ctrl") || gfx::key_down("Right Ctrl") }
fn shift_down() -> bool { gfx::key_down("Left Shift") || gfx::key_down("Right Shift") }
fn alt_down() -> bool { gfx::key_down("Left Alt") || gfx::key_down("Right Alt") }
fn no_mods() -> bool { !ctrl_down() && !shift_down() && !alt_down() }

fn char_start(s: const u8[:], at: i64) -> i64 {
    var i = at;
    while i > 0 && i < s.len && (s[i] & 0xc0) == 0x80 { i--; }
    return i;
}

// The longest prefix of `s` that fits `w` with an ellipsis after it.
fn fitted(f: ui::Font, s: const u8[:], w: f32, out: u8[>..]&) {
    out.clear();
    if ui::text_width(f, s) <= w { out.append(s); return; }
    let ew = ui::text_width(f, ELLIPSIS);
    var lo = 0;
    var hi = s.len;
    while lo < hi {
        let mid = char_start(s, (lo + hi + 1) / 2);
        if mid <= lo { break; }
        if ui::text_width(f, s[..mid]) + ew <= w { lo = mid; } else { hi = mid - 1; }
    }
    out.append(s[..char_start(s, lo)]);
    out.append(ELLIPSIS);
}

let CLEAR = ui::Color { 0, 0, 0, 0 };

// Text in `r`, vertically centered, cut to fit, left or right aligned.
fn text_in(ctx: ui::Context, r: ui::Rect, s: const u8[:], f: ui::Font, color: ui::Color, right: bool) {
    if r.w <= 2.0 || s.len == 0 { return; }
    var t: u8[>..] = [];
    fitted(f, s, r.w, t);
    let tw = ui::text_width(f, t);
    let h = ui::info(f).height;
    let x = if right { r.x + r.w - tw } else { r.x };
    ui::draw_text(ctx, ui::rect(x, r.y + (r.h - h) / 2.0, tw + 1.0, h), t, f, CLEAR, color);
}

// A Lucide glyph in `r`, vertically centered; never cut to an ellipsis.
fn glyph_in(ctx: ui::Context, r: ui::Rect, glyph: const u8[:], color: ui::Color) {
    let f = theme::fonts.text;
    let w = ui::text_width(f, glyph) + 1.0;
    let h = ui::info(f).height;
    ui::draw_text(ctx, ui::rect(r.x, r.y + (r.h - h) / 2.0, w, h), glyph, f, CLEAR, color);
}

// A one-line text field showing `placeholder` while empty and unfocused.
fn field_with_placeholder(ctx: ui::Context, text: u8[..256]&, placeholder: const u8[:], focus: bool, flags: i64) -> i64 {
    let r = ui::widget_bounds(ctx);
    // Focused from a key (Ctrl+F, Ctrl+G) the text is selected, as SelectAll did.
    let f = if focus { flags | ui::EDIT_AUTO_SELECT } else { flags };
    if focus { ui::edit_focus(ctx, f); }
    let state = ui::edit_string(ctx, f, text, ui::FILTER_DEFAULT);
    if text.len == 0 && (state & ui::EDIT_ACTIVE) == 0 {
        text_in(ctx, ui::rect(r.x + 6.0, r.y, r.w - 12.0, r.h), placeholder, theme::fonts.text, theme::pal.subtle, false);
    }
    return state;
}

// A disabled one keeps its frame and dims its label, as Avalonia draws it,
// rather than Nuklear's darkened whole button.
fn tool_button(ctx: ui::Context, label: const u8[:], tip: const u8[:], enabled: bool) -> bool {
    if tip.len > 0 && ui::widget_is_hovered(ctx) { ui::tooltip(ctx, tip); }
    if enabled { return ui::button_label(ctx, label); }
    var st = ui::style(ctx).button;
    st.hover = st.normal;
    st.active = st.normal;
    st.text_normal = theme::with_alpha(theme::pal.subtle, 140);
    st.text_hover = st.text_normal;
    st.text_active = st.text_normal;
    ui::button_label_styled(ctx, st, label);
    return false;
}

fn hex_color(hex: const u8[:], alpha: i64) -> ui::Color {
    let c = ui::rgb_hex(hex);
    return ui::rgba(c.r, c.g, c.b, alpha);
}

let STAR_COLOR = "#F59E0B";
