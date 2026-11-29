// Tint palettes: one-texel-high textures whose rows hold alternative colour
// sets; a mesh's vertex colour blue channel indexes a row. Palette texture
// widths are a power of two plus a few extra texels, and the extra count
// says how long a row is.

import std;
import dictionary;
import core.bytes;
import core.carve.resource;
import core.model.mesh;
namespace model;

let TINT_PARAM: u32 = 0x2c8d7182;

fn tint_palette_of_width(width: i64) -> TintPalette {
    if width <= 0 { return TintPalette { width: 0, row_length: 1, rows: 1, first: 0 }; }
    let whole = 1 << (63 - clz(width as u64));
    let extra = width - whole;
    let row_length = clamp(256 >> min(extra, 8), 1, whole);
    return TintPalette { width: width, row_length: row_length, rows: max(1, whole / row_length), first: 0 };
}

// A standalone palette over `rgba` (pass the same bytes to colour).
fn tint_palette_from_rgba(rgba: const u8[:]) -> TintPalette { tint_palette_of_width(rgba.len / 4) }

// Row `row`, entry `index`, as 0xAABBGGRR with alpha forced opaque. `rgba`
// is this palette's texels.
fn colour(p: TintPalette, rgba: const u8[:], row: i64, index: i64) -> u32 {
    var entry = clamp(row, 0, p.rows - 1) * p.row_length + index;
    if entry < 0 || entry >= p.width { entry = clamp(index, 0, p.width - 1); }
    return bytes::u32le(rgba, entry * 4) | 0xff000000;
}

fn palette_rgba_of(s: const MeshSet&, p: TintPalette) -> const u8[:] { s.palette_rgba[p.first..p.first + 4 * p.width] }

fn tint_rows(s: const MeshSet&, m: const Mesh&) -> i64 { if m.tint >= 0 { s.palettes[m.tint].rows } else { 0 } }

// C# TintColour: the tint a vertex takes in palette row `row`.
fn tint_colour(s: const MeshSet&, m: const Mesh&, row: i64, vertex: i64) -> u32, bool {
    if m.tint < 0 || m.color_first < 0 || vertex < 0 || vertex >= m.vertex_count { return 0, false; }
    let p = s.palettes[m.tint];
    return colour(p, palette_rgba_of(s, p), row, colors_of(s, m)[4 * vertex + 2]), true;
}

// C# KeepVertexTint: each vertex's tint in `row`, 4 bytes per vertex.
fn vertex_tint(s: const MeshSet&, m: const Mesh&, row: i64, out: u8[>..]&) -> bool {
    if m.tint < 0 || m.color_first < 0 { return false; }
    for i in m.vertex_count {
        let c, ok = tint_colour(s, m, row, i);
        for k in 4 { out.push(((c >> (8 * k)) & 0xff) as! u8); }
    }
    return true;
}

// Where a palette's texels sit in the graphics page.
struct PaletteRef { gfx: i64, width: i64 }

// Every tint palette texture in the resource, by its streaming key; the
// first one found for a key wins.
fn scan_tint_palettes(r: carve::Res, found: dictionary<u64, PaletteRef>&) {
    var tp = 0;
    while tp + 0x48 <= r.sys.len {
        defer tp += 8;
        if r.u16at(tp + 0x3a) != 1 { continue; }
        let width = r.u16at(tp + 0x38) as i64;
        let fmt = r.sys[tp + 0x3f];
        if width == 0 || width > 4096 || (fmt != 28 && fmt != 29) { continue; }
        let gfx = r.gfx_off(r.u64at(tp + 0x18));
        if gfx < 0 || gfx + width * 4 > r.gfx.len { continue; }
        let reference = r.sys_off(r.u64at(tp + 0x30));
        if reference < 0 || reference + 0x10 > r.sys.len { continue; }
        let key = r.u64at(reference + 8);
        if key == 0 || found.contains(key) { continue; }
        found.insert(key, PaletteRef { gfx: gfx, width: width });
    }
}

// Copies a palette into the set; returns its index.
fn add_palette(s: MeshSet&, r: carve::Res, at: PaletteRef) -> i64 {
    var p = tint_palette_of_width(at.width);
    p.first = s.palette_rgba.len;
    s.palette_rgba.append(r.gfx[at.gfx..at.gfx + 4 * at.width]);
    s.palettes.push(p);
    return s.palettes.len - 1;
}
