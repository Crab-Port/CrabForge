// Baseline JPEG to RGBA8, for the frames radvideo64 writes while a video
// plays (the C# loaded them with Avalonia's decoder; gfx loads only PNG and
// BMP). Huffman baseline and extended sequential, 8-bit, 1 or 3
// components, any sampling, restart intervals. Progressive is refused.
// The inverse DCT is stb_image's integer one, its constants scaled by 4096.

import std;
import core.bytes;
namespace viewer;

let ZIGZAG: u8[64] = [0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48,
                      41, 34, 27, 20, 13, 6, 7, 14, 21, 28, 35, 42, 49, 56, 57, 50, 43, 36, 29, 22,
                      15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63];

// Canonical Huffman table: the codes of each length run from `first[l]`
// with values from `start[l]` in `values`.
struct JHuff { values: u8[256], first: i32[17], count: i32[17], start: i32[17], set: bool }

struct JComp { id: u8, h: i64, v: i64, tq: i64, td: i64, ta: i64, pred: i64, stride: i64, first: i64 }

struct JBits { at: i64, acc: u64, n: i64, marker: bool }

fn jbit(d: const u8[:], b: JBits&) -> i64 {
    if b.n == 0 {
        var byte: u64 = 0;
        if !b.marker && b.at < d.len {
            byte = d[b.at];
            if byte == 0xff {
                let next = if b.at + 1 < d.len { d[b.at + 1] } else { 0xd9 };
                if next == 0 { b.at += 2; } else { b.marker = true; byte = 0; }
            } else {
                b.at += 1;
            }
        }
        b.acc = byte;
        b.n = 8;
    }
    b.n -= 1;
    return ((b.acc >> b.n) & 1) as i64;
}

fn jbits(d: const u8[:], b: JBits&, count: i64) -> i64 {
    var v = 0;
    for i in count { v = v << 1 | jbit(d, b); }
    return v;
}

fn jdecode(d: const u8[:], b: JBits&, t: const JHuff&) -> i64 {
    var code = 0;
    for l in 1..17 {
        code = code << 1 | jbit(d, b);
        let c = t.count[l];
        if c > 0 && code >= t.first[l] && code < t.first[l] + c {
            let k = t.start[l] + code - t.first[l];
            return if k < 256 { t.values[k] } else { -1 };
        }
    }
    return -1;
}

fn extend(v: i64, s: i64) -> i64 { if s > 0 && v < 1 << (s - 1) { v - (1 << s) + 1 } else { v } }

fn clamp8(x: i64) -> u8 { if x < 0 { 0 } else if x > 255 { 255 } else { x as! u8 } }

struct Idct { t0: i64, t1: i64, t2: i64, t3: i64, x0: i64, x1: i64, x2: i64, x3: i64 }

fn idct_1d(s0: i64, s1: i64, s2: i64, s3: i64, s4: i64, s5: i64, s6: i64, s7: i64) -> Idct {
    var p2 = s2;
    var p3 = s6;
    var p1 = (p2 + p3) * 2217;
    var t2 = p1 + p3 * (-7567);
    var t3 = p1 + p2 * 3135;
    p2 = s0;
    p3 = s4;
    var t0 = (p2 + p3) * 4096;
    var t1 = (p2 - p3) * 4096;
    let x0 = t0 + t3;
    let x3 = t0 - t3;
    let x1 = t1 + t2;
    let x2 = t1 - t2;
    t0 = s7;
    t1 = s5;
    t2 = s3;
    t3 = s1;
    p3 = t0 + t2;
    var p4 = t1 + t3;
    p1 = t0 + t3;
    p2 = t1 + t2;
    let p5 = (p3 + p4) * 4816;
    t0 = t0 * 1223;
    t1 = t1 * 8410;
    t2 = t2 * 12586;
    t3 = t3 * 6149;
    p1 = p5 + p1 * (-3685);
    p2 = p5 + p2 * (-10497);
    p3 = p3 * (-8034);
    p4 = p4 * (-1597);
    t3 += p1 + p4;
    t2 += p2 + p3;
    t1 += p2 + p4;
    t0 += p1 + p3;
    return Idct { t0, t1, t2, t3, x0, x1, x2, x3 };
}

// Dequantized coefficients in natural order to 8x8 samples at `out[at..]`.
fn idct_block(c: const i64[64]&, out: u8[>..]&, at: i64, stride: i64) {
    var v: i64[64] = [0; 64];
    for i in 8 {
        if c[8 + i] == 0 && c[16 + i] == 0 && c[24 + i] == 0 && c[32 + i] == 0 && c[40 + i] == 0 &&
           c[48 + i] == 0 && c[56 + i] == 0 {
            let dc = c[i] * 4;
            for r in 8 { v[r * 8 + i] = dc; }
        } else {
            let k = idct_1d(c[i], c[8 + i], c[16 + i], c[24 + i], c[32 + i], c[40 + i], c[48 + i], c[56 + i]);
            let x0 = k.x0 + 512;
            let x1 = k.x1 + 512;
            let x2 = k.x2 + 512;
            let x3 = k.x3 + 512;
            v[i] = (x0 + k.t3) >> 10;
            v[56 + i] = (x0 - k.t3) >> 10;
            v[8 + i] = (x1 + k.t2) >> 10;
            v[48 + i] = (x1 - k.t2) >> 10;
            v[16 + i] = (x2 + k.t1) >> 10;
            v[40 + i] = (x2 - k.t1) >> 10;
            v[24 + i] = (x3 + k.t0) >> 10;
            v[32 + i] = (x3 - k.t0) >> 10;
        }
    }
    for r in 8 {
        let s = r * 8;
        let k = idct_1d(v[s], v[s + 1], v[s + 2], v[s + 3], v[s + 4], v[s + 5], v[s + 6], v[s + 7]);
        let bias = 65536 + (128 << 17);
        let x0 = k.x0 + bias;
        let x1 = k.x1 + bias;
        let x2 = k.x2 + bias;
        let x3 = k.x3 + bias;
        let o = at + r * stride;
        out[o] = clamp8((x0 + k.t3) >> 17);
        out[o + 7] = clamp8((x0 - k.t3) >> 17);
        out[o + 1] = clamp8((x1 + k.t2) >> 17);
        out[o + 6] = clamp8((x1 - k.t2) >> 17);
        out[o + 2] = clamp8((x2 + k.t1) >> 17);
        out[o + 5] = clamp8((x2 - k.t1) >> 17);
        out[o + 3] = clamp8((x3 + k.t0) >> 17);
        out[o + 4] = clamp8((x3 - k.t0) >> 17);
    }
}

fn build_huff(t: JHuff&, counts: const u8[:], values: const u8[:]) {
    var code = 0;
    var k = 0;
    for l in 1..17 {
        t.first[l] = code as i32;
        t.count[l] = counts[l - 1];
        t.start[l] = k as i32;
        code = (code + counts[l - 1]) << 1;
        k += counts[l - 1];
    }
    for v, i in values { if i < 256 { t.values[i] = v; } }
    t.set = true;
}

// Decodes `data`, appending width * height * 4 bytes to `out`.
fn decode_jpeg(data: const u8[:], out: u8[>..]&) -> u32, u32, bool {
    if data.len < 4 || data[0] != 0xff || data[1] != 0xd8 { return 0, 0, false; }
    var quant: i64[256] = [0; 256];
    var dc = default<JHuff[4]>();
    var ac = default<JHuff[4]>();
    var comps: JComp[..4] = [];
    var width = 0;
    var height = 0;
    var restart = 0;
    var planes: u8[>..] = [];
    var at = 2;
    var scanned = false;
    while at + 4 <= data.len && !scanned {
        if data[at] != 0xff { at++; continue; }
        let m = data[at + 1];
        if m == 0xff { at++; continue; }
        if m == 0xd8 || (m >= 0xd0 && m <= 0xd7) || m == 0x01 { at += 2; continue; }
        if m == 0xd9 { break; }
        let len = bytes::u16be(data, at + 2) as i64;
        guard len >= 2 && bytes::fits(data, at + 2, len) else { return 0, 0, false; }
        let seg = data[at + 4..at + 2 + len];
        if m == 0xdb {
            var p = 0;
            while p < seg.len {
                let wide = seg[p] >> 4;
                let id = (seg[p] & 3) as i64;
                p++;
                for i in 64 {
                    let q: i64 = if wide != 0 { bytes::u16be(seg, p + i * 2) } else { bytes::u8at(seg, p + i) };
                    quant[id * 64 + ZIGZAG[i]] = q;
                }
                p += if wide != 0 { 128 } else { 64 };
            }
        } else if m == 0xc4 {
            var p = 0;
            while p + 17 <= seg.len {
                let class = seg[p] >> 4;
                let id = (seg[p] & 3) as i64;
                let counts = seg[p + 1..p + 17];
                var total = 0;
                for c in counts { total += c; }
                guard p + 17 + total <= seg.len else { return 0, 0, false; }
                let values = seg[p + 17..p + 17 + total];
                if class == 0 { build_huff(dc[id], counts, values); } else { build_huff(ac[id], counts, values); }
                p += 17 + total;
            }
        } else if m == 0xc0 || m == 0xc1 {
            guard seg.len >= 6 && seg[0] == 8 else { return 0, 0, false; }
            height = bytes::u16be(seg, 1);
            width = bytes::u16be(seg, 3);
            let n = seg[5] as i64;
            guard (n == 1 || n == 3) && seg.len >= 6 + n * 3 && width > 0 && height > 0 else { return 0, 0, false; }
            for i in n {
                let c = seg[6 + i * 3..9 + i * 3];
                let hs = (c[1] >> 4) as i64;
                let vs = (c[1] & 15) as i64;
                guard hs >= 1 && hs <= 4 && vs >= 1 && vs <= 4 else { return 0, 0, false; }
                comps.push(JComp { id: c[0], h: hs, v: vs, tq: c[2] & 3, td: 0, ta: 0, pred: 0, stride: 0, first: 0 });
            }
        } else if m >= 0xc2 && m <= 0xcf && m != 0xc4 && m != 0xc8 && m != 0xcc {
            return 0, 0, false;
        } else if m == 0xdd {
            restart = bytes::u16be(seg, 0);
        } else if m == 0xda {
            guard comps.len > 0 && seg.len >= 1 else { return 0, 0, false; }
            let n = seg[0] as i64;
            // Sequential baseline: one scan holds every component, interleaved.
            guard n == comps.len && seg.len >= 1 + n * 2 else { return 0, 0, false; }
            for i in n {
                let id = seg[1 + i * 2];
                let tables = seg[2 + i * 2];
                for &c in comps {
                    if c.id == id { c.td = tables >> 4 & 3; c.ta = tables & 3; }
                }
            }
            at += 2 + len;
            scanned = true;
            break;
        }
        at += 2 + len;
    }
    guard scanned && width * height <= 1 << 26 else { return 0, 0, false; }

    var hmax = 1;
    var vmax = 1;
    for c in comps { hmax = max(hmax, c.h); vmax = max(vmax, c.v); }
    let mcu_w = hmax * 8;
    let mcu_h = vmax * 8;
    let mcus_x = (width + mcu_w - 1) / mcu_w;
    let mcus_y = (height + mcu_h - 1) / mcu_h;
    var total = 0;
    for &c in comps {
        c.stride = mcus_x * c.h * 8;
        c.first = total;
        total += c.stride * mcus_y * c.v * 8;
    }
    planes.push_n(0, total);

    var b = JBits { at: at, acc: 0, n: 0, marker: false };
    var coef: i64[64] = [0; 64];
    var left = restart;
    for my in mcus_y {
        for mx in mcus_x {
            if restart > 0 {
                if left == 0 {
                    // Skip to the RSTn marker, then start the predictions over.
                    b.n = 0;
                    b.marker = false;
                    while b.at + 1 < data.len && !(data[b.at] == 0xff && data[b.at + 1] >= 0xd0 && data[b.at + 1] <= 0xd7) { b.at++; }
                    b.at += 2;
                    for &c in comps { c.pred = 0; }
                    left = restart;
                }
                left -= 1;
            }
            for &c in comps {
                guard dc[c.td].set && ac[c.ta].set else { return 0, 0, false; }
                for by in c.v {
                    for bx in c.h {
                        for i in 64 { coef[i] = 0; }
                        let s = jdecode(data, b, dc[c.td]);
                        guard s >= 0 && s <= 16 else { return 0, 0, false; }
                        c.pred += extend(jbits(data, b, s), s);
                        coef[0] = c.pred * quant[c.tq * 64];
                        var k = 1;
                        while k < 64 {
                            let rs = jdecode(data, b, ac[c.ta]);
                            guard rs >= 0 else { return 0, 0, false; }
                            let run = rs >> 4;
                            let size = rs & 15;
                            if size == 0 {
                                if run != 15 { break; }
                                k += 16;
                                continue;
                            }
                            k += run;
                            if k > 63 { break; }
                            let z = ZIGZAG[k] as i64;
                            coef[z] = extend(jbits(data, b, size), size) * quant[c.tq * 64 + z];
                            k++;
                        }
                        let px = (mx * c.h + bx) * 8;
                        let py = (my * c.v + by) * 8;
                        idct_block(coef, planes, c.first + py * c.stride + px, c.stride);
                    }
                }
            }
        }
    }

    let start = out.len;
    out.push_n(255, width * height * 4);
    for y in height {
        for x in width {
            let o = start + (y * width + x) * 4;
            if comps.len == 1 {
                let c = comps[0];
                let g = planes[c.first + y * c.stride + x];
                out[o] = g;
                out[o + 1] = g;
                out[o + 2] = g;
                continue;
            }
            var s: i64[3] = [0; 3];
            for c, i in comps {
                if i < 3 { s[i] = planes[c.first + (y * c.v / vmax) * c.stride + x * c.h / hmax]; }
            }
            // ITU-R BT.601 full range, in 16.16 fixed point.
            let yy = s[0] << 16;
            let cb = s[1] - 128;
            let cr = s[2] - 128;
            out[o] = clamp8((yy + 91881 * cr + 32768) >> 16);
            out[o + 1] = clamp8((yy - 22554 * cb - 46802 * cr + 32768) >> 16);
            out[o + 2] = clamp8((yy + 116130 * cb + 32768) >> 16);
        }
    }
    return width as u32, height as u32, true;
}
