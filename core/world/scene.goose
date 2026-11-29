// A map placement made drawable: each archetype's model loaded once into a
// MeshSet, every entity an instance of one, then baked into batches by
// the scene batcher.
//
// Matrices are System.Numerics': m[i] is row i, a point is a row vector
// (p * M), and a * b applies a first.

import std;
import math;
import vec;
import mat;
import dictionary;
import binary;
import core.carve.kind;
import core.carve.carver;
import core.carve.resource;
import core.fsutil;
import core.model.mesh;
import core.model.drawable;
import core.model.tint_palette;
import core.model.texture_catalog;
import core.world.map_placement;
import core.index.game_index;
import core.index.model_lookup;
namespace world;

// C# a * b.
fn net_mul(a: float4x4, b: float4x4) -> float4x4 {
    var r = float4x4_identity;
    for i in 4 { r[i] = b[0] * a[i].x + b[1] * a[i].y + b[2] * a[i].z + b[3] * a[i].w; }
    return r;
}

// Vector3.Transform(p, m).
fn net_transform(p: float3, m: float4x4) -> float3 {
    let v = m[0] * p.x + m[1] * p.y + m[2] * p.z + m[3];
    return float3 { v.x, v.y, v.z };
}

// Vector3.TransformNormal(n, m).
fn net_transform_normal(n: float3, m: float4x4) -> float3 {
    let v = m[0] * n.x + m[1] * n.y + m[2] * n.z;
    return float3 { v.x, v.y, v.z };
}

fn translation(p: float3) -> float4x4 {
    var m = float4x4_identity;
    m[3] = float4 { p.x, p.y, p.z, 1.0 };
    return m;
}

// Matrix4x4.CreateFromQuaternion, q as (x, y, z, w).
fn from_quaternion(q: float4) -> float4x4 {
    let xx = q.x * q.x; let yy = q.y * q.y; let zz = q.z * q.z;
    let xy = q.x * q.y; let wz = q.z * q.w; let xz = q.z * q.x;
    let wy = q.y * q.w; let yz = q.y * q.z; let wx = q.x * q.w;
    return [float4 { 1.0 - 2.0 * (yy + zz), 2.0 * (xy + wz), 2.0 * (xz - wy), 0.0 },
            float4 { 2.0 * (xy - wz), 1.0 - 2.0 * (zz + xx), 2.0 * (yz + wx), 0.0 },
            float4 { 2.0 * (xz + wy), 2.0 * (yz - wx), 1.0 - 2.0 * (yy + xx), 0.0 },
            float4 { 0.0, 0.0, 0.0, 1.0 }];
}

// The entity's scale, then its rotation (stored inverted), then its position.
fn entity_transform(e: MapEntity) -> float4x4 {
    let q = e.rotation;
    let ls = q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w;
    var rot = float4 { 0.0, 0.0, 0.0, 1.0 };
    let identity = q.x == 0.0 && q.y == 0.0 && q.z == 0.0 && q.w == 1.0;
    if !identity && !(ls < 1e-6) {
        let conj = float4 { -q.x, -q.y, -q.z, q.w };
        rot = conj / sqrt(ls);
    }
    var scale = float4x4_identity;
    scale[0].x = e.scale_xy;
    scale[1].y = e.scale_xy;
    scale[2].z = e.scale_z;
    return net_mul(net_mul(scale, from_quaternion(rot)), translation(e.position));
}

fn is_finite_entity(e: MapEntity) -> bool {
    let p = e.position;
    let q = e.rotation;
    return is_finite(p.x) && is_finite(p.y) && is_finite(p.z)
        && is_finite(q.x) && is_finite(q.y) && is_finite(q.z) && is_finite(q.w)
        && is_finite(e.scale_xy) && is_finite(e.scale_z) && e.scale_xy != 0.0 && e.scale_z != 0.0
        && abs(p.x) < 100000.0 && abs(p.y) < 100000.0 && abs(p.z) < 100000.0;
}

// Its meshes are `set.meshes[first_mesh..first_mesh + mesh_count]`, each
// with `group` set to this model's index; its name is Scene.names text.
struct SceneModel {
    archetype: u32,
    name_at: i64,
    name_len: i64,
    first_mesh: i64,
    mesh_count: i64,
    center: float3,
    radius: f32,
    tint_rows: i64 = 0,
}

fn row_of(m: SceneModel, tint: u32) -> i64 { if m.tint_rows > 0 { min(tint as i64, m.tint_rows - 1) } else { 0 } }

struct SceneInstance { model: i64, entity: i64, transform: float4x4, tint: i64 = 0 }

// Baked geometry: vertex_count vertices of STRIDE float bit patterns at
// Scene.vertices[first_vertex * STRIDE..] and indices (relative to the
// batch) at Scene.indices[first_index..]. Textures are MeshSet indices.
struct SceneBatch {
    first_vertex: i64 = 0,
    vertex_count: i64 = 0,
    first_index: i64 = 0,
    index_count: i64 = 0,
    texture: i64 = -1,
    normal: i64 = -1,
    mask: i64 = -1,
    layers: i64[..4] = [],
    cutout: bool = false,
    blend: bool = false,
    decal: bool = false,
    small: bool = false,
    center: float3 = float3_0,
    radius: f32 = 0.0,
    triangles: i64 = 0,
}

// Instances of one costly model drawn instanced: Scene.transforms run.
struct InstanceGroup { model: i64, first_transform: i64, transform_count: i64, center: float3, radius: f32, small: bool, tint: i64 = 0 }

struct ModelTint { model: i64, tint: i64 }

fn hash(v: ModelTint) -> u64 { hash_combine(::hash(v.model), ::hash(v.tint)) }

// The merged batches of one (model, tint) variant: Scene.merged run.
struct ModelBatches { model: i64, tint: i64, first_batch: i64, batch_count: i64 }

root struct Scene {
    models: SceneModel[>..] = [],
    names: u8[>..] = [],
    instances: SceneInstance[>..] = [],
    missing_models: i64 = 0,
    batches: SceneBatch[>..] = [],
    merged: SceneBatch[>..] = [],
    vertices: u32[>..] = [],
    indices: u32[>..] = [],
    groups: InstanceGroup[>..] = [],
    transforms: float4x4[>..] = [],
    model_batches: ModelBatches[>..] = [],
}

fn model_name(sc: Scene&, m: SceneModel) -> const u8[:] { sc.names[m.name_at..m.name_at + m.name_len] }

fn meshes_of(set: model::MeshSet&, m: SceneModel) -> const model::Mesh[:] { set.meshes[m.first_mesh..m.first_mesh + m.mesh_count] }

fn clear_scene(sc: Scene&) {
    sc.models.clear();
    sc.names.clear();
    sc.instances.clear();
    sc.missing_models = 0;
    sc.batches.clear();
    sc.merged.clear();
    sc.vertices.clear();
    sc.indices.clear();
    sc.groups.clear();
    sc.transforms.clear();
    sc.model_batches.clear();
}

// How long every array of a MeshSet was, to drop a model again.
struct SetMark {
    meshes: i64, positions: i64, normals: i64, uvs: i64, colors: i64, indices: i64, textures: i64,
    pixels: i64, palettes: i64, palette_rgba: i64, hashes: i64, params: i64,
}

fn set_mark(s: model::MeshSet&) -> SetMark {
    SetMark { meshes: s.meshes.len, positions: s.positions.len, normals: s.normals.len, uvs: s.uvs.len,
              colors: s.colors.len, indices: s.indices.len, textures: s.textures.len, pixels: s.pixels.len,
              palettes: s.palettes.len, palette_rgba: s.palette_rgba.len, hashes: s.hashes.len, params: s.params.len }
}

fn set_rollback(s: model::MeshSet&, m: SetMark) {
    s.meshes.resize(m.meshes);
    s.positions.resize(m.positions);
    s.normals.resize(m.normals);
    s.uvs.resize(m.uvs);
    s.colors.resize(m.colors);
    s.indices.resize(m.indices);
    s.textures.resize(m.textures);
    s.pixels.resize(m.pixels);
    s.palettes.resize(m.palettes);
    s.palette_rgba.resize(m.palette_rgba);
    s.hashes.resize(m.hashes);
    s.params.resize(m.params);
}

fn clear_set(s: model::MeshSet&) { set_rollback(s, SetMark { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }); }

// One archetype's model, loaded into the set.
struct LoadedModel { hash: u32, first_mesh: i64, mesh_count: i64 }

struct SourceHash { source: i64, hash: u32 }

// Loads the model of every distinct archetype of `entities` that `ml`
// knows, reading each source resource once. `KEEP(hash, first, count)`
// sees a model's meshes (at the end of the set) and says whether to keep
// them; with `drop_decals`, untextured decals go first. `P(done, total)`
// reports progress. Returns how many models are missing.
fn load_models<KEEP, P>(set: model::MeshSet&, entities: const MapEntity[:], ml: index::ModelLookup&, ix: index::Index&,
                        game_root: const u8[:], catalog: const model::TextureCatalog?, drop_decals: bool,
                        loaded: LoadedModel[>..]&) -> i64 {
    var distinct = dictionary<u32, bool> {};
    var archetypes: u32[>..] = [];
    for e in entities { if distinct.insert(e.archetype, true) { archetypes.push(e.archetype); } }

    var missing = 0;
    var source_of = dictionary<i64, i64> {};
    var pairs: SourceHash[>..] = [];
    for h in archetypes {
        let m = ml.models.get(h);
        guard m else { missing++; continue; }
        let next = source_of.count;
        let src = source_of.get_or_insert(m.entry, next);
        pairs.push(SourceHash { source: src, hash: h });
    }
    stable_sort(pairs) { a, b => a.source < b.source };

    var done = 0;
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    var path: u8[>..] = [];
    var at = 0;
    while at < pairs.len {
        var end = at + 1;
        while end < pairs.len && pairs[end].source == pairs[at].source { end++; }
        defer at = end;
        let first = ml.models.get(pairs[at].hash);
        guard first else { continue; }
        let e = ix.entries[first.entry];
        path.clear();
        fsutil::join(path, game_root, index::archive_path(ix, e));
        if !carve::load(path, index::streams_of(ix, e), sys, gfx, true) {
            missing += end - at;
            continue;
        }
        let r = carve::Res { sys: sys, gfx: gfx };
        for k in at..end {
            let h = pairs[k].hash;
            let mref = ml.models.get(h);
            guard mref else { continue; }
            let mark = set_mark(set);
            model::extract_meshes(r, set, catalog, if mref.has_drawable { mref.drawable } else { -1 }, 0);
            var kept = mark.meshes;
            for j in mark.meshes..set.meshes.len {
                let m = set.meshes[j];
                if drop_decals && m.pass == model::MaterialPass.Decal && m.texture < 0 && !m.has_terrain { continue; }
                set.meshes[kept] = m;
                kept++;
            }
            set.meshes.resize(kept);
            let count = kept - mark.meshes;
            if count == 0 {
                set_rollback(set, mark);
                missing++;
            } else if KEEP(h, mark.meshes, count) {
                loaded.push(LoadedModel { hash: h, first_mesh: mark.meshes, mesh_count: count });
            } else {
                set_rollback(set, mark);
            }
            done++;
            if done % 8 == 0 || done == archetypes.len { P(done, archetypes.len); }
        }
    }
    return missing;
}

// Centre and half-extent of the meshes' finite positions.
fn mesh_bounds(set: model::MeshSet&, first: i64, count: i64) -> float3, f32 {
    var lo = float3 { 3.4028235e38, 3.4028235e38, 3.4028235e38 };
    var hi = float3 { -3.4028235e38, -3.4028235e38, -3.4028235e38 };
    for m in set.meshes[first..first + count] {
        for p in model::positions_of(set, m) {
            if !is_finite(p.x) || !is_finite(p.y) || !is_finite(p.z) { continue; }
            lo = float3 { min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z) };
            hi = float3 { max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z) };
        }
    }
    if lo.x > hi.x { return float3_0, 0.0; }
    return (lo + hi) * 0.5, length(hi - lo) * 0.5;
}

fn keep_every_model(hash: u32, radius: f32) -> bool { true }

// C# Scene.Build: fills `sc` (and `set`, its meshes) from the entities.
// `KEEP(hash, radius)` may refuse a model by its bounding radius;
// `P(done, total)` reports models loaded.
fn build_scene_keeping<KEEP, P>(sc: Scene&, set: model::MeshSet&, entities: const MapEntity[:], ml: index::ModelLookup&,
                                ix: index::Index&, game_root: const u8[:], catalog: const model::TextureCatalog?,
                                batch_cell: f32) {
    clear_scene(sc);
    clear_set(set);
    var ents: MapEntity[>..] = [];
    for e in entities { if is_finite_entity(e) { ents.push(e); } }

    var radius_of = dictionary<u32, float4> {};
    fn keep(hash: u32, first: i64, count: i64) -> bool {
        let c, r = mesh_bounds(set, first, count);
        if !KEEP(hash, r) { return false; }
        radius_of.insert(hash, float4 { c.x, c.y, c.z, r });
        return true;
    }
    var loaded: LoadedModel[>..] = [];
    let missing = load_models(set, ents, ml, ix, game_root, catalog, true, loaded, keep, P);

    for l in loaded {
        let at = sc.names.len;
        let mref = ml.models.get(l.hash);
        if mref { index::model_ref_name(sc.names, ix, mref); }
        let b = radius_of.get(l.hash);
        var rows = 0;
        for m in set.meshes[l.first_mesh..l.first_mesh + l.mesh_count] { rows = max(rows, model::tint_rows(set, m)); }
        sc.models.push(SceneModel { archetype: l.hash, name_at: at, name_len: sc.names.len - at,
                                    first_mesh: l.first_mesh, mesh_count: l.mesh_count,
                                    center: if b { float3 { b.x, b.y, b.z } } else { float3_0 },
                                    radius: if b { b.w } else { 0.0 }, tint_rows: rows });
    }
    stable_sort(sc.models) { a, b => compare(sc.names[a.name_at..a.name_at + a.name_len], sc.names[b.name_at..b.name_at + b.name_len]) < 0 };

    var index_of = dictionary<u32, i64> {};
    for m, i in sc.models {
        index_of.insert(m.archetype, i);
        for &mesh in set.meshes[m.first_mesh..m.first_mesh + m.mesh_count] { mesh.group = i; }
    }
    for e, i in ents {
        let m = index_of.get(e.archetype);
        if m { sc.instances.push(SceneInstance { model: m, entity: i, transform: entity_transform(e), tint: row_of(sc.models[m], e.tint) }); }
    }
    sc.missing_models = missing;

    scene_batches(sc, set, batch_cell);
    scene_groups(sc, set, max(150.0, batch_cell));
    var variants: ModelTint[>..] = [];
    var seen = dictionary<ModelTint, bool> {};
    for g in sc.groups {
        let v = ModelTint { model: g.model, tint: g.tint };
        if seen.insert(v, true) { variants.push(v); }
    }
    merge_models(sc, set, variants);
}

fn build_scene<P>(sc: Scene&, set: model::MeshSet&, entities: const MapEntity[:], ml: index::ModelLookup&,
                  ix: index::Index&, game_root: const u8[:], catalog: const model::TextureCatalog?, batch_cell: f32 = 200.0) {
    build_scene_keeping(sc, set, entities, ml, ix, game_root, catalog, batch_cell, keep_every_model, P);
}
