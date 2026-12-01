// The preview's waveform (Controls/WaveformControl.cs): 512 min/max/RMS
// bins of the mono mix, drawn one line per pixel column, the played part
// in the accent colors, and a click or drag on it to seek.

import std;
import math;
import ui;
import gui.gate;
import gui.theme;
namespace audioplay;

let BIN_COUNT = 512;

struct Bin { lo: f32, hi: f32, rms: f32 }

fn compute_bins(channels: i32, samples: const i16[:], out: Bin[>..]&) {
    out.clear();
    guard channels > 0 && samples.len > 0 else { return; }
    let ch = channels as i64;
    let frames = samples.len / ch;
    guard frames > 0 else { return; }
    let count = min(BIN_COUNT, frames);
    let per_bin = frames / (count as f64);
    for b in count {
        let start = (b * per_bin) as! i64;
        let end = min(frames, max(start + 1, ((b + 1) * per_bin) as! i64));
        // Only every step-th frame, about 64 a bin, as the C# samples since v0.9.1.
        let step = max(1, (end - start) / 64);
        var lo: f32 = 1.0;
        var hi: f32 = -1.0;
        var sum_sq = 0.0;
        var n = 0;
        var f = start;
        while f < end {
            defer f += step;
            var mono: f32 = 0.0;
            let at = f * ch;
            for c in ch { mono += samples[at + c]; }
            mono /= ch * 32768.0;
            if mono < lo { lo = mono; }
            if mono > hi { hi = mono; }
            sum_sq += mono * mono;
            n++;
        }
        let rms: f32 = if n > 0 { sqrt(sum_sq / n) as f32 } else { 0.0 };
        out.push(Bin { lo: clamp(lo, -1.0, 1.0), hi: clamp(hi, -1.0, 1.0), rms: clamp(rms, 0.0, 1.0) });
    }
}

// Which control a drag began on (SCRUB_*), which keeps it until release.
let SCRUB_NONE = 0;
let SCRUB_WAVE = 1;
let SCRUB_BAR = 2;
// For a second waveform and seek bar on screen (the viewer window's).
let SCRUB_VIEWER_WAVE = 3;
let SCRUB_VIEWER_BAR = 4;
var scrubbing = SCRUB_NONE;

fn hex_rgba(v: u32, a: i64) -> ui::Color { ui::rgba((v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff, a) }

// Draws the waveform in the next `h` high row. Returns the 0..1 place
// being scrubbed (-1 when not), and whether the scrub ended this frame.
// `id` tells this waveform's drags from another's (SCRUB_*).
fn waveform(ctx: ui::Context, wave: const Bin[:], progress: f64, h: f32, id: i64 = SCRUB_WAVE) -> f64, bool {
    ui::layout_row_dynamic(ctx, h, 1);
    return waveform_here(ctx, wave, progress, id);
}

// The waveform in the next widget's place, wherever the caller put it.
fn waveform_here(ctx: ui::Context, wave: const Bin[:], progress: f64, id: i64 = SCRUB_WAVE) -> f64, bool {
    let state, r = ui::widget(ctx);
    guard state != ui::WIDGET_INVALID && r.w > 2.0 && r.h > 2.0 else { return -1.0, false; }
    // The C#'s 1 px #333338 pen straddles the control's edge, which clips its
    // outer half: the edge pixels are half border, half background.
    ui::fill_rect(ctx, r, 4.0, hex_rgba(0x232328, 255));
    ui::fill_rect(ctx, ui::rect(r.x + 1.0, r.y + 1.0, r.w - 2.0, r.h - 2.0), 3.0, hex_rgba(0x141418, 255));
    let mid = r.y + r.h * 0.5;
    // The zero line's 1 px pen centred on `mid`: on a whole pixel it lies half
    // in each of the rows around it.
    let zero_top = mid - 0.5;
    let zf = zero_top - floor(zero_top);
    ui::fill_rect(ctx, ui::rect(r.x + 1.0, floor(zero_top), r.w - 2.0, 1.0), 0.0, ui::rgba(255, 255, 255, round(0x45 * (1.0 - zf)) as! i64));
    if zf > 0.0 { ui::fill_rect(ctx, ui::rect(r.x + 1.0, floor(zero_top) + 1.0, r.w - 2.0, 1.0), 0.0, ui::rgba(255, 255, 255, round(0x45 * zf) as! i64)); }

    let p = clamp(progress, 0.0, 1.0);
    if wave.len > 0 {
        let amp = (r.h - 6.0) * 0.5;
        let play_x = (p * r.w) as f32;
        let steps = min(wave.len, max(1, r.w as! i64));
        for i in steps {
            let b0 = i * wave.len / steps;
            let b1 = max(b0 + 1, (i + 1) * wave.len / steps);
            var lo: f32 = 1.0;
            var hi: f32 = -1.0;
            var rms: f32 = 0.0;
            for b in b0..b1 {
                lo = min(lo, wave[b].lo);
                hi = max(hi, wave[b].hi);
                rms = max(rms, wave[b].rms);
            }
            let x = (i + 0.5) / steps * r.w;
            let played = x <= play_x && progress > 0.001;
            var top = mid - hi * amp;
            var bot = mid - lo * amp;
            if bot - top < 1.0 { top = mid - 0.5; bot = mid + 0.5; }
            // The C#'s 1.2 px pens centred on a pixel column cover it whole;
            // Nuklear's anti-aliased line that thin would only tint it.
            let col = floor(r.x + x);
            let peak = if played { hex_rgba(0x3b82f6, 255) } else { hex_rgba(0x4b6399, 255) };
            column(ctx, col, top, bot, peak);
            let rms_px = rms * amp;
            if rms_px >= 1.0 {
                let fill = if played { hex_rgba(0x93c5fd, 255) } else { hex_rgba(0x6e86bc, 255) };
                column(ctx, col, mid - rms_px, mid + rms_px, fill);
            }
        }
        if progress > 0.001 {
            ui::stroke_line(ctx, r.x + play_x, r.y + 2.0, r.x + play_x, r.y + r.h - 2.0, 1.5, ui::rgb(255, 255, 255));
        }
    }
    return scrub(ctx, id, state, r, wave.len > 0, "Click or drag waveform to seek");
}

// One pixel column of `c` from `top` to `bot`, its ends as much covered as
// the line reaches into them, as the C#'s anti-aliased pen ends are.
fn column(ctx: ui::Context, x: f32, top: f32, bot: f32, c: ui::Color) {
    let t = ceil(top);
    let b = floor(bot);
    if b < t {
        ui::fill_rect(ctx, ui::rect(x, b, 1.0, 1.0), 0.0, cover(c, bot - top));
        return;
    }
    if t > top { ui::fill_rect(ctx, ui::rect(x, t - 1.0, 1.0, 1.0), 0.0, cover(c, t - top)); }
    if b > t { ui::fill_rect(ctx, ui::rect(x, t, 1.0, b - t), 0.0, c); }
    if bot > b { ui::fill_rect(ctx, ui::rect(x, b, 1.0, 1.0), 0.0, cover(c, bot - b)); }
}

fn cover(c: ui::Color, part: f32) -> ui::Color { ui::rgba(c.r, c.g, c.b, round(c.a * part) as! i64) }

// Press inside starts a scrub; it follows the mouse until the button lifts.
fn scrub(ctx: ui::Context, id: i64, state: i64, r: ui::Rect, enabled: bool, tip: const u8[:]) -> f64, bool {
    let m = ui::input_mouse(ctx);
    let ratio = clamp(((m.pos.x - r.x) / r.w) as f64, 0.0, 1.0);
    if scrubbing != id {
        if scrubbing == SCRUB_NONE && enabled && state == ui::WIDGET_VALID &&
           gate::click_down_in(ctx, ui::BUTTON_LEFT, r) {
            scrubbing = id;
            return ratio, false;
        }
        if state == ui::WIDGET_VALID && gate::hovering(ctx, r) { theme::show_tip(ctx, tip); }
        return -1.0, false;
    }
    if ui::input_is_mouse_down(ctx, ui::BUTTON_LEFT) { return ratio, false; }
    scrubbing = SCRUB_NONE;
    return ratio, true;
}

// The seek bar under the waveform: a 4 px track, its played part, a thumb.
fn seek_bar(ctx: ui::Context, progress: f64, enabled: bool, track: ui::Color, id: i64 = SCRUB_BAR) -> f64, bool {
    let state, r = ui::widget(ctx);
    guard state != ui::WIDGET_INVALID && r.w > 2.0 else { return -1.0, false; }
    let mid = r.y + r.h * 0.5;
    let accent = hex_rgba(0x3b82f6, 255);
    ui::fill_rect(ctx, ui::rect(r.x, mid - 2.0, r.w, 4.0), 2.0, track);
    let x = (clamp(progress, 0.0, 1.0) * r.w) as f32;
    ui::fill_rect(ctx, ui::rect(r.x, mid - 2.0, x, 4.0), 2.0, accent);
    ui::fill_circle(ctx, ui::rect(r.x + x - 5.0, mid - 5.0, 10.0, 10.0), accent);
    return scrub(ctx, id, state, r, enabled, "Click or drag to seek");
}
