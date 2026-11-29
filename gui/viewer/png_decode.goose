// PNG to RGBA8, for PNG files in the archives and the thumbnail cache. The
// C# had Avalonia's decoder; gfx only loads PNGs from a path on the main
// thread, and these are decoded in workers. Non-interlaced images of every
// colour type and depth; an interlaced one is refused.

import std;
import core.bytes;
import core.zlib;
namespace viewer;

struct PngHeader { width: u32, height: u32, depth: u8, color: u8, interlace: u8 }

fn png_channels(color: u8) -> i64 {
    match color { 0 => 1, 2 => 3, 3 => 1, 4 => 2, 6 => 4, _ => 0 }
}

fn paeth(a: i64, b: i64, c: i64) -> i64 {
    let p = a + b - c;
    let pa = abs(p - a);
    let pb = abs(p - b);
    let pc = abs(p - c);
    if pa <= pb && pa <= pc { return a; }
    if pb <= pc { return b; }
    return c;
}

// Undoes the per-row filters in place; rows are `stride` bytes after their
// filter byte, `bpp` bytes per pixel (at least one).
fn unfilter(raw: u8[>..]&, rows: i64, stride: i64, bpp: i64) -> bool {
    for y in rows {
        let at = y * (stride + 1);
        let f = raw[at];
        let row = at + 1;
        let prev = row - stride - 1;
        for x in stride {
            let a: i64 = if x >= bpp { raw[row + x - bpp] } else { 0 };
            let b: i64 = if y > 0 { raw[prev + x] } else { 0 };
            let c: i64 = if y > 0 && x >= bpp { raw[prev + x - bpp] } else { 0 };
            let v: i64 = raw[row + x];
            let r = match f {
                0 => v,
                1 => v + a,
                2 => v + b,
                3 => v + (a + b) / 2,
                4 => v + paeth(a, b, c),
                _ => -1,
            };
            if r < 0 { return false; }
            raw[row + x] = (r & 0xff) as! u8;
        }
    }
    return true;
}

// The raw value of sample `index` of row `row` (filter byte excluded).
fn raw_sample(raw: const u8[:], row: i64, index: i64, depth: u8) -> i64 {
    if depth == 8 { return raw[row + index]; }
    if depth == 16 { return (raw[row + index * 2] as i64) << 8 | raw[row + index * 2 + 1]; }
    let d: i64 = depth;
    let per = 8 / d;
    let byte: i64 = raw[row + index / per];
    return (byte >> (8 - d * (index % per + 1))) & ((1 << d) - 1);
}

// The same sample scaled to 8 bits.
fn sample(raw: const u8[:], row: i64, index: i64, depth: u8) -> u8 {
    if depth == 8 { return raw[row + index]; }
    if depth == 16 { return raw[row + index * 2]; }
    let d: i64 = depth;
    return (raw_sample(raw, row, index, depth) * 255 / ((1 << d) - 1)) as! u8;
}

fn depth_ok(color: u8, depth: u8) -> bool {
    match color {
        0 => depth == 1 || depth == 2 || depth == 4 || depth == 8 || depth == 16,
        3 => depth == 1 || depth == 2 || depth == 4 || depth == 8,
        2, 4, 6 => depth == 8 || depth == 16,
        _ => false,
    }
}

// Decodes `data`, appending width * height * 4 bytes to `out`.
fn decode_png(data: const u8[:], out: u8[>..]&) -> u32, u32, bool {
    if data.len < 8 || data[..8] != "\x89PNG\r\n\x1a\n" { return 0, 0, false; }
    var h = PngHeader { 0, 0, 0, 0, 0 };
    var palette: u8[>..] = [];
    var alpha: u8[>..] = [];
    var idat: u8[>..] = [];
    var at = 8;
    var have_header = false;
    while bytes::fits(data, at, 8) {
        let len = bytes::u32be(data, at) as i64;
        let kind = data[at + 4..at + 8];
        guard bytes::fits(data, at + 8, len) else { return 0, 0, false; }
        let body = data[at + 8..at + 8 + len];
        if kind == "IHDR" && len >= 13 {
            h = PngHeader { bytes::u32be(body, 0), bytes::u32be(body, 4), body[8], body[9], body[12] };
            have_header = true;
        } else if kind == "PLTE" {
            palette.append(body);
        } else if kind == "tRNS" {
            alpha.append(body);
        } else if kind == "IDAT" {
            idat.append(body);
        } else if kind == "IEND" {
            break;
        }
        at += 12 + len;
    }
    guard have_header && h.width > 0 && h.height > 0 && h.interlace == 0 && depth_ok(h.color, h.depth) else {
        return 0, 0, false;
    }
    let w = h.width as i64;
    let ht = h.height as i64;
    guard w * ht <= 1 << 28 else { return 0, 0, false; }
    let ch = png_channels(h.color);
    let depth: i64 = h.depth;
    let stride = (w * ch * depth + 7) / 8;
    let bpp = max(1, ch * depth / 8);
    var raw: u8[>..] = [];
    let used, status = zlib::inflate(idat, raw);
    guard status == zlib::OK && raw.len >= ht * (stride + 1) else { return 0, 0, false; }
    guard unfilter(raw, ht, stride, bpp) else { return 0, 0, false; }

    let start = out.len;
    out.push_n(255, w * ht * 4);
    // A tRNS colour key: the grey level or RGB triple that is transparent.
    let key_grey: i64 = if h.color == 0 && alpha.len >= 2 { (alpha[0] as i64) << 8 | alpha[1] } else { -1 };
    for y in ht {
        let row = y * (stride + 1) + 1;
        for x in w {
            let o = start + (y * w + x) * 4;
            match h.color {
                0 => {
                    let g = sample(raw, row, x, h.depth);
                    out[o] = g;
                    out[o + 1] = g;
                    out[o + 2] = g;
                    if key_grey >= 0 && raw_sample(raw, row, x, h.depth) == key_grey { out[o + 3] = 0; }
                },
                2 => {
                    for k in 3 { out[o + k] = sample(raw, row, x * 3 + k, h.depth); }
                    if alpha.len >= 6 {
                        var hit = true;
                        for k in 3 {
                            let key = (alpha[k * 2] as i64) << 8 | alpha[k * 2 + 1];
                            if raw_sample(raw, row, x * 3 + k, h.depth) != key { hit = false; }
                        }
                        if hit { out[o + 3] = 0; }
                    }
                },
                3 => {
                    let i = raw_sample(raw, row, x, h.depth);
                    if i * 3 + 2 < palette.len {
                        out[o] = palette[i * 3];
                        out[o + 1] = palette[i * 3 + 1];
                        out[o + 2] = palette[i * 3 + 2];
                    }
                    if i < alpha.len { out[o + 3] = alpha[i]; }
                },
                4 => {
                    let g = sample(raw, row, x * 2, h.depth);
                    out[o] = g;
                    out[o + 1] = g;
                    out[o + 2] = g;
                    out[o + 3] = sample(raw, row, x * 2 + 1, h.depth);
                },
                _ => {
                    for k in 4 { out[o + k] = sample(raw, row, x * 4 + k, h.depth); }
                },
            }
        }
    }
    return h.width, h.height, true;
}

// Box-filtered downscale of RGBA (or a plain copy when it is no bigger), for
// thumbnails: Bitmap.DecodeToWidth kept the aspect ratio.
fn scale_rgba(src: const u8[:], w: i64, h: i64, nw: i64, nh: i64, out: u8[>..]&) {
    out.clear();
    if nw >= w && nh >= h { out.append(src); return; }
    out.push_n(0, nw * nh * 4);
    for y in nh {
        let y0 = y * h / nh;
        let y1 = max(y0 + 1, (y + 1) * h / nh);
        for x in nw {
            let x0 = x * w / nw;
            let x1 = max(x0 + 1, (x + 1) * w / nw);
            var acc: i64[4] = [0; 4];
            for sy in y0..y1 {
                for sx in x0..x1 {
                    let s = (sy * w + sx) * 4;
                    for k in 4 { acc[k] += src[s + k]; }
                }
            }
            let n = (y1 - y0) * (x1 - x0);
            let o = (y * nw + x) * 4;
            for k in 4 { out[o + k] = (acc[k] / n) as! u8; }
        }
    }
}
