// Bakes a scene's instances into a few large batches: everything in one
// cell of the map that shares a material becomes one vertex buffer, up to
// 64K vertices. Models whose copies would cost too many duplicated
// vertices are drawn instanced instead (scene_groups / merge_models).
//
// A vertex is STRIDE floats: position xyz, packed normal + alpha, uv,
// terrain-layer uv, packed tint. They are kept as bit patterns, since a
// packed tint can be a NaN.

import std;
import math;
import vec;
import mat;
import dictionary;
import binary;
import core.model.mesh;
import core.model.mesh_normals;
import core.model.tint_palette;
import core.world.map_grid;
import core.world.scene;
namespace world;

let DUPLICATION_BUDGET: i64 = 50000;
let STRIDE = 9;
let MAX_BATCH_VERTICES = 1 << 16;
let WHITE: u32 = 0xffffffff;

// A texture's identity: streamed ones by catalog key, which the C# shared
// between models through its decode cache; embedded ones by set index.
struct TexId { key: u64, index: i64 }

fn tex_id(set: model::MeshSet&, t: i64) -> TexId {
    if t < 0 || t >= set.textures.len { return TexId { key: 0, index: -1 }; }
    let key = set.textures[t].key;
    return if key != 0 { TexId { key: key, index: -2 } } else { TexId { key: 0, index: t } };
}

fn hash(t: TexId) -> u64 { hash_combine(::hash(t.key), ::hash(t.index)) }

struct BatchKey {
    cx: i32,
    cy: i32,
    small: bool,
    texture: TexId,
    normal: TexId,
    cutout: bool,
    blend: bool,
    decal: bool,
    mask: TexId,
    layers: TexId[4],
}

fn hash(k: BatchKey) -> u64 {
    var h = hash_combine(::hash(k.cx), ::hash(k.cy));
    h = hash_combine(h, ::hash(k.small) ^ (::hash(k.cutout) << 1) ^ (::hash(k.blend) << 2) ^ (::hash(k.decal) << 3));
    h = hash_combine(hash_combine(h, hash(k.texture)), hash_combine(hash(k.normal), hash(k.mask)));
    for l in k.layers { h = hash_combine(h, hash(l)); }
    return h;
}

// What a mesh is batched by, and the textures and uv sets it brings.
struct MeshKey {
    key: BatchKey,
    texture: i64,
    normal: i64,
    terrain: bool,
    mask: i64,
    layers: i64[..4],
    uv: bool,
    uv1: i64,
}

fn key_of(cx: i32, cy: i32, small: bool, set: model::MeshSet&, m: model::Mesh) -> MeshKey {
    let uv = m.uv_first.len > 0;
    let terrain = uv && m.has_terrain && m.terrain_uv >= 0 && m.terrain_uv < m.uv_first.len;
    let tex = if uv && !terrain { m.texture } else { -1 };
    let nrm = if uv { m.normal_map } else { -1 };
    let cutout = tex >= 0 && m.texture_cutout;
    let blend = tex >= 0 && !cutout && (m.pass == model::MaterialPass.Alpha || m.pass == model::MaterialPass.Decal);
    var out = MeshKey {
        key: BatchKey { cx: cx, cy: cy, small: small, texture: tex_id(set, tex), normal: tex_id(set, nrm),
                        cutout: cutout, blend: blend, decal: m.pass == model::MaterialPass.Decal,
                        mask: tex_id(set, -1), layers: [tex_id(set, -1); 4] },
        texture: tex, normal: nrm, terrain: terrain, mask: -1, layers: [], uv: uv, uv1: -1,
    };
    if terrain {
        out.mask = m.terrain_mask;
        out.layers = m.terrain_layers;
        out.uv1 = m.terrain_uv;
        out.key.mask = tex_id(set, m.terrain_mask);
        for l, k in m.terrain_layers { out.key.layers[k] = tex_id(set, l); }
    }
    return out;
}

fn is_instanced(instance_count: i64, vertices: i64) -> bool {
    instance_count >= 2 && vertices * (instance_count - 1) > DUPLICATION_BUDGET
}

// Models drawn instanced: is_instanced over their instance count and
// vertex count.
fn instanced_models(sc: Scene&, set: model::MeshSet&, out: bool[>..]&) {
    var counts: i64[>..] = [];
    counts.resize(sc.models.len, 0);
    for i in sc.instances { counts[i.model] += 1; }
    out.resize(sc.models.len, false);
    for m, k in sc.models {
        var vertices = 0;
        for mesh in meshes_of(set, m) { vertices += mesh.vertex_count; }
        out[k] = is_instanced(counts[k], vertices);
    }
}

fn row_length(v: float4) -> f32 { sqrt(v.x * v.x + v.y * v.y + v.z * v.z) }

fn max_scale(t: float4x4) -> f32 { max(row_length(t[0]), row_length(t[2])) }

// MathF.Round: halves go to the even neighbour.
fn round_even(v: f32) -> f32 {
    let r = floor(v);
    let frac = v - r;
    if frac > 0.5 || (frac == 0.5 && r - 2.0 * floor(r / 2.0) != 0.0) { return r + 1.0; }
    return r;
}

fn snorm(v: f32) -> u32 {
    let r = round_even(v * 127.0);
    if is_nan(r) { return 0; }
    return clamp(r, -127.0, 127.0) as i32 as! u8;
}

// Normal as three signed bytes, alpha scaled to 0..127 in the top byte.
fn pack_normal(n: float3, alpha: u8) -> u32 {
    snorm(n.x) | snorm(n.y) << 8 | snorm(n.z) << 16 | ((alpha as u32) * 127 / 255) << 24
}

struct Part { group: i64, mesh: i64, transform: float4x4, row: i64, uv: bool, uv1: i64, vertices: i64 }

struct BatchGroup { slot: i64, key: MeshKey, vertices: i64 }

// Meshes batched together, in the C#'s order: by first appearance of
// their key, then by group within a key.
root struct Batching {
    slots: dictionary<BatchKey, i64> = dictionary<BatchKey, i64> {},
    last_group: i64[>..] = [],
    groups: BatchGroup[>..] = [],
    parts: Part[>..] = [],
}

fn reset_batching(b: Batching&) {
    b.slots.clear();
    b.last_group.clear();
    b.groups.clear();
    b.parts.clear();
}

fn add_part(b: Batching&, k: MeshKey, mesh: i64, transform: float4x4, row: i64, vertices: i64) {
    var slot = -1;
    let known = b.slots.get(k.key);
    if known {
        slot = known;
    } else {
        slot = b.last_group.len;
        b.slots.insert(k.key, slot);
        b.last_group.push(b.groups.len);
        b.groups.push(BatchGroup { slot: slot, key: k, vertices: 0 });
    }
    var g = b.last_group[slot];
    if b.groups[g].vertices + vertices > MAX_BATCH_VERTICES {
        g = b.groups.len;
        b.groups.push(BatchGroup { slot: slot, key: k, vertices: 0 });
        b.last_group[slot] = g;
    }
    b.parts.push(Part { group: g, mesh: mesh, transform: transform, row: row, uv: k.uv, uv1: k.uv1, vertices: vertices });
    b.groups[g].vertices += vertices;
}

// Per-mesh normals for lighting, computed once per mesh.
root struct NormalCache {
    first: dictionary<i64, i64> = dictionary<i64, i64> {},
    normals: float3[>..] = [],
}

fn normals_at(c: NormalCache&, set: model::MeshSet&, mesh: i64) -> i64 {
    let known = c.first.get(mesh);
    if known { return known; }
    let at = c.normals.len;
    model::mesh_normals(set, set.meshes[mesh], c.normals);
    c.first.insert(mesh, at);
    return at;
}

// Bakes every group of `b` into `out`, appending geometry to the scene.
fn fill_groups(sc: Scene&, set: model::MeshSet&, b: Batching&, cache: NormalCache&, out: SceneBatch[>..]&) {
    stable_sort(b.parts) { x, y => x.group < y.group };
    var first_part: i64[>..] = [];
    var part_count: i64[>..] = [];
    first_part.resize(b.groups.len, 0);
    part_count.resize(b.groups.len, 0);
    for p, i in b.parts {
        if part_count[p.group] == 0 { first_part[p.group] = i; }
        part_count[p.group] += 1;
    }
    var order: i64[>..] = [];
    for g in b.groups.len { order.push(g); }
    stable_sort(order) { x, y => b.groups[x].slot < b.groups[y].slot };
    for g in order {
        if b.groups[g].vertices == 0 { continue; }
        out.push(fill(sc, set, b.groups[g].key, b.parts[first_part[g]..first_part[g] + part_count[g]], cache));
    }
}

fn fill(sc: Scene&, set: model::MeshSet&, k: MeshKey, parts: const Part[:], cache: NormalCache&) -> SceneBatch {
    var batch = SceneBatch { first_vertex: sc.vertices.len / STRIDE, first_index: sc.indices.len,
                             texture: k.texture, normal: k.normal, cutout: k.key.cutout, blend: k.key.blend,
                             decal: k.key.decal, small: k.key.small, .. };
    if k.terrain {
        batch.mask = k.mask;
        batch.layers = k.layers;
    }
    var lo = float3 { 3.4028235e38, 3.4028235e38, 3.4028235e38 };
    var hi = float3 { -3.4028235e38, -3.4028235e38, -3.4028235e38 };
    var base: u32 = 0;
    for part in parts {
        let m = set.meshes[part.mesh];
        let t = part.transform;
        let n_at = normals_at(cache, set, part.mesh);
        let inv = inverse(t);
        let det = determinant(t);
        let normal_matrix = if abs(det) >= 1.401298e-45 { transpose(inv) } else { t };
        let translucent = model::is_translucent(m) && m.color_first >= 0;
        let colors = model::colors_of(set, m);
        let pos = model::positions_of(set, m);
        let uv0 = if part.uv { model::uv_of(set, m, 0) } else { set.uvs[0..0] };
        let uv1 = if part.uv1 >= 0 { model::uv_of(set, m, part.uv1) } else { set.uvs[0..0] };
        for i in part.vertices {
            let p = net_transform(pos[i], t);
            var nn = net_transform_normal(cache.normals[n_at + i], normal_matrix);
            let len = length(nn);
            if len > 1e-12 { nn = nn / len; }
            sc.vertices.push(binary::bits_of_f32(p.x));
            sc.vertices.push(binary::bits_of_f32(p.y));
            sc.vertices.push(binary::bits_of_f32(p.z));
            sc.vertices.push(pack_normal(nn, if translucent { colors[4 * i + 3] } else { 255 }));
            sc.vertices.push(binary::bits_of_f32(if part.uv { uv0[i].x } else { 0.0 }));
            sc.vertices.push(binary::bits_of_f32(if part.uv { uv0[i].y } else { 0.0 }));
            sc.vertices.push(binary::bits_of_f32(if part.uv1 >= 0 { uv1[i].x } else { 0.0 }));
            sc.vertices.push(binary::bits_of_f32(if part.uv1 >= 0 { uv1[i].y } else { 0.0 }));
            let tint, tinted = model::tint_colour(set, m, part.row, i);
            sc.vertices.push(if tinted { tint } else { WHITE });
            lo = float3 { min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z) };
            hi = float3 { max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z) };
        }
        let ix = model::indices_of(set, m);
        let vc = part.vertices as u32;
        var j = 0;
        while j + 2 < ix.len {
            if ix[j] < vc && ix[j + 1] < vc && ix[j + 2] < vc {
                sc.indices.push(base + ix[j]);
                sc.indices.push(base + ix[j + 1]);
                sc.indices.push(base + ix[j + 2]);
            }
            j += 3;
        }
        base += vc;
    }
    batch.vertex_count = sc.vertices.len / STRIDE - batch.first_vertex;
    batch.index_count = sc.indices.len - batch.first_index;
    batch.triangles = batch.index_count / 3;
    batch.center = (lo + hi) * 0.5;
    batch.radius = length(hi - lo) * 0.5;
    return batch;
}

struct CellInstance { cell: i64, instance: i64 }

// C# SceneBatcher.Build: the cell batches of every instance that is not
// drawn instanced, into sc.batches.
fn scene_batches(sc: Scene&, set: model::MeshSet&, cell_size: f32 = 200.0, small_radius: f32 = 3.0) {
    var instanced: bool[>..] = [];
    instanced_models(sc, set, instanced);
    var cell_index = dictionary<GridCell, i64> {};
    var cells: GridCell[>..] = [];
    var members: CellInstance[>..] = [];
    for inst, i in sc.instances {
        if instanced[inst.model] { continue; }
        let c = net_transform(sc.models[inst.model].center, inst.transform);
        let cell = GridCell { x: cell_coord(c.x / cell_size), y: cell_coord(c.y / cell_size) };
        let next = cells.len;
        let k = cell_index.get_or_insert(cell, next);
        if k == next { cells.push(cell); }
        members.push(CellInstance { cell: k, instance: i });
    }
    stable_sort(members) { a, b => a.cell < b.cell };

    var cache = NormalCache { .. };
    var b = Batching { .. };
    var at = 0;
    while at < members.len {
        let cell = cells[members[at].cell];
        reset_batching(b);
        while at < members.len && cells[members[at].cell] == cell {
            let inst = sc.instances[members[at].instance];
            let model = sc.models[inst.model];
            let small = model.radius * max_scale(inst.transform) < small_radius;
            for j in model.first_mesh..model.first_mesh + model.mesh_count {
                let m = set.meshes[j];
                if m.vertex_count == 0 || m.index_count < 3 { continue; }
                add_part(b, key_of(cell.x, cell.y, small, set, m), j, inst.transform, inst.tint, m.vertex_count);
            }
            at++;
        }
        fill_groups(sc, set, b, cache, sc.batches);
    }
}

struct GroupKey { model: i64, tint: i64, cx: i32, cy: i32 }

fn hash(k: GroupKey) -> u64 { hash_combine(hash_combine(::hash(k.model), ::hash(k.tint)), hash_combine(::hash(k.cx), ::hash(k.cy))) }

struct GroupMember { group: i64, instance: i64 }

// C# SceneBatcher.Groups: instanced models' instances by model, tint and
// cell, into sc.groups and sc.transforms.
fn scene_groups(sc: Scene&, set: model::MeshSet&, cell_size: f32 = 150.0, small_radius: f32 = 3.0) {
    var instanced: bool[>..] = [];
    instanced_models(sc, set, instanced);
    var group_index = dictionary<GroupKey, i64> {};
    var keys: GroupKey[>..] = [];
    var members: GroupMember[>..] = [];
    for inst, i in sc.instances {
        if !instanced[inst.model] { continue; }
        let c = net_transform(sc.models[inst.model].center, inst.transform);
        let key = GroupKey { model: inst.model, tint: inst.tint, cx: cell_coord(c.x / cell_size), cy: cell_coord(c.y / cell_size) };
        let next = keys.len;
        let k = group_index.get_or_insert(key, next);
        if k == next { keys.push(key); }
        members.push(GroupMember { group: k, instance: i });
    }
    stable_sort(members) { a, b => a.group < b.group };

    var at = 0;
    while at < members.len {
        let key = keys[members[at].group];
        let model = sc.models[key.model];
        var lo = float3 { 3.4028235e38, 3.4028235e38, 3.4028235e38 };
        var hi = float3 { -3.4028235e38, -3.4028235e38, -3.4028235e38 };
        var scale: f32 = 0.0;
        let first = sc.transforms.len;
        let g = members[at].group;
        while at < members.len && members[at].group == g {
            let t = sc.instances[members[at].instance].transform;
            sc.transforms.push(t);
            scale = max(scale, max_scale(t));
            let c = net_transform(model.center, t);
            lo = float3 { min(lo.x, c.x), min(lo.y, c.y), min(lo.z, c.z) };
            hi = float3 { max(hi.x, c.x), max(hi.y, c.y), max(hi.z, c.z) };
            at++;
        }
        sc.groups.push(InstanceGroup { model: key.model, first_transform: first, transform_count: sc.transforms.len - first,
                                       center: (lo + hi) * 0.5, radius: length(hi - lo) * 0.5 + model.radius * scale,
                                       small: model.radius * scale < small_radius, tint: key.tint });
    }
}

// C# SceneBatcher.MergeModels: each variant's meshes merged by material,
// at the origin, into sc.merged with a run in sc.model_batches.
fn merge_models(sc: Scene&, set: model::MeshSet&, variants: const ModelTint[:]) {
    var cache = NormalCache { .. };
    var b = Batching { .. };
    for v in variants {
        reset_batching(b);
        let model = sc.models[v.model];
        for j in model.first_mesh..model.first_mesh + model.mesh_count {
            let m = set.meshes[j];
            if m.vertex_count == 0 || m.index_count < 3 { continue; }
            add_part(b, key_of(0, 0, false, set, m), j, float4x4_identity, v.tint, m.vertex_count);
        }
        let first = sc.merged.len;
        fill_groups(sc, set, b, cache, sc.merged);
        sc.model_batches.push(ModelBatches { model: v.model, tint: v.tint, first_batch: first, batch_count: sc.merged.len - first });
    }
}

// The merged batches of a variant; empty when it was not merged.
fn merged_batches(sc: Scene&, model: i64, tint: i64) -> const SceneBatch[:] {
    for r in sc.model_batches {
        if r.model == model && r.tint == tint { return sc.merged[r.first_batch..r.first_batch + r.batch_count]; }
    }
    return sc.merged[0..0];
}

// A batch's vertex bit patterns and its indices.
fn batch_vertices(sc: Scene&, b: SceneBatch) -> const u32[:] { sc.vertices[b.first_vertex * STRIDE..(b.first_vertex + b.vertex_count) * STRIDE] }
fn batch_indices(sc: Scene&, b: SceneBatch) -> const u32[:] { sc.indices[b.first_index..b.first_index + b.index_count] }
