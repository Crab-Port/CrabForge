// Binary glTF (GLB) export, byte for byte what the C# wrote: the JSON is
// System.Text.Json's (keys in insertion order, floats in .NET's shortest
// round-trip text), the game's Z-up turned Y-up, one buffer, PNG textures
// for streamed base colour textures.

import std;
import os;
import vec;
import mat;
import math;
import binary;
import dictionary;
import core.imaging.png;
import core.model.mesh;
namespace model;

// A placed model: `model` is a mesh group, `transform` maps the model into
// the scene (System.Numerics row-vector layout: m[i] is row i, which is
// also the column-major matrix `transform_point` applies).
struct Instance { model: i64, transform: float4x4 }

let NOT_FINITE = ".NET number values such as positive and negative infinity cannot be written as valid JSON. To make it work when using 'JsonSerializer', consider specifying 'JsonNumberHandling.AllowNamedFloatingPointLiterals' (see https://docs.microsoft.com/dotnet/api/system.text.json.serialization.jsonnumberhandling).";

// .NET's float.ToString("R"): shortest round-trip digits, exponent form
// when the decimal point is more than max(digits, 7) places right or
// more than 3 places left.
fn format_net_f32(out: u8[>..]&, v: f32) {
    var text: u8[>..] = [];
    format(text, v);
    var i = 0;
    if text[0] == '-' { out.push('-'); i = 1; }
    var digits: u8[>..] = [];
    var point = -1;
    var exp = 0;
    while i < text.len {
        let c = text[i];
        if c == '.' { point = digits.len; }
        else if c == 'e' { let e, ok = parse_int(text[i + 1..]); exp = e; break; }
        else { digits.push(c); }
        i++;
    }
    var scale = (if point < 0 { digits.len } else { point }) + exp;
    while digits.len > 0 && digits[0] == '0' { remove_at(digits, 0); scale--; }
    while digits.len > 0 && digits[digits.len - 1] == '0' { digits.pop(); }
    if digits.len == 0 { out.push('0'); return; }

    if scale > max(digits.len, 7) || scale < -3 {
        out.push(digits[0]);
        if digits.len > 1 { out.push('.'); out.append(digits[1..]); }
        let e = scale - 1;
        out.append(if e < 0 { "E-" } else { "E+" });
        format_int(out, abs(e), 10, 2, '0');
        return;
    }
    if scale <= 0 {
        out.append("0.");
        for k in -scale { out.push('0'); }
        out.append(digits);
        return;
    }
    for k in scale { out.push(if k < digits.len { digits[k] } else { '0' }); }
    if digits.len > scale { out.push('.'); out.append(digits[scale..]); }
}

// The GLB being assembled: JSON fragments per top-level array, and the buffer.
root struct Glb {
    bin: u8[>..] = [],
    views: u8[>..] = [],
    view_count: i64 = 0,
    accessors: u8[>..] = [],
    accessor_count: i64 = 0,
    meshes: u8[>..] = [],
    mesh_count: i64 = 0,
    images: u8[>..] = [],
    textures: u8[>..] = [],
    materials: u8[>..] = [],
    material_count: i64 = 0,
    finite: bool = true,
}

fn sep(out: u8[>..]&) { if out.len > 0 { out.push(','); } }

fn add_view(g: Glb&, data: const u8[:], target: i64) -> i64 {
    while g.bin.len % 4 != 0 { g.bin.push(0); }
    sep(g.views);
    format(g.views, "{\"buffer\":0,\"byteOffset\":", g.bin.len, ",\"byteLength\":", data.len);
    if target > 0 { format(g.views, ",\"target\":", target); }
    g.views.push('}');
    g.bin.append(data);
    g.view_count++;
    return g.view_count - 1;
}

fn add_accessor(g: Glb&, view: i64, component: i64, count: i64, kind: const u8[:]) -> i64 {
    sep(g.accessors);
    format(g.accessors, "{\"bufferView\":", view, ",\"componentType\":", component, ",\"count\":", count, ",\"type\":\"", kind, "\"");
    g.accessor_count++;
    return g.accessor_count - 1;
}

fn add_floats(out: u8[>..]&, g: Glb&, vs: const f32[:]) {
    out.push('[');
    for v, i in vs {
        if i > 0 { out.push(','); }
        if !is_finite(v) { g.finite = false; }
        format_net_f32(out, v);
    }
    out.push(']');
}

// MathF.Min / MathF.Max: NaN wins, and -0 is below +0.
fn fmin(a: f32, b: f32) -> f32 {
    if is_nan(a) || is_nan(b) { return NAN; }
    if a != b { return if a < b { a } else { b }; }
    return if copysign(1.0 as f32, a) < 0.0 { a } else { b };
}
fn fmax(a: f32, b: f32) -> f32 {
    if is_nan(a) || is_nan(b) { return NAN; }
    if a != b { return if a > b { a } else { b }; }
    return if copysign(1.0 as f32, a) < 0.0 { b } else { a };
}

// One primitive's JSON appended to `prims`.
fn add_primitive(g: Glb&, s: const MeshSet&, m: const Mesh&, material_of: dictionary<u64, i64>&, prims: u8[>..]&) {
    let n = m.vertex_count;
    var data: u8[>..] = [];
    var lo: f32[3] = [3.4028235e38, 3.4028235e38, 3.4028235e38];
    var hi: f32[3] = [-3.4028235e38, -3.4028235e38, -3.4028235e38];
    for p in positions_of(s, m) {
        let q: f32[3] = [p.x, p.z, -p.y];
        for k in 3 {
            binary::write_f32le(data, q[k]);
            lo[k] = fmin(lo[k], q[k]);
            hi[k] = fmax(hi[k], q[k]);
        }
    }
    let pos = add_accessor(g, add_view(g, data, 34962), 5126, n, "VEC3");
    g.accessors.append(",\"min\":");
    add_floats(g.accessors, g, lo);
    g.accessors.append(",\"max\":");
    add_floats(g.accessors, g, hi);
    g.accessors.push('}');
    sep(prims);
    format(prims, "{\"attributes\":{\"POSITION\":", pos);

    if m.has_normals {
        data.clear();
        for v in normals_of(s, m) { binary::write_f32le(data, v.x); binary::write_f32le(data, v.z); binary::write_f32le(data, -v.y); }
        let acc = add_accessor(g, add_view(g, data, 34962), 5126, n, "VEC3");
        g.accessors.push('}');
        format(prims, ",\"NORMAL\":", acc);
    }

    let has_uv = m.uv_first.len > 0;
    if has_uv {
        data.clear();
        for v in uv_of(s, m, 0) { binary::write_f32le(data, v.x); binary::write_f32le(data, v.y); }
        let acc = add_accessor(g, add_view(g, data, 34962), 5126, n, "VEC2");
        g.accessors.push('}');
        format(prims, ",\"TEXCOORD_0\":", acc);
    }

    data.clear();
    for i in indices_of(s, m) { binary::write_u32le(data, i); }
    let ind = add_accessor(g, add_view(g, data, 34963), 5125, m.index_count, "SCALAR");
    g.accessors.push('}');
    format(prims, "},\"indices\":", ind, ",\"mode\":4");

    if m.texture >= 0 && m.has_texture_hash && has_uv {
        var index = -1;
        let known = material_of.get(m.texture_hash);
        if known {
            index = known;
        } else {
            let t = s.textures[m.texture];
            data.clear();
            imaging::png_write_to(data, rgba_of(s, t), t.width, t.height);
            let image = add_view(g, data, 0);
            sep(g.images);
            format(g.images, "{\"bufferView\":", image, ",\"mimeType\":\"image/png\"}");
            sep(g.textures);
            format(g.textures, "{\"source\":", g.material_count, ",\"sampler\":0}");
            sep(g.materials);
            g.materials.append("{\"name\":\"");
            format_uint(g.materials, m.texture_hash, 16, 16, '0');
            format(g.materials, "\",\"doubleSided\":true,\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":", g.material_count,
                   "},\"metallicFactor\":0,\"roughnessFactor\":1}");
            if m.texture_cutout { g.materials.append(",\"alphaMode\":\"MASK\",\"alphaCutoff\":0.5"); }
            g.materials.push('}');
            index = g.material_count;
            g.material_count++;
            material_of.insert(m.texture_hash, index);
        }
        format(prims, ",\"material\":", index);
    }
    prims.push('}');
}

fn is_identity(m: float4x4) -> bool {
    for i in 4 {
        let c = m[i];
        let want: f32[4] = [if i == 0 { 1.0 } else { 0.0 }, if i == 1 { 1.0 } else { 0.0 }, if i == 2 { 1.0 } else { 0.0 }, if i == 3 { 1.0 } else { 0.0 }];
        if c.x != want[0] || c.y != want[1] || c.z != want[2] || c.w != want[3] { return false; }
    }
    return true;
}

fn at(m: float4x4, row: i64, col: i64) -> f32 { let r = m[row]; match col { 0 => r.x, 1 => r.y, 2 => r.z, _ => r.w } }

// System.Numerics a * b (rows of a against columns of b, left to right).
fn mul_rows(a: float4x4, b: float4x4) -> float4x4 {
    var o: f32[16] = [0.0; 16];
    for i in 4 { for j in 4 {
        o[4 * i + j] = at(a, i, 0) * at(b, 0, j) + at(a, i, 1) * at(b, 1, j) + at(a, i, 2) * at(b, 2, j) + at(a, i, 3) * at(b, 3, j);
    } }
    return [float4 { o[0], o[1], o[2], o[3] }, float4 { o[4], o[5], o[6], o[7] },
            float4 { o[8], o[9], o[10], o[11] }, float4 { o[12], o[13], o[14], o[15] }];
}

let TO_Y_UP: float4x4 = [float4 { 1.0, 0.0, 0.0, 0.0 }, float4 { 0.0, 0.0, -1.0, 0.0 }, float4 { 0.0, 1.0, 0.0, 0.0 }, float4 { 0.0, 0.0, 0.0, 1.0 }];
let FROM_Y_UP: float4x4 = [float4 { 1.0, 0.0, 0.0, 0.0 }, float4 { 0.0, 0.0, 1.0, 0.0 }, float4 { 0.0, -1.0, 0.0, 0.0 }, float4 { 0.0, 0.0, 0.0, 1.0 }];

// The GLB file's bytes. `one_model` puts every mesh in model 0 (C#
// WriteGlb); otherwise a mesh's group is its model (C# WriteScene).
// Returns an error message, empty on success.
fn glb_bytes(s: const MeshSet&, instances: const Instance[:], one_model: bool, out: u8[>..]&) -> u8[>..] {
    var g = Glb { .. };
    var model_count = 1;
    if !one_model { for m in s.meshes { model_count = max(model_count, m.group + 1); } }
    var mesh_of_model: i64[>..] = [];
    mesh_of_model.resize(model_count, -1);
    var material_of = dictionary<u64, i64> {};
    var prims: u8[>..] = [];
    for mi in model_count {
        prims.clear();
        for &m in s.meshes {
            if !one_model && m.group != mi { continue; }
            if m.vertex_count == 0 || m.index_count == 0 { continue; }
            add_primitive(g, s, m, material_of, prims);
        }
        if prims.len == 0 { continue; }
        mesh_of_model[mi] = g.mesh_count;
        sep(g.meshes);
        format(g.meshes, "{\"primitives\":[", prims, "]}");
        g.mesh_count++;
    }

    var nodes: u8[>..] = [];
    var node_count = 0;
    for inst in instances {
        if inst.model < 0 || inst.model >= model_count || mesh_of_model[inst.model] < 0 { continue; }
        sep(nodes);
        format(nodes, "{\"mesh\":", mesh_of_model[inst.model]);
        if !is_identity(inst.transform) {
            let m = mul_rows(mul_rows(FROM_Y_UP, inst.transform), TO_Y_UP);
            var flat: f32[16] = [0.0; 16];
            for i in 4 { for j in 4 { flat[4 * i + j] = at(m, i, j); } }
            nodes.append(",\"matrix\":");
            add_floats(nodes, g, flat);
        }
        nodes.push('}');
        node_count++;
    }

    if node_count == 0 || g.mesh_count == 0 { return str("Nothing to export: no mesh has geometry."); }
    if g.bin.len > 2147483647 { return str("Scene is larger than the 2 GB glTF binary limit; export a smaller area."); }
    if !g.finite { return str(NOT_FINITE); }

    var json: u8[>..] = [];
    json.append("{\"asset\":{\"version\":\"2.0\",\"generator\":\"RageForge\"},\"scene\":0,\"scenes\":[{\"nodes\":[");
    for i in node_count { if i > 0 { json.push(','); } format(json, i); }
    format(json, "]}],\"nodes\":[", nodes, "],\"meshes\":[", g.meshes, "],\"accessors\":[", g.accessors,
           "],\"bufferViews\":[", g.views, "],\"buffers\":[{\"byteLength\":", g.bin.len, "}]");
    if g.material_count > 0 {
        format(json, ",\"images\":[", g.images, "],\"textures\":[", g.textures, "],\"materials\":[", g.materials,
               "],\"samplers\":[{\"wrapS\":10497,\"wrapT\":10497}]");
    }
    json.push('}');

    let json_pad = (4 - json.len % 4) % 4;
    let bin_pad = (4 - g.bin.len % 4) % 4;
    binary::write_u32le(out, 0x46546c67);
    binary::write_u32le(out, 2);
    binary::write_u32le(out, (12 + 8 + json.len + json_pad + 8 + g.bin.len + bin_pad) as u32);
    binary::write_u32le(out, (json.len + json_pad) as u32);
    binary::write_u32le(out, 0x4e4f534a);
    out.append(json);
    push_n(out, ' ' as u8, json_pad);
    binary::write_u32le(out, (g.bin.len + bin_pad) as u32);
    binary::write_u32le(out, 0x004e4942);
    out.append(g.bin);
    push_n(out, 0 as u8, bin_pad);
    return [];
}

fn write_glb_file(s: const MeshSet&, instances: const Instance[:], one_model: bool, path: const u8[:]) -> u8[>..] {
    var file: u8[>..] = [];
    let err = glb_bytes(s, instances, one_model, file);
    if err.len > 0 { return err; }
    if !write_file(path, file) { return str("Could not write '", path, "'."); }
    return [];
}

// C# GltfExport.WriteGlb: every mesh of the set as one model at the origin.
fn write_glb(s: const MeshSet&, path: const u8[:]) -> u8[>..] {
    let one: Instance[1] = [Instance { model: 0, transform: float4x4_identity }];
    return write_glb_file(s, one, true, path);
}

// C# GltfExport.WriteScene: mesh groups are models, placed by `instances`.
fn write_scene(s: const MeshSet&, instances: const Instance[:], path: const u8[:]) -> u8[>..] {
    return write_glb_file(s, instances, false, path);
}
