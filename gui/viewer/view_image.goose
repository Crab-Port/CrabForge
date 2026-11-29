// The image view: the decoded pixels on a checkerboard in the viewport
// colour, fitted (never enlarged) or zoomed 10%..1600% with the wheel,
// dragged to pan, double-clicked back to Fit; R, G, B and A toggles
// (ViewerWindow's ImageHost and PreviewViewModel's channel view).

import std;
import math;
import gfx;
import ui;
import gui.theme;
import gui.viewer.logic;
namespace viewer;

root struct Picture {
    tex: gfx::Texture = gfx::Texture { 0 },
    w: i64 = 0,
    h: i64 = 0,
    rgba: u8[>..] = [],             // the decoded pixels, before the channel view
}

var pic = Picture {};
var chan: bool[4] = [true, true, true, true];
var zoomed = false;
var zoom = 1.0;
var pan_x = 0.0;
var pan_y = 0.0;
var panning = false;
var pan_from = float2 { 0.0, 0.0 };
var checker = gfx::Texture { 0 };

let CHECKER = 256;
let CHECK_CELL = 8;

fn has_channel_filter() -> bool { !chan[0] || !chan[1] || !chan[2] || !chan[3] }

fn clear_picture() {
    if pic.tex.id != 0 { gfx::release(pic.tex); }
    pic.tex = gfx::Texture { 0 };
    pic.w = 0;
    pic.h = 0;
    pic.rgba.clear();
}

fn upload_view() {
    guard pic.w > 0 && pic.h > 0 && pic.rgba.len == pic.w * pic.h * 4 else { return; }
    if pic.tex.id == 0 { pic.tex = gfx::texture2d(pic.w, pic.h); }
    if !has_channel_filter() {
        gfx::update_texture(pic.tex, pic.rgba);
        return;
    }
    var view: u8[>..] = [];
    channel_view(pic.rgba, chan[0], chan[1], chan[2], chan[3], view);
    gfx::update_texture(pic.tex, view);
}

// SetRawRgba: new pixels, shown through the current channel toggles.
fn set_picture(rgba: const u8[:], w: i64, h: i64) {
    clear_picture();
    guard w > 0 && h > 0 && rgba.len == w * h * 4 else { return; }
    pic.w = w;
    pic.h = h;
    pic.rgba.append(rgba);
    upload_view();
}

fn reset_channels() { for i in 4 { chan[i] = true; } }

fn reset_zoom() {
    zoomed = false;
    pan_x = 0.0;
    pan_y = 0.0;
}

fn ensure_checker() {
    guard checker.id == 0 else { return; }
    var px: u8[>..] = [];
    for y in CHECKER {
        for x in CHECKER {
            let dark = (x / CHECK_CELL + y / CHECK_CELL) % 2 == 1;
            let v: u8 = if dark { 0x2a } else { 0x36 };
            px.append([v, v, v, 255]);
        }
    }
    checker = gfx::texture2d(CHECKER, CHECKER);
    gfx::update_texture(checker, px);
}

// The checkerboard under `r`, tiled from the image's corner, cut to `clip`.
fn draw_checker(ctx: ui::Context, r: ui::Rect, clip: ui::Rect) {
    ensure_checker();
    let x0 = max(r.x, clip.x);
    let y0 = max(r.y, clip.y);
    let x1 = min(r.x + r.w, clip.x + clip.w);
    let y1 = min(r.y + r.h, clip.y + clip.h);
    guard x1 > x0 && y1 > y0 else { return; }
    ui::push_scissor(ctx, ui::rect(x0, y0, x1 - x0, y1 - y0));
    let tile: f32 = CHECKER;
    var ty = r.y + floor((y0 - r.y) / tile) * tile;
    while ty < y1 {
        var tx = r.x + floor((x0 - r.x) / tile) * tile;
        while tx < x1 {
            ui::draw_image(ctx, ui::rect(tx, ty, tile, tile), ui::texture_image(checker), ui::rgb(255, 255, 255));
            tx += tile;
        }
        ty += tile;
    }
}

// The pixel rectangle in a host `h` (in ui units), and what is visible of it.
fn image_rect(host: ui::Rect) -> ui::Rect {
    let iw: f64 = pic.w;
    let ih: f64 = pic.h;
    if !zoomed {
        let s = fit_scale(host.w, host.h, iw, ih);
        let w = iw * s;
        let h = ih * s;
        return ui::rect((host.x + (host.w - w) * 0.5) as f32, (host.y + (host.h - h) * 0.5) as f32, w as f32, h as f32);
    }
    let w = iw * zoom;
    let h = ih * zoom;
    pan_x = clamp_offset(pan_x, w, host.w);
    pan_y = clamp_offset(pan_y, h, host.h);
    let x = if w <= host.w { host.x + (host.w - w) * 0.5 } else { host.x - pan_x };
    let y = if h <= host.h { host.y + (host.h - h) * 0.5 } else { host.y - pan_y };
    return ui::rect(x as f32, y as f32, w as f32, h as f32);
}

// The image host: draws into the whole of `host`, which the caller has
// taken with ui::widget; `live` when it may take the mouse.
fn image_host(ctx: ui::Context, host: ui::Rect, live: bool, hint: const u8[:]) {
    defer ui::push_scissor(ctx, ui::window_get_bounds(ctx));
    ui::push_scissor(ctx, host);
    ui::fill_rect(ctx, host, 0.0, theme::pal.viewport);
    let over = live && ui::input_is_mouse_hovering_rect(ctx, host);
    if pic.tex.id != 0 && pic.w > 0 {
        let m = ui::input_mouse(ctx);
        if over && m.scroll_delta.y != 0.0 {
            let fit = fit_scale(host.w, host.h, pic.w, pic.h);
            zoom = wheel_zoom(zoomed, zoom, fit, m.scroll_delta.y > 0.0);
            zoomed = true;
        }
        if over && ui::input_is_mouse_click_down_in_rect(ctx, ui::BUTTON_DOUBLE, host, true) { reset_zoom(); }
        if zoomed && over && ui::input_is_mouse_click_down_in_rect(ctx, ui::BUTTON_LEFT, host, true) {
            panning = true;
            pan_from = m.pos;
        }
        if panning {
            if !ui::input_is_mouse_down(ctx, ui::BUTTON_LEFT) {
                panning = false;
            } else {
                pan_x = max(0.0, pan_x - (m.pos.x - pan_from.x));
                pan_y = max(0.0, pan_y - (m.pos.y - pan_from.y));
                pan_from = m.pos;
            }
        }
        let r = image_rect(host);
        draw_checker(ctx, r, host);
        ui::push_scissor(ctx, host);
        ui::draw_image(ctx, r, ui::texture_image(pic.tex), ui::rgb(255, 255, 255));
    }
    hint_text(ctx, host, hint);
}

// The faint "Wheel: zoom ..." line in a viewport's bottom-left corner.
// Text drawn at `x` in `r`, centred vertically (draw_text puts it at the top).
fn text_at(ctx: ui::Context, r: ui::Rect, x: f32, text: const u8[:], font: ui::Font, color: ui::Color) {
    let lh = ui::info(font).height;
    ui::draw_text(ctx, ui::rect(x, r.y + (r.h - lh) * 0.5, ui::text_width(font, text) + 2.0, lh), text, font,
                  ui::rgba(0, 0, 0, 0), color);
}

fn hint_text(ctx: ui::Context, host: ui::Rect, text: const u8[:]) {
    let font = theme::fonts.small;
    let lh = ui::info(font).height;
    ui::draw_text(ctx, ui::rect(host.x + 10.0, host.y + host.h - 8.0 - lh, ui::text_width(font, text) + 2.0, lh), text,
                  font, ui::rgba(0, 0, 0, 0), ui::rgba(255, 255, 255, 0x80));
}
