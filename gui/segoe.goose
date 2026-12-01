// The C#'s icon fonts on Windows: Segoe Fluent Icons (Windows 11) or Segoe
// MDL2 Assets (Windows 10), read from the user's own system at start-up,
// since they cannot be shipped. Their codepoints (U+E700..U+F8FF) do not
// meet Lucide's, so both merge into the text font; icons::use_segoe then
// writes each icon as the C# did.
//
// A Segoe glyph fills the em above the baseline. The C# centred an icon's
// line box (TextBlock.icon, 13 px) and the text's on the same middle, so
// before merging, every glyph moves down until its em's middle sits at the
// middle of Inter's line box, as tools/fonts/center_lucide.py moved Lucide.

import std;
import core.platform;
namespace theme;

// The font's bytes, its glyphs moved; empty when there is no Segoe font.
var segoe: u8[>..];
var segoe_tried = false;
// Its em is 13 px (TextBlock.icon's FontSize): Nuklear's height for that.
var segoe_height: f32 = 13.0;

// Inter's vertical metrics in its 2048 units: the middle of its line box
// is (ascent + descent) / 2 above the baseline.
let INTER_ASCENT: i64 = 1984;
let INTER_DESCENT: i64 = -494;
let INTER_UNITS: i64 = 2048;
let ICON_EM_PX: f64 = 13.0;
let TEXT_EM_PX: f64 = 12.0;

// Where the user's Segoe icon font is, Windows 11's first; false elsewhere.
fn segoe_path(out: u8[>..]&) -> bool {
    if !platform::is_windows() { return false; }
    var dir: u8[>..] = [];
    if !env("WINDIR", dir) || dir.len == 0 { dir.append("C:\\Windows"); }
    for i in 2 {
        var path: u8[>..] = [];
        format(path, dir, "\\Fonts\\", if i == 0 { "SegoeIcons.ttf" } else { "segmdl2.ttf" });
        if file_exists(path) {
            out.clear();
            out.append(path);
            return true;
        }
    }
    return false;
}

// Reads the font at `path` into segoe, its glyphs moved to sit as the C#'s.
fn load_segoe(path: const u8[:]) -> bool {
    var file: u8[>..] = [];
    if !read_file(path, file) { return false; }
    let head, head_len = ttf_table(file, "head");
    let hhea, hhea_len = ttf_table(file, "hhea");
    if head < 0 || hhea < 0 || head_len < 54 || hhea_len < 8 { return false; }
    let units = be16(file, head + 18);
    let ascent = be16s(file, hhea + 4);
    let descent = be16s(file, hhea + 6);
    if units <= 0 || ascent <= descent { return false; }
    let text_middle_px = (INTER_ASCENT + INTER_DESCENT) / 2.0 / INTER_UNITS * TEXT_EM_PX;
    // The em's middle above the baseline, less where Inter's middle is, in the font's units.
    let down = ((ascent + descent) / 2.0 - text_middle_px * units / ICON_EM_PX + 0.5) as! i64;
    segoe.clear();
    if !shift_glyphs(file, down, segoe) { segoe.clear(); return false; }
    segoe_height = (ICON_EM_PX * (ascent - descent) / units) as! f32;
    return true;
}

// Once: finds and loads the font; true when there is one.
fn find_segoe() -> bool {
    if !segoe_tried {
        segoe_tried = true;
        var path: u8[>..] = [];
        if segoe_path(path) { load_segoe(path); }
    }
    return segoe.len > 0;
}

// --- moving a TrueType font's glyphs down ---

fn be16(b: const u8[:], at: i64) -> i64 { ((b[at] as i64) << 8) | b[at + 1] }
fn be16s(b: const u8[:], at: i64) -> i64 { let v = be16(b, at); return if v >= 0x8000 { v - 0x10000 } else { v }; }
fn be32(b: const u8[:], at: i64) -> i64 { (be16(b, at) << 16) | be16(b, at + 2) }

fn put16(out: u8[>..]&, v: i64) {
    out.push(((v >> 8) & 0xff) as! u8);
    out.push((v & 0xff) as! u8);
}

fn put32(out: u8[>..]&, v: i64) {
    put16(out, (v >> 16) & 0xffff);
    put16(out, v & 0xffff);
}

fn set32(b: u8[:], at: i64, v: i64) {
    b[at] = ((v >> 24) & 0xff) as! u8;
    b[at + 1] = ((v >> 16) & 0xff) as! u8;
    b[at + 2] = ((v >> 8) & 0xff) as! u8;
    b[at + 3] = (v & 0xff) as! u8;
}

// The table `tag` of a TrueType font: its offset and length, or -1.
fn ttf_table(f: const u8[:], tag: const u8[:]) -> i64, i64 {
    if f.len < 12 { return -1, 0; }
    let n = be16(f, 4);
    for i in n {
        let e = 12 + 16 * i;
        if e + 16 > f.len { break; }
        if f[e..e + 4] == tag {
            let at = be32(f, e + 8);
            let len = be32(f, e + 12);
            if at + len <= f.len { return at, len; }
        }
    }
    return -1, 0;
}

// Point flags of a simple glyph (the TrueType 'glyf' table).
let X_SHORT: u8 = 0x02;
let Y_SHORT: u8 = 0x04;
let REPEAT: u8 = 0x08;
let X_SAME: u8 = 0x10;
let Y_SAME: u8 = 0x20;

// The glyph `g` with its box and every point `down` units lower, appended
// to `out`. Its y coordinates are written again as 16-bit deltas, the flags
// told so; a composite glyph keeps its parts, which move with their glyphs.
fn shift_glyph(g: const u8[:], down: i64, out: u8[>..]&) -> bool {
    if g.len < 10 { return false; }
    let contours = be16s(g, 0);
    put16(out, contours & 0xffff);
    put16(out, be16(g, 2));
    put16(out, (be16s(g, 4) - down) & 0xffff);
    put16(out, be16(g, 6));
    put16(out, (be16s(g, 8) - down) & 0xffff);
    if contours < 0 {
        out.append(g[10..]);
        return true;
    }
    var at = 10 + 2 * contours;
    if at + 2 > g.len { return false; }
    let points = if contours > 0 { be16(g, at - 2) + 1 } else { 0 };
    at += 2 + be16(g, at);
    if at > g.len { return false; }
    out.append(g[10..at]);
    var flags: u8[>..] = [];
    while flags.len < points {
        if at >= g.len { return false; }
        let f = g[at];
        at++;
        out.push(f & (0xff ^ (Y_SHORT | Y_SAME)));
        var count = 1;
        if (f & REPEAT) != 0 {
            if at >= g.len { return false; }
            out.push(g[at]);
            count += g[at];
            at++;
        }
        for k in count { flags.push(f); }
    }
    let x_at = at;
    for i in points {
        let f = flags[i];
        if (f & X_SHORT) != 0 { at += 1; } else if (f & X_SAME) == 0 { at += 2; }
    }
    if at > g.len { return false; }
    out.append(g[x_at..at]);
    var y = 0;
    var written = 0;
    for i in points {
        let f = flags[i];
        if (f & Y_SHORT) != 0 {
            if at >= g.len { return false; }
            let step: i64 = g[at];
            y += if (f & Y_SAME) != 0 { step } else { -step };
            at += 1;
        } else if (f & Y_SAME) == 0 {
            if at + 2 > g.len { return false; }
            y += be16s(g, at);
            at += 2;
        }
        put16(out, (y - down - written) & 0xffff);
        written = y - down;
    }
    return true;
}

// The font `f` with every glyph moved down `down` units (shift_glyph),
// appended to `out`: the same tables, the glyf and loca ones rewritten and
// the loca made long. False when the font is not one it can read.
fn shift_glyphs(f: const u8[:], down: i64, out: u8[>..]&) -> bool {
    let head, head_len = ttf_table(f, "head");
    let loca, loca_len = ttf_table(f, "loca");
    let glyf, glyf_len = ttf_table(f, "glyf");
    let maxp, maxp_len = ttf_table(f, "maxp");
    if head < 0 || loca < 0 || glyf < 0 || maxp < 0 || head_len < 54 || maxp_len < 6 { return false; }
    let long_loca = be16(f, head + 50) != 0;
    let count = be16(f, maxp + 4);
    if loca_len < (count + 1) * (if long_loca { 4 } else { 2 }) { return false; }
    fn offset(i: i64) -> i64 { if long_loca { be32(f, loca + 4 * i) } else { 2 * be16(f, loca + 2 * i) } }
    var glyphs: u8[>..] = [];
    var offsets: u8[>..] = [];
    for i in count {
        put32(offsets, glyphs.len);
        let a = offset(i);
        let b = offset(i + 1);
        if b > a {
            if b > glyf_len { return false; }
            if !shift_glyph(f[glyf + a..glyf + b], down, glyphs) { return false; }
            while glyphs.len % 4 != 0 { glyphs.push(0); }
        }
    }
    put32(offsets, glyphs.len);
    let n = be16(f, 4);
    let start = out.len;
    out.append(f[0..12 + 16 * n]);
    for i in n {
        let e = 12 + 16 * i;
        let tag = f[e..e + 4];
        let at = out.len - start;
        if tag == "glyf" { out.append(glyphs); }
        else if tag == "loca" { out.append(offsets); }
        else { out.append(f[be32(f, e + 8)..be32(f, e + 8) + be32(f, e + 12)]); }
        set32(out[start..], e + 8, at);
        set32(out[start..], e + 12, out.len - start - at);
        while (out.len - start) % 4 != 0 { out.push(0); }
    }
    let new_head, new_head_len = ttf_table(out[start..], "head");
    if new_head < 0 { return false; }
    out[start + new_head + 50] = 0;
    out[start + new_head + 51] = 1;
    return true;
}
