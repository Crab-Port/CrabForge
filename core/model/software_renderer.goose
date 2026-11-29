// A small z-buffered rasterizer for thumbnails: orthographic, the model
// fitted to the frame, flat shading from one light, the base colour
// texture point-sampled where there is one.

import std;
import vec;
import math;
import core.model.mesh;
namespace model;

let BG_R: u8 = 30;
let BG_G: u8 = 30;
let BG_B: u8 = 34;

// (int)x as x64 .NET does it: NaN and out-of-range give int.MinValue.
fn to_int(x: f32) -> i64 {
    if !(x >= -2147483648.0 && x < 2147483648.0) { return -2147483648; }
    return x as! i64;
}

fn norm(a: float3) -> float3 {
    let l = sqrt(a.x * a.x + a.y * a.y + a.z * a.z);
    return if l < 1e-9 { float3 { 0.0, 0.0, 1.0 } } else { float3 { a.x / l, a.y / l, a.z / l } };
}

struct Raster { rgba: u8[:], depth: f32[:], w: i64, h: i64 }

fn fill(r: Raster, a: float3, b: float3, c: float3, shade: f32,
        px: const u8[:], tw: i64, th: i64, cutout: bool, ua: float2, ub: float2, uc: float2) {
    let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    if abs(area) < 1e-6 { return; }
    let inv = 1.0 / area;

    let min_x = max(0, to_int(floor(min(a.x, min(b.x, c.x)))));
    let max_x = min(r.w - 1, to_int(ceil(max(a.x, max(b.x, c.x)))));
    let min_y = max(0, to_int(floor(min(a.y, min(b.y, c.y)))));
    let max_y = min(r.h - 1, to_int(ceil(max(a.y, max(b.y, c.y)))));

    let fr = (150.0 * shade) as! u8;
    let fg = (160.0 * shade) as! u8;
    let fb = (175.0 * shade) as! u8;

    for y in min_y..max_y + 1 {
        let py: f32 = y + 0.5;
        for x in min_x..max_x + 1 {
            let fx: f32 = x + 0.5;
            let wa = ((b.x - fx) * (c.y - py) - (b.y - py) * (c.x - fx)) * inv;
            let wb = ((c.x - fx) * (a.y - py) - (c.y - py) * (a.x - fx)) * inv;
            let wc = 1.0 - wa - wb;
            if wa < 0.0 || wb < 0.0 || wc < 0.0 { continue; }
            let z = wa * a.z + wb * b.z + wc * c.z;
            let di = y * r.w + x;
            if z >= r.depth[di] { continue; }
            let o = di * 4;

            if tw == 0 {
                r.depth[di] = z;
                r.rgba[o] = fr; r.rgba[o + 1] = fg; r.rgba[o + 2] = fb;
                continue;
            }

            let u = wa * ua.x + wb * ub.x + wc * uc.x;
            let v = wa * ua.y + wb * ub.y + wc * uc.y;
            let tx = clamp(to_int((u - floor(u)) * tw), 0, tw - 1);
            let ty = clamp(to_int((v - floor(v)) * th), 0, th - 1);
            let si = (ty * tw + tx) * 4;
            if si + 4 > px.len { continue; }
            if cutout && px[si + 3] < 128 { continue; }
            r.depth[di] = z;
            for k in 3 { r.rgba[o + k] = min(255.0, px[si + k] * shade) as! u8; }
        }
    }
}

// C# SoftwareRenderer.Render: every mesh of the set into a width x height
// RGBA8 image in `out` (cleared first).
fn render(s: const MeshSet&, width: i64, height: i64, yaw: f32, pitch: f32, out: u8[>..]&, zoom: f32 = 1.0) {
    let pixels = width * height;
    out.clear();
    for i in pixels { out.append([BG_R, BG_G, BG_B, 255]); }
    var depth: f32[>..] = [];
    depth.resize(pixels, 3.4028235e38);

    let cy = cos(yaw); let sy = sin(yaw);
    let cx = cos(pitch); let sx = sin(pitch);
    var viewed: float3[>..] = [];
    viewed.resize(s.positions.len, float3_0);
    var min_x: f32 = 3.4028235e38; var max_x: f32 = -3.4028235e38;
    var min_y: f32 = 3.4028235e38; var max_y: f32 = -3.4028235e38;
    for &m in s.meshes {
        for p, i in positions_of(s, m) {
            var x = p.x; var y = p.z; var z = -p.y;
            let x2 = x * cy + z * sy; z = -x * sy + z * cy; x = x2;
            let y2 = y * cx + z * sx; z = -y * sx + z * cx; y = y2;
            viewed[m.first_vertex + i] = float3 { x, y, z };
            if x < min_x { min_x = x; }
            if x > max_x { max_x = x; }
            if y < min_y { min_y = y; }
            if y > max_y { max_y = y; }
        }
    }
    if min_x > max_x { return; }

    let margin = 30;
    let scale = zoom * min((width - 2 * margin) / (max_x - min_x + 1e-6), (height - 2 * margin) / (max_y - min_y + 1e-6));
    let ox = (width - (max_x - min_x) * scale) / 2.0 - min_x * scale;
    let oy = (height - (max_y - min_y) * scale) / 2.0 - min_y * scale;
    let light = norm(float3 { 0.4, 0.7, 0.6 });
    let r = Raster { rgba: out, depth: depth, w: width, h: height };

    for &m in s.meshes {
        let pv = viewed[m.first_vertex..m.first_vertex + m.vertex_count];
        let n = pv.len;
        let textured = m.texture >= 0 && m.uv_first.len > 0;
        let tex = if textured { s.textures[m.texture] } else { default<Texture>() };
        let px = if textured { rgba_of(s, tex) } else { s.pixels[0..0] };
        let uv = if m.uv_first.len > 0 { uv_of(s, m, 0) } else { s.uvs[0..0] };
        let idx = indices_of(s, m);
        var t = 0;
        while t + 2 < idx.len {
            let i0 = idx[t] as i64; let i1 = idx[t + 1] as i64; let i2 = idx[t + 2] as i64;
            t += 3;
            if i0 >= n || i1 >= n || i2 >= n { continue; }
            let a = pv[i0]; let b = pv[i1]; let c = pv[i2];
            let f = norm(cross(b - a, c - a));
            let sh = max(0.25, abs(f.x * light.x + f.y * light.y + f.z * light.z) * 0.8 + 0.25);
            let sa = float3 { a.x * scale + ox, height - (a.y * scale + oy), a.z };
            let sb = float3 { b.x * scale + ox, height - (b.y * scale + oy), b.z };
            let sc = float3 { c.x * scale + ox, height - (c.y * scale + oy), c.z };
            if textured {
                fill(r, sa, sb, sc, sh, px, tex.width, tex.height, m.texture_cutout, uv[i0], uv[i1], uv[i2]);
            } else {
                fill(r, sa, sb, sc, sh, px, 0, 0, false, float2_0, float2_0, float2_0);
            }
        }
    }
}
