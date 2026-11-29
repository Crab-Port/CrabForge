// The 3D pages' background work: world chunks and places built into scenes
// (WorldViewModel.BuildChunk / LoadAsync), characters assembled and exported
// (PedsViewModel). Workers share nothing with the main thread, so each keeps
// its own copy of the index (loaded from the same caches, so rows agree),
// model lookup and texture catalog, made again when the game or index
// changes. Results go back as render::MeshMsg plus a small done message.

import std;
import vec;
import mat;
import math;
import dictionary;
import os;
import core.fsutil;
import core.carve.resource;
import core.index.game_index;
import core.index.indexer;
import core.index.model_lookup;
import core.model.mesh;
import core.model.texture_catalog;
import core.model.gltf_export;
import core.world.map_placement;
import core.world.scene;
import core.peds.ped_library;
import core.peds.face_presets;
import core.peds.ped_assembler;
import core.ttpf.decoder;
import gui.game;
import gui.render.mesh_data;
import gui.render.streaming;
namespace render;

let JOB_CHUNK = 0;
let JOB_PLACE = 1;
let JOB_PED = 2;
let JOB_EXPORT = 3;
let JOB_TEXTURE = 4;

let PLACEMENT_CACHE = 1024;
let MAX_ENTITIES = 120000;
let WORKERS = 2;

struct Job {
    kind: i64,
    generation: i64,            // the view's, for the results
    index_generation: i64,      // game::generation: the worker reloads when it changes
    root: u8[..1024],
    index_dir: u8[..1024],
    key: i64,
    tier: i64,
    cell_x: i32,
    cell_y: i32,
    cell_size: f32,
    interior: bool,
    character: i64,
    path: u8[..1024],
    width: u32 = 0,             // JOB_TEXTURE: the texture's width when uploaded (its TexKey)
    rows: i64[],                // index rows: the cell's or the place's map blocks
}

// A job for the open game.
fn base_job(kind: i64, rows: const i64[:]) -> Job {
    var j = Job { kind: kind, generation: 0, index_generation: game::generation, root: "", index_dir: "", key: 0, tier: 0,
                  cell_x: 0, cell_y: 0, cell_size: 0.0, interior: false, character: -1, path: "", rows: rows };
    j.root.append(game::root[..min(game::root.len, j.root.cap)]);
    j.index_dir.append(game::index_dir[..min(game::index_dir.len, j.index_dir.cap)]);
    return j;
}

struct WorldDone {
    generation: i64,
    key: i64,
    place: bool,
    ok: bool,
    bytes: i64,
    instances: i64,
    models: i64,
    missing: i64,
    skipped: i64,
}

struct WorldProgress { generation: i64, done: i64, total: i64 }

struct PedDone {
    generation: i64,
    exported: bool,
    ok: bool,
    meshes: i64,
    textured: i64,
    vertices: i64,
    face_source: u8[..128],
    error: u8[..256],
}

// WorldViewModel.LodTierOf: which LOD tier an entity streams in, NO_TIER
// for an HD model.
fn lod_tier_of(e: world::MapEntity, ml: index::ModelLookup&, ix: index::Index&) -> i64 {
    if world::has_lod_level(e) {
        return match e.level {
            Lod => TIER_LOD,
            Slod1 => TIER_SLOD1,
            Slod2 => TIER_SLOD2,
            Slod3, Slod4 => TIER_SLOD3,
            _ => NO_TIER,
        };
    }
    if !index::is_lod_parent(ml, ix, e) { return NO_TIER; }
    let lod = index::lod_distance(ml, e);
    let m = ml.models.get(e.archetype);
    if lod <= 0.0 && m {
        var name: u8[>..] = [];
        index::model_ref_name(name, ix, m);
        to_lower(name);
        if find(name, "slod3") >= 0 || find(name, "slod4") >= 0 { return TIER_SLOD3; }
        if find(name, "slod2") >= 0 { return TIER_SLOD2; }
        if find(name, "slod") >= 0 { return TIER_SLOD1; }
        return TIER_LOD;
    }
    if lod <= 750.0 { return TIER_LOD; }
    if lod <= 1600.0 { return TIER_SLOD1; }
    if lod <= 3200.0 { return TIER_SLOD2; }
    return TIER_SLOD3;
}

fn cell_coord(v: f32) -> i32 {
    let f = floor(v);
    if is_nan(f) { return 0; }
    return clamp(f, -2147483648.0, 2147483647.0) as i32;
}

struct Span { first: i64, count: i64 }

fn text_into<B>(out: B&, s: const u8[:]) { out.append(s[..min(s.len, out.cap - out.len)]); }

var workers_started = false;

fn start_workers() {
    if workers_started { return; }
    workers_started = true;
    for i in WORKERS { thread_spawn(job_worker); }
}

fn send_job(j: const Job&) {
    start_workers();
    qput(j);
}

thread_fn job_worker() {
    var ix = index::Index {};
    var ml = index::ModelLookup {};
    var catalog = model::TextureCatalog {};
    var lib = peds::PedLibrary {};
    var faces = peds::FacePresets {};
    var mp = world::MapPlacement {};
    var cached: world::MapEntity[>..] = [];
    var spans = dictionary<i64, Span> {};
    var radii = dictionary<u32, f32> {};
    var sc = world::Scene {};
    var set = model::MeshSet {};
    var ped = model::MeshSet {};
    var root: u8[>..] = [];
    var loaded_generation: i64 = -1;
    var have_lib = false;
    var have_faces = false;
    var ped_character: i64 = -1;
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    var path: u8[>..] = [];
    var picked: world::MapEntity[>..] = [];

    fn ensure_game(j: const Job&) {
        if j.index_generation == loaded_generation && root == j.root { return; }
        root.clear();
        root.append(j.root);
        index::load_cached(ix, root, j.index_dir);
        index::build_model_lookup(ml, ix);
        model::build_catalog(catalog, root);
        loaded_generation = j.index_generation;
        have_lib = false;
        have_faces = false;
        ped_character = -1;
        spans.clear();
        cached.clear();
        radii.clear();
    }

    // Parses a map block into `mp`; false when it cannot be read.
    fn parse_block(row: i64) -> bool {
        world::clear_placement(mp);
        if row < 0 || row >= ix.entries.len { return false; }
        let e = ix.entries[row];
        path.clear();
        fsutil::join(path, root, index::archive_path(ix, e));
        if !carve::load(path, index::streams_of(ix, e), sys, gfx, false) { return false; }
        return world::parse_placement(carve::Res { sys: sys, gfx: gfx }, mp);
    }

    // A block's entities, parsed once (WorldViewModel.Placement's cache).
    fn placement(row: i64) -> Span {
        let have = spans.get(row);
        if have { return have; }
        if spans.count >= PLACEMENT_CACHE {
            spans.clear();
            cached.clear();
        }
        let first = cached.len;
        if parse_block(row) { cached.append(mp.entities); }
        let s = Span { first: first, count: cached.len - first };
        spans.insert(row, s);
        return s;
    }

    fn chunk(j: const Job&) {
        picked.clear();
        let lod = j.tier >= TIER_LOD;
        for row in j.rows {
            let s = placement(row);
            for e in cached[s.first..s.first + s.count] {
                if cell_coord(e.position.x / j.cell_size) != j.cell_x || cell_coord(e.position.y / j.cell_size) != j.cell_y { continue; }
                let t = lod_tier_of(e, ml, ix);
                if lod {
                    if t == j.tier { picked.push(e); }
                    continue;
                }
                if t != NO_TIER { continue; }
                var r, known = index::model_radius(ml, e.archetype);
                if !known {
                    let learned = radii.get(e.archetype);
                    if learned { r = learned; known = true; }
                }
                if known && hd_tier_of(r) != j.tier { continue; }
                picked.push(e);
            }
        }
        var done = WorldDone { generation: j.generation, key: j.key, place: false, ok: true, bytes: 0,
                               instances: 0, models: 0, missing: 0, skipped: 0 };
        if picked.len == 0 { qput(done); return; }
        fn keep(hash: u32, radius: f32) -> bool {
            if lod { return true; }
            radii.insert(hash, radius);
            let known_r, known = index::model_radius(ml, hash);
            return hd_tier_of(if known { known_r } else { radius }) == j.tier;
        }
        fn quiet(done_models: i64, total: i64) { }
        catalog.max_dimension = 128;
        world::build_scene_keeping(sc, set, picked, ml, ix, root, catalog, j.cell_size, keep, quiet);
        if sc.instances.len > 0 {
            var d = MeshData {};
            add_scene(d, sc);
            done.bytes = geometry_bytes(d);
            let m = message(d, VIEW_WORLD, j.key, level_of(j.tier), j.generation);
            qput(m);
        }
        done.instances = sc.instances.len;
        qput(done);
    }

    fn place(j: const Job&) {
        picked.clear();
        var skipped = 0;
        for row in j.rows {
            if picked.len >= MAX_ENTITIES { break; }
            if !parse_block(row) { skipped++; continue; }
            for e in mp.entities {
                if index::is_lod_parent(ml, ix, e) { continue; }
                picked.push(e);
                if picked.len >= MAX_ENTITIES { break; }
            }
        }
        fn progress(done_models: i64, total: i64) { qput(WorldProgress { generation: j.generation, done: done_models, total: total }); }
        catalog.max_dimension = if j.interior { 256 } else { 128 };
        world::build_scene(sc, set, picked, ml, ix, root, catalog, 200.0, progress);
        var d = MeshData {};
        add_scene(d, sc);
        let m = message(d, VIEW_WORLD, SINGLE_KEY, 0, j.generation, true);
        qput(m);
        qput(WorldDone { generation: j.generation, key: SINGLE_KEY, place: true, ok: true, bytes: geometry_bytes(d),
                         instances: sc.instances.len, models: sc.models.len, missing: sc.missing_models, skipped: skipped });
    }

    // Assembles character `c` into `ped` unless it is already there.
    fn assemble(j: const Job&, source: u8[>..]&) -> bool {
        if !have_lib {
            peds::build_peds(lib, ix);
            have_lib = true;
        }
        if j.character < 0 || j.character >= lib.characters.len { return false; }
        let c = lib.characters[j.character];
        let head, has_head = peds::head_of(lib, c);
        if has_head && !have_faces {
            peds::load_face_presets(faces, ix, root);
            have_faces = true;
        }
        catalog.max_dimension = 2048;
        peds::assemble_ped(ped, lib, c, ix, root, catalog, faces, source);
        ped_character = j.character;
        return true;
    }

    fn assemble_job(j: const Job&) {
        var source: u8[>..] = [];
        var done = PedDone { generation: j.generation, exported: false, ok: false, meshes: 0, textured: 0, vertices: 0,
                             face_source: "", error: "" };
        if assemble(j, source) {
            var d = MeshData {};
            add_mesh_set(d, ped);
            let m = message(d, VIEW_PEDS, SINGLE_KEY, 0, j.generation);
            qput(m);
            done.ok = true;
            done.meshes = ped.meshes.len;
            done.textured = peds::textured(ped);
            done.vertices = ped.positions.len;
            text_into(done.face_source, source);
        }
        qput(done);
    }

    fn export_job(j: const Job&) {
        var done = PedDone { generation: j.generation, exported: true, ok: false, meshes: 0, textured: 0, vertices: 0,
                             face_source: "", error: "" };
        var source: u8[>..] = [];
        if ped_character == j.character || assemble(j, source) {
            let err = model::write_glb(ped, j.path);
            done.ok = err.len == 0;
            text_into(done.error, err);
        }
        qput(done);
    }

    // A streamed texture at the size the view asked for (DetailWorker).
    fn texture(j: const Job&) {
        var d = ttpf::DecodedTexture { .. };
        catalog.max_dimension = j.tier as u32;
        let ok = model::catalog_decode(catalog, j.key as! u64, d);
        let m = TexMsg { key: j.key as! u64, width: j.width, size: j.tier as u32, w: d.width, h: d.height, ok: ok,
                         rgba: copy(d.rgba) };
        qput(m);
    }

    loop {
        let j = qget<Job>();
        ensure_game(j);
        match j.kind {
            JOB_CHUNK => chunk(j),
            JOB_PLACE => place(j),
            JOB_PED => assemble_job(j),
            JOB_TEXTURE => texture(j),
            _ => export_job(j),
        }
    }
}
