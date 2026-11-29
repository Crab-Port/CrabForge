// What the viewport draws, in the form the GPU takes it, built off the main
// thread: vertices of the C# SceneBatcher.Stride layout (36 bytes), u32
// indices per part, textures as RGBA8 with their pixels, and instance
// groups. A MeshMsg is the flat copy a worker sends through the queue;
// render::poll uploads it into the view it names.

import std;
import vec;
import mat;
import math;
import dictionary;
import binary;
import core.model.mesh;
import core.model.mesh_normals;
import core.model.tint_palette;
import core.world.scene;
import core.world.scene_batcher;
namespace render;

// A vertex is STRIDE 32-bit words, as the scene batcher bakes them: pos
// xyz, normal (snorm bytes, alpha * 127 / 255 in the top byte), uv,
// terrain layer uv, tint (rgba bytes). Floats are kept as their bits.
let STRIDE = 9;

// RGBA8 pixels in MeshMsg.pixels[first..first + 4 * width * height]. A key
// of 0 is a texture of its own; others are shared between chunks by key
// and width.
struct TexRef { key: u64, width: u32, height: u32, first: i64, bytes: i64 }

// One GPU mesh: a C# SceneBatch, or one mesh of an instanced model. Its
// vertices are vertices[first_vertex * STRIDE..], its indices relative to
// first_vertex. Texture fields index textures, -1
// for none. center is in game space (z up); an infinite radius is never
// culled.
struct Part {
    first_vertex: i64 = 0,
    vertex_count: i64 = 0,
    first_index: i64 = 0,
    index_count: i64 = 0,
    texture: i32 = -1,
    normal: i32 = -1,
    mask: i32 = -1,
    layers: i32[4] = [-1, -1, -1, -1],
    layer_count: i32 = 0,
    cutout: bool = false,
    blend: bool = false,
    small: bool = false,
    instanced: bool = false,        // drawn only through the groups naming it
    center: float3 = float3 { 0.0, 0.0, 0.0 },
    radius: f32 = 0.0,
    triangles: i64 = 0,
}

// Instances of the parts first_part..first_part + part_count, each placed by
// one of transforms[first_transform..][..count] (column-major, game space).
struct Group {
    first_part: i64,
    part_count: i64,
    first_transform: i64,
    count: i64,
    center: float3,
    radius: f32,
    small: bool,
}

root struct MeshData {
    parts: Part[>..] = [],
    groups: Group[>..] = [],
    transforms: float4x4[>..] = [],
    vertices: u32[>..] = [],
    indices: u32[>..] = [],
    textures: TexRef[>..] = [],
    pixels: u8[>..] = [],
}

// Replaces everything the view shows, and fits the camera to it.
let SINGLE_KEY: i64 = -1;

struct MeshMsg {
    view: i64,
    key: i64,               // SINGLE_KEY, or a chunk of a streamed scene
    level: i64,             // LOD level 0..4: finer levels draw first
    generation: i64,        // older than the view's are dropped
    scene: bool,            // a SINGLE_KEY scene: the camera fits it as a scene, not a model
    lo: float3,             // the bounds of every vertex, game space
    hi: float3,
    parts: Part[],
    groups: Group[],
    transforms: float4x4[],
    vertices: u32[],
    indices: u32[],
    textures: TexRef[],
    pixels: u8[],
}

// A streamed texture at another size, for the texture keyed key and width
// (TexKey); ok is false when the catalog has no copy.
struct TexMsg { key: u64, width: u32, size: u32, w: u32, h: u32, ok: bool, rgba: u8[] }

fn snorm(v: f32) -> u32 { ((clamp(round(v * 127.0), -127.0, 127.0) as i64) & 0xff) as! u32 }

fn pack_normal(n: float3, alpha: u8) -> u32 { snorm(n.x) | snorm(n.y) << 8 | snorm(n.z) << 16 | (alpha as u32 * 127 / 255) << 24 }

let WHITE: u32 = 0xffffffff;

fn put_vertex(out: u32[>..]&, p: float3, normal: u32, uv: float2, uv1: float2, tint: u32) {
    out.append([binary::bits_of_f32(p.x), binary::bits_of_f32(p.y), binary::bits_of_f32(p.z), normal,
                binary::bits_of_f32(uv.x), binary::bits_of_f32(uv.y), binary::bits_of_f32(uv1.x),
                binary::bits_of_f32(uv1.y), tint]);
}

fn bounds_of(d: const MeshData&) -> float3, float3 {
    var lo = float3 { INF, INF, INF };
    var hi = float3 { -INF, -INF, -INF };
    var i = 0;
    while i + 2 < d.vertices.len {
        let p = float3 { binary::f32_of_bits(d.vertices[i]), binary::f32_of_bits(d.vertices[i + 1]),
                         binary::f32_of_bits(d.vertices[i + 2]) };
        i += STRIDE;
        if !is_finite(p.x) || !is_finite(p.y) || !is_finite(p.z) { continue; }
        lo = float3 { min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z) };
        hi = float3 { max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z) };
    }
    return lo, hi;
}

fn message(d: const MeshData&, view: i64, key: i64, level: i64 = 0, generation: i64 = 0, scene: bool = false) -> MeshMsg {
    let lo, hi = bounds_of(d);
    return MeshMsg {
        view: view, key: key, level: level, generation: generation, scene: scene, lo: lo, hi: hi,
        parts: copy(d.parts), groups: copy(d.groups), transforms: copy(d.transforms),
        vertices: copy(d.vertices), indices: copy(d.indices), textures: copy(d.textures),
        pixels: copy(d.pixels),
    };
}

// The texture `t` of `s` in d, added once per set texture.
fn add_texture(d: MeshData&, s: const model::MeshSet&, seen: dictionary<i64, i32>&, t: i64) -> i32 {
    if t < 0 || t >= s.textures.len { return -1; }
    let have = seen.get(t);
    if have { return have; }
    let tex = s.textures[t];
    let rgba = model::rgba_of(s, tex);
    guard rgba.len == 4 * (tex.width as i64) * tex.height && rgba.len > 0 else { return -1; }
    let i = d.textures.len as i32;
    d.textures.push(TexRef { key: tex.key, width: tex.width, height: tex.height, first: d.pixels.len, bytes: rgba.len });
    d.pixels.append(rgba);
    seen.insert(t, i);
    return i;
}

// C# ModelViewport.UploadMeshes: one part per mesh, in the mesh's own space,
// with vertex alpha, the first tint row and the terrain layers.
fn add_mesh_set(d: MeshData&, s: const model::MeshSet&) {
    var seen = dictionary<i64, i32> {};
    var normals: float3[>..] = [];
    var alpha: u8[>..] = [];
    var tints: u8[>..] = [];
    for m in s.meshes {
        let vc = m.vertex_count;
        if vc == 0 || m.index_count < 3 { continue; }
        let has_uv = m.uv_first.len > 0;
        let terrain = has_uv && m.has_terrain && m.terrain_uv >= 0 && m.terrain_uv < m.uv_first.len;
        if m.pass == model::MaterialPass.Decal && m.texture < 0 && !terrain { continue; }
        normals.clear();
        alpha.clear();
        tints.clear();
        model::mesh_normals(s, m, normals);
        let has_alpha = model::vertex_alpha(s, m, alpha) && alpha.len == vc;
        let has_tint = model::vertex_tint(s, m, 0, tints) && tints.len == 4 * vc;
        let pos = model::positions_of(s, m);
        let first = d.vertices.len / STRIDE;
        let uv = if has_uv { model::uv_of(s, m, 0) } else { s.uvs[0..0] };
        let uv1 = if terrain { model::uv_of(s, m, m.terrain_uv) } else { s.uvs[0..0] };
        for i in vc {
            let r: u32 = if has_tint { tints[4 * i] } else { 0 };
            let tint = if has_tint { r | (tints[4 * i + 1] as u32) << 8 | (tints[4 * i + 2] as u32) << 16 | (tints[4 * i + 3] as u32) << 24 } else { WHITE };
            put_vertex(d.vertices, pos[i], pack_normal(normals[i], if has_alpha { alpha[i] } else { 255 }),
                       if has_uv { uv[i] } else { float2_0 }, if terrain { uv1[i] } else { float2_0 }, tint);
        }
        var p = Part { first_vertex: first, vertex_count: vc, first_index: d.indices.len,
                       cutout: m.texture_cutout, center: float3_0, radius: INF };
        for ix in model::indices_of(s, m) { if ix < vc as u32 { d.indices.push(ix); } }
        p.index_count = d.indices.len - p.first_index;
        p.index_count -= p.index_count % 3;
        d.indices.resize(p.first_index + p.index_count);
        p.triangles = p.index_count / 3;
        if has_uv && !terrain { p.texture = add_texture(d, s, seen, m.texture); }
        if has_uv { p.normal = add_texture(d, s, seen, m.normal_map); }
        p.blend = p.texture >= 0 && !m.texture_cutout && model::is_translucent(m);
        if terrain {
            p.mask = add_texture(d, s, seen, m.terrain_mask);
            if p.mask >= 0 {
                for t in m.terrain_layers {
                    let li = add_texture(d, s, seen, t);
                    if li >= 0 && p.layer_count < 4 { p.layers[p.layer_count] = li; p.layer_count += 1; }
                }
            }
        }
        if p.index_count > 0 { d.parts.push(p); }
    }
}

// A single model, as the viewer shows it.
fn mesh_set_message(s: const model::MeshSet&, view: i64) -> MeshMsg {
    var d = MeshData {};
    add_mesh_set(d, s);
    return message(d, view, SINGLE_KEY);
}

// Texture `t` of the scene's own copies in d, added once.
fn add_scene_texture(d: MeshData&, sc: world::Scene&, seen: dictionary<i64, i32>&, t: i64) -> i32 {
    if t < 0 || t >= sc.textures.len { return -1; }
    let have = seen.get(t);
    if have { return have; }
    let tex = sc.textures[t];
    let rgba = world::texture_rgba(sc, tex);
    guard rgba.len == 4 * (tex.width as i64) * tex.height && rgba.len > 0 else { return -1; }
    let i = d.textures.len as i32;
    d.textures.push(TexRef { key: tex.key, width: tex.width, height: tex.height, first: d.pixels.len, bytes: rgba.len });
    d.pixels.append(rgba);
    seen.insert(t, i);
    return i;
}

fn add_batch(d: MeshData&, sc: world::Scene&, seen: dictionary<i64, i32>&,
             b: world::SceneBatch, instanced: bool) {
    if b.index_count < 3 || b.vertex_count <= 0 { return; }
    var p = Part { first_vertex: d.vertices.len / STRIDE, vertex_count: b.vertex_count, first_index: d.indices.len,
                   index_count: b.index_count, cutout: b.cutout, blend: b.blend, small: b.small,
                   instanced: instanced, center: b.center, radius: b.radius, triangles: b.triangles };
    d.vertices.append(world::batch_vertices(sc, b));
    d.indices.append(world::batch_indices(sc, b));
    p.texture = add_scene_texture(d, sc, seen, b.texture);
    p.normal = add_scene_texture(d, sc, seen, b.normal);
    if b.layers.len > 0 {
        p.mask = add_scene_texture(d, sc, seen, b.mask);
        if p.mask >= 0 {
            for t in b.layers {
                let li = add_scene_texture(d, sc, seen, t);
                if li >= 0 && p.layer_count < 4 { p.layers[p.layer_count] = li; p.layer_count += 1; }
            }
        }
    }
    d.parts.push(p);
}

// A built scene, as ModelViewport.UploadScene took it: the cell batches,
// then each instance group with its variant's merged batches, which groups
// of the same model and tint share.
fn add_scene(d: MeshData&, sc: world::Scene&) {
    var seen = dictionary<i64, i32> {};
    for b in sc.batches { add_batch(d, sc, seen, b, false); }
    var variant = dictionary<i64, int2> {};
    for g in sc.groups {
        let id = g.model << 20 | g.tint;
        var parts = int2 { 0, 0 };
        let have = variant.get(id);
        if have {
            parts = have;
        } else {
            let first = d.parts.len;
            for b in world::merged_batches(sc, g.model, g.tint) { add_batch(d, sc, seen, b, true); }
            parts = int2 { first as i32, (d.parts.len - first) as i32 };
            variant.insert(id, parts);
        }
        if parts.y == 0 || g.transform_count <= 0 { continue; }
        d.groups.push(Group { first_part: parts.x, part_count: parts.y, first_transform: d.transforms.len,
                              count: g.transform_count, center: g.center, radius: g.radius, small: g.small });
        d.transforms.append(sc.transforms[g.first_transform..g.first_transform + g.transform_count]);
    }
}

// What the chunk costs the GPU, as WorldViewModel.BuildChunk counted it.
fn geometry_bytes(d: const MeshData&) -> i64 {
    var bytes = d.vertices.len * 4 + d.transforms.len * 64;
    for p in d.parts { bytes += p.index_count * (if p.vertex_count <= 65536 { 2 } else { 4 }); }
    return bytes;
}
