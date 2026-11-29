// Vertex blobs in the graphics page and the buffer structs that point at
// them. A vertex blob starts with a table of stream sections (slot, offset,
// format) and either quantized positions (base + step per axis) or plain
// floats.

import std;
import vec;
import core.bytes;
import core.carve.resource;
namespace model;

struct Section { slot: u32, offset: u32, format: u32 }

struct MeshBlobHeader {
    sections: Section[..23],
    position_base: float3,
    position_step: float3,
    vertex_count: u32,          // 0 when no section bounds the positions
    float_positions: bool,
}

struct GfxBuffer {
    struct_off: i64,
    gfx_off: i64,
    bytes: u64,
    kind_hint: u16,
    has_blob: bool,
    blob: MeshBlobHeader,
}

fn f3at(b: const u8[:], o: i64) -> float3 {
    float3 { bytes::f32le(b, o), bytes::f32le(b, o + 4), bytes::f32le(b, o + 8) }
}

fn parse_mesh_blob(b: const u8[:]) -> MeshBlobHeader, bool {
    var h = default<MeshBlobHeader>();
    if b.len < 0x80 { return h, false; }
    let magic = bytes::u32le(b, 0);
    let float_positions = magic == 0x3063;
    if magic != 0x4042 && !float_positions { return h, false; }

    let p0: u32 = if float_positions { 0x60 } else { 0x80 };
    let stride: u32 = if float_positions { 12 } else { 8 };
    for slot: u32 in 0..23 {
        let v = bytes::u32le(b, slot as i64 * 4);
        if v != 0 && slot * 4 < 0x5c {
            h.sections.push(Section { slot: slot, offset: (v >> 8) * 2, format: v & 0xff });
        }
    }

    var best: u32 = 0xffffffff;
    for s in h.sections {
        if s.offset > p0 && s.offset <= b.len && s.offset < best { best = s.offset; }
    }
    if best != 0xffffffff { h.vertex_count = (best - p0) / stride; }
    if !float_positions {
        h.position_base = f3at(b, 0x60);
        h.position_step = f3at(b, 0x70);
    }
    h.float_positions = float_positions;
    return h, true;
}

// Every vertex/index buffer struct in the system page, in page order.
fn find_buffers(r: carve::Res, out: GfxBuffer[>..]&) {
    var p = 0;
    while p + 0x20 <= r.sys.len {
        let ptr = r.u64at(p + 0x18);
        let k = r.u16at(p + 0x0e);
        if ptr >> 28 == 6 && r.u16at(p + 0x0c) == 4 && (k == 8 || k == 9) {
            let gfx_off = r.gfx_off(ptr);
            if gfx_off >= 0 {
                let size = (r.u32at(p + 8) as u64) * 4;
                let end = min(gfx_off as u64 + size, r.gfx.len as u64) as i64;
                let blob, ok = parse_mesh_blob(r.gfx[gfx_off..end]);
                out.push(GfxBuffer { struct_off: p, gfx_off: gfx_off, bytes: size, kind_hint: k, has_blob: ok, blob: blob });
                p += 0x20;
                continue;
            }
        }
        p += 8;
    }
}

// The bytes a buffer covers, cut to the graphics page.
fn buffer_span(gfx: const u8[:], buf: GfxBuffer) -> const u8[:] {
    let start = buf.gfx_off;
    if start < 0 || start > gfx.len { return gfx[0..0]; }
    let n = min(buf.bytes, (gfx.len - start) as u64) as i64;
    return gfx[start..start + n];
}
