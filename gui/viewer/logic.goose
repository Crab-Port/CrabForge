// What the viewer works out without a window: dumps, sizes and clocks, zoom
// steps, channel views and export names. Free of gfx, ui and threads, so the
// in-process tests can import it. Numbers are written as .NET's formats
// write them (core/netfmt).

import std;
import math;
import core.netfmt;
import core.index.game_index;
namespace viewer;

let MAX_TEXT_BYTES = 2 << 20;
let HEX_BYTES = 64 << 10;

// RowItem.FormatSize.
fn format_size(out: u8[>..]&, b: u64) {
    let kb: u64 = 1 << 10;
    let mb: u64 = 1 << 20;
    let gb: u64 = 1 << 30;
    if b >= gb {
        netfmt::fixed(out, b / 1073741824.0, 2);
        out.append(" GB");
    } else if b >= mb {
        netfmt::fixed(out, b / 1048576.0, 1);
        out.append(" MB");
    } else if b >= kb {
        netfmt::fixed(out, b / 1024.0, 1);
        out.append(" KB");
    } else {
        format(out, b, " B");
    }
}

fn hex2(out: u8[>..]&, v: u64, width: i64) {
    let at = out.len;
    format_uint(out, v, 16, width, '0');
    to_upper(out[at..]);
}

// PreviewViewModel.Hex: offset, sixteen bytes split at eight, the printable
// ones, for the first HEX_BYTES.
fn hex_dump(data: const u8[:], out: u8[>..]&) {
    let n = min(data.len, HEX_BYTES);
    var i = 0;
    while i < n {
        let len = min(16, n - i);
        hex2(out, i as u64, 8);
        out.append("  ");
        for k in 16 {
            if k == 8 { out.push(' '); }
            if k < len { hex2(out, data[i + k], 2); out.push(' '); } else { out.append("   "); }
        }
        out.append(" |");
        for k in len {
            let c = data[i + k];
            out.push(if c >= 0x20 && c < 0x7f { c } else { '.' });
        }
        out.append("|\n");
        i += 16;
    }
    if data.len > n {
        out.append("... ");
        index::format_n0(out, data.len - n);
        out.append(" more bytes\n");
    }
}

fn two(out: u8[>..]&, v: i64) { format_int(out, v, 10, 2, '0'); }

// TimeSpan "mm\:ss", or "h\:mm\:ss" from an hour: the video clock.
fn format_clock(out: u8[>..]&, seconds: f64) {
    let s = floor(max(0.0, seconds) + 0.0005) as i64;
    if s >= 3600 {
        format(out, s / 3600, ":");
        two(out, s / 60 % 60);
    } else {
        two(out, s / 60);
    }
    out.push(':');
    two(out, s % 60);
}

// The scale Fit shows an image at: inside the host less a 12 margin, never
// enlarged (Stretch Uniform, StretchDirection DownOnly).
fn fit_scale(host_w: f64, host_h: f64, img_w: f64, img_h: f64) -> f64 {
    if img_w <= 0.0 || img_h <= 0.0 { return 1.0; }
    return min(1.0, min(max(1.0, host_w - 24.0) / img_w, max(1.0, host_h - 24.0) / img_h));
}

// ViewerWindow.OnImageWheel: from Fit the first step starts at the fitted
// scale (at least 5%), each notch is 1.2x, kept within 10%..1600%. A
// touchpad scrolls a fraction of a notch each frame and zooms that share:
// 1.2 to the power of the notches.
fn wheel_zoom(zoomed: bool, current: f64, fit: f64, notches: f64) -> f64 {
    let from = if zoomed { current } else { clamp(fit, 0.05, 1.0) };
    return clamp(from * pow(1.2, notches), 0.1, 16.0);
}

// ImageZoomText: Math.Round's ties go to even, as "F0" does.
fn zoom_text(out: u8[>..]&, zoomed: bool, zoom: f64) {
    if !zoomed { out.append("Fit"); return; }
    netfmt::fixed(out, zoom * 100.0, 0);
    out.push('%');
}

// A scroll offset kept inside what the content leaves to scroll.
fn clamp_offset(offset: f64, content: f64, viewport: f64) -> f64 { clamp(offset, 0.0, max(0.0, content - viewport)) }

// RebuildChannelImage: one channel on shows it as grey; several zero the
// others, alpha off meaning opaque.
fn channel_view(src: const u8[:], r: bool, g: bool, b: bool, a: bool, dst: u8[>..]&) {
    dst.clear();
    dst.push_n(0, src.len);
    let active = (if r { 1 } else { 0 }) + (if g { 1 } else { 0 }) + (if b { 1 } else { 0 }) + (if a { 1 } else { 0 });
    var i = 0;
    if active == 1 {
        let ch = if r { 0 } else if g { 1 } else if b { 2 } else { 3 };
        while i + 3 < src.len {
            let v = src[i + ch];
            dst[i] = v;
            dst[i + 1] = v;
            dst[i + 2] = v;
            dst[i + 3] = 255;
            i += 4;
        }
        return;
    }
    while i + 3 < src.len {
        dst[i] = if r { src[i] } else { 0 };
        dst[i + 1] = if g { src[i + 1] } else { 0 };
        dst[i + 2] = if b { src[i + 2] } else { 0 };
        dst[i + 3] = if a { src[i + 3] } else { 255 };
        i += 4;
    }
}

// AudioTrack.Display. The C# joined title and artist with an em dash; the
// UI rules want none, so a plain dash.
fn track_display(out: u8[>..]&, index: i64, title: const u8[:], artist: const u8[:], channels: i64,
                 rate: i64, seconds: f64) {
    if trim(title).len == 0 {
        out.append("Track ");
        two(out, index);
    } else {
        out.append(title);
        if trim(artist).len > 0 { out.append(" - "); out.append(artist); }
    }
    format(out, "    ", channels, " ch    ");
    netfmt::optional(out, rate / 1000.0, 1);
    out.append(" kHz    ");
    netfmt::fixed(out, seconds, 1);
    out.append(" s");
}

// Path.GetInvalidFileNameChars as Windows has them, so a name exported on
// Linux still copies to Windows.
fn safe_file_name(out: u8[>..]&, stem: const u8[:]) {
    for c in stem {
        let bad = c < 0x20 || c == '"' || c == '<' || c == '>' || c == '|' || c == ':' || c == '*' ||
                  c == '?' || c == '\\' || c == '/';
        out.push(if bad { '_' } else { c });
    }
}

// The frame radvideo64 wrote for `index`: frame + number + ext, the number
// counted from `base` and zero-padded to `digits`.
fn frame_path(out: u8[>..]&, dir: const u8[:], index: i64, base: i64, digits: i64, ext: const u8[:]) {
    out.append(dir);
    out.append("/frame");
    format_int(out, index + base, 10, digits, '0');
    out.append(ext);
}
