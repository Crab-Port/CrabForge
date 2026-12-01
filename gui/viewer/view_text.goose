// A read-only monospace text box (the C# TextBox with IsReadOnly,
// NoWrap and both scroll bars): only the lines and columns in view are
// laid out, so a 2 MiB XML or a 64 KiB hex dump scrolls as fast as a
// short one. Nuklear labels cannot be selected; Ctrl+C copies the whole
// text instead.

import std;
import gfx;
import ui;
import gui.gate;
import gui.theme;
namespace viewer;

root struct TextView {
    id: u8[..24] = [],
    starts: i64[>..] = [],      // where each line begins in the text
    cols: i64 = 0,              // the longest line, in bytes
    len: i64 = -1,              // the text's length when `starts` was made
    stamp: i64 = 0,             // changes with the text, so a new one scrolls to the top
    seen: i64 = -1,
}

// Call when the text changes, so the lines are measured again.
fn reset_text(v: TextView&) {
    v.len = -1;
    v.stamp++;
}

fn measure(v: TextView&, text: const u8[:]) {
    v.starts.clear();
    v.cols = 0;
    var at = 0;
    v.starts.push(0);
    for c, i in text {
        if c == '\n' {
            v.cols = max(v.cols, i - at);
            at = i + 1;
            v.starts.push(at);
        }
    }
    v.cols = max(v.cols, text.len - at);
    v.len = text.len;
}

fn line_of(v: const TextView&, text: const u8[:], i: i64) -> const u8[:] {
    let a = v.starts[i];
    var b = if i + 1 < v.starts.len { v.starts[i + 1] - 1 } else { text.len };
    if b > a && text[b - 1] == '\r' { b -= 1; }
    return text[a..max(a, b)];
}

// Draws the text in a `w` by `h` box at the current row, with `pad` inside.
fn text_box(ctx: ui::Context, v: TextView&, text: const u8[:], w: f32, h: f32, pad_x: f32, pad_y: f32,
            bg: ui::Color) {
    if v.len != text.len { measure(v, text); }
    let font = theme::fonts.mono;
    let cw = max(1.0, ui::text_width(font, "MMMMMMMMMM") / 10.0);
    // A TextBox's line in Consolas or Cascadia Mono at 12 px: 14 apart.
    let lh: f32 = 14.0;
    ui::layout_row_dynamic(ctx, h, 1);
    let r = ui::widget_bounds(ctx);
    ui::fill_rect(ctx, r, 0.0, bg);
    let s0 = ui::style(ctx);
    var s = s0;
    s.window.group_padding = float2 { pad_x, pad_y };
    s.window.spacing = float2 { 0.0, 0.0 };
    s.window.fixed_background = ui::style_item_hide();
    ui::push_style(ctx, s);
    defer ui::pop_style(ctx);
    if v.seen != v.stamp {
        ui::group_set_scroll(ctx, v.id, 0, 0);
        v.seen = v.stamp;
    }
    let scroll = ui::group_get_scroll(ctx, v.id);
    guard ui::group_begin(ctx, v.id, 0) else { return; }
    defer ui::group_end(ctx);
    if gate::hovering(ctx, r) && (gfx::key_down("Left Ctrl") || gfx::key_down("Right Ctrl")) &&
       gfx::key_pressed("C") {
        gfx::set_clipboard(text);
    }
    ui::style_push_font(ctx, font);
    defer ui::style_pop_font(ctx);
    // Rows as tall as a line, not the font height plus Nuklear's padding.
    ui::layout_set_min_row_height(ctx, 1.0);
    defer ui::layout_reset_min_row_height(ctx);

    let lines = v.starts.len;
    let view_h = h - 2.0 * pad_y;
    let view_w = w - 2.0 * pad_x - 16.0;
    let first = clamp((scroll.y / lh) as! i64, 0, lines);
    let last = clamp(first + (view_h / lh) as! i64 + 2, 0, lines);
    let col0 = max(0, (scroll.x / cw) as! i64);
    let ncols = (view_w / cw) as! i64 + 2;
    let full_w = max(view_w, v.cols * cw + 4.0);
    // Lines above and below the view are one tall empty row each.
    if first > 0 { ui::layout_row_static(ctx, first * lh, 1, 1); ui::spacer(ctx); }
    let color = theme::pal.text;
    for i in first..last {
        let line = line_of(v, text, i);
        let a = min(col0, line.len);
        let b = min(line.len, col0 + ncols);
        ui::layout_row_begin(ctx, ui::STATIC, lh, 3);
        ui::layout_row_push(ctx, a * cw);
        ui::spacer(ctx);
        ui::layout_row_push(ctx, max(1.0, (b - a) * cw + cw));
        ui::label_colored(ctx, line[a..b], ui::TEXT_LEFT, color);
        ui::layout_row_push(ctx, max(1.0, full_w - (b + 1) * cw));
        ui::spacer(ctx);
        ui::layout_row_end(ctx);
    }
    if last < lines { ui::layout_row_static(ctx, (lines - last) * lh, 1, 1); ui::spacer(ctx); }
}
