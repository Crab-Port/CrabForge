// Probes that build whole scenes or decode audio: area-stats, load-profile,
// scene-stats, awc-multi, awc-info, memory.
//
// The C# measured the managed heap with GC.GetTotalMemory; Goose has no
// heap, so "managed" here is the bytes the built structures hold.
//
// The C# Scene.Build released every mesh's geometry (ReleaseGeometry)
// before returning, so its vertex, triangle and texture totals over
// scene.Models[*].Meshes were always 0. Those lines print 0 here too.

import std;
import os;
import vec;
import dictionary;
import binary;
import core.bytes;
import core.carve.kind;
import core.carve.carver;
import core.carve.resource;
import core.index.game_index;
import core.index.model_lookup;
import core.world.map_placement;
import core.world.scene;
import core.world.scene_batcher;
import core.model.mesh;
import core.model.drawable;
import core.model.texture_catalog;
import core.awc.file;
import core.awc.decoder;
import tools.probe.common;
namespace probe;

fn scene_bytes(sc: const world::Scene&) -> i64 {
    bytes_of(sc.models).len + sc.names.len + bytes_of(sc.instances).len + bytes_of(sc.batches).len
        + bytes_of(sc.merged).len + bytes_of(sc.vertices).len + bytes_of(sc.indices).len + bytes_of(sc.groups).len
        + bytes_of(sc.transforms).len + bytes_of(sc.model_batches).len + bytes_of(sc.textures).len + sc.pixels.len
}

fn scene_mesh_count(sc: const world::Scene&) -> i64 { var n = 0; for m in sc.models { n += m.mesh_count; } return n; }

// Map blocks near `place`: tag mp, bounds, W <= 1500, centre within radius + min(W, 150).
fn scene_blocks_near(place: i64, radius: f32, out: i64[>..]&) {
    let c = bounds_xy(place);
    for e, i in ix.entries {
        if e.tag != "mp" || !index::has_bounds(e) || e.bounds.w > 1500.0 { continue; }
        if distance2(bounds_xy(i), c) <= radius + min(e.bounds.w, 150.0) { out.push(i); }
    }
}

fn scene_find_place(name: const u8[:]) -> i64 {
    for e, i in ix.entries { if e.tag == "mp" && name_of(i) == name { return i; } }
    return -1;
}

// Every block's entities, skipping blocks that do not parse (the C# had no
// guard there and would have crashed).
fn scene_entities(blocks: const i64[:], skip_lods: bool, out: world::MapEntity[>..]&) {
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    for b in blocks {
        if !load_res(b, false, sys, gfx) { continue; }
        var mp = world::MapPlacement { .. };
        if !world::parse_placement(carve::Res { sys: sys, gfx: gfx }, mp) { continue; }
        for x in mp.entities {
            if skip_lods {
                var n: u8[>..] = [];
                if model_name(x.archetype, n) && (find(n, "_lod") >= 0 || find(n, "slod") >= 0) { continue; }
            }
            out.push(x);
        }
    }
}

fn cmd_area_stats(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let place = scene_find_place(a[2]);
    if place < 0 { return not_a_block(a[2]); }
    let radius, rok = parse_f32(a[3]);
    if !rok { return not_a_number(a[3]); }
    var blocks: i64[>..] = [];
    scene_blocks_near(place, radius, blocks);
    lookup();
    var ents: world::MapEntity[>..] = [];
    scene_entities(blocks, true, ents);
    var catalog = model::TextureCatalog { .. };
    model::build_catalog(catalog, game_root, 128);
    var sc = world::Scene { .. };
    var set = model::MeshSet { .. };
    world::build_scene(sc, set, ents, ml, ix, game_root, catalog) { done, total => };
    let after = scene_bytes(sc);

    let vtx = 0;
    let idx = 0;
    print(blocks.len, " blocks, ", ents.len, " entities, ", sc.models.len, " models, ", scene_mesh_count(sc), " meshes, ",
          n0s(vtx), " vertices, ", n0s(idx / 3), " triangles");
    print("managed after build: ", after >> 20, " MB, process working set ", working_set() >> 20, " MB");
    print("GPU geometry: ", (vtx * 32 + idx * 4) >> 20, " MB; textures refs 0 = 0 MB, unique 0 = 0 MB");

    var bv = 0;
    var bi = 0;
    var small = 0;
    for b in sc.batches {
        bv += b.vertex_count * world::STRIDE / 8;
        bi += b.index_count;
        if b.small { small++; }
    }
    var inst_models: i64[>..] = [];
    var draws = 0;
    for g in sc.groups {
        if !contains(inst_models, g.model) { inst_models.push(g.model); }
        draws += sc.models[g.model].mesh_count;
    }
    print("instance groups ", sc.groups.len, " over ", inst_models.len, " models; draws if all visible: ", draws,
          "; batches small/total ", small, "/", sc.batches.len);
    stable_sort(inst_models) { x, y => sc.models[x].mesh_count > sc.models[y].mesh_count };
    for m, k in inst_models {
        if k >= 5 { break; }
        var instances = 0;
        for g in sc.groups { if g.model == m { instances += g.transform_count; } }
        print("   ", world::model_name(sc, sc.models[m]), ": ", sc.models[m].mesh_count, " meshes, ", instances, " instances");
    }
    print("batches ", sc.batches.len, ": ", n0s(bv), " vertices (", (bv * 32) >> 20, " MB), ", n0s(bi / 3), " triangles (",
          (bi * 4) >> 20, " MB indices), small ", small);
    print("meshes whose texture is >5% magenta:");
    return 0;
}

struct SceneSize { hash: u32, bytes: i64, radius: f32 }
struct SceneBare { name_at: i64, name_len: i64, bytes: i64, bare: i64, total: i64 }

fn cmd_load_profile(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let place = scene_find_place(a[2]);
    if place < 0 { return not_a_block(a[2]); }
    let radius, rok = parse_f32(a[3]);
    if !rok { return not_a_number(a[3]); }
    lookup();
    var t0 = clock();
    var blocks: i64[>..] = [];
    scene_blocks_near(place, radius, blocks);
    var ents: world::MapEntity[>..] = [];
    scene_entities(blocks, false, ents);
    print("placements: ", blocks.len, " blocks, ", ents.len, " entities in ", fs(elapsed(t0), 1), "s");

    var lods = Counts { .. };
    var flags = Counts { .. };
    for e in ents { add(lods, binary::bits_of_f32(e.lod_distance)); add(flags, e.flags); }
    for k, n in by_value_desc(lods) {
        if n >= 12 { break; }
        let bits = lods.keys[k];
        var line: u8[>..] = [];
        line.append("  +0x60 = 0x");
        hex(line, bits, 8);
        line.append(" (");
        netf(line, binary::f32_of_bits(bits));
        format(line, "): ", lods.values[k]);
        print(line);
    }
    for k, n in by_value_desc(flags) {
        if n >= 8 { break; }
        var line: u8[>..] = [];
        line.append("  flags 0x");
        hex(line, flags.keys[k], 8);
        format(line, ": ", flags.values[k]);
        print(line);
    }

    var catalog = model::TextureCatalog { .. };
    model::build_catalog(catalog, game_root, 128);
    var archetypes: u32[>..] = [];
    var seen = dictionary<u32, bool> {};
    for e in ents {
        if seen.insert(e.archetype, true) && ml.models.contains(e.archetype) { archetypes.push(e.archetype); }
    }

    var load_time = 0.0;
    var mesh_time = 0.0;
    var total_bytes = 0;
    var sizes: SceneSize[>..] = [];
    var bare: SceneBare[>..] = [];
    var bare_names: u8[>..] = [];
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    t0 = clock();
    for h in archetypes {
        let m = ml.models.get(h);
        guard m else { continue; }
        let t1 = clock();
        if !load_res(m.entry, true, sys, gfx) { continue; }
        let t2 = clock();
        total_bytes += sys.len + gfx.len;
        var set = model::MeshSet { .. };
        model::extract_meshes(carve::Res { sys: sys, gfx: gfx }, set, catalog, if m.has_drawable { m.drawable as i64 } else { -1 });
        var lo = float3 { 3.4028235e38, 3.4028235e38, 3.4028235e38 };
        var hi = float3 { -3.4028235e38, -3.4028235e38, -3.4028235e38 };
        for q in set.positions {
            lo = float3 { min(lo.x, q.x), min(lo.y, q.y), min(lo.z, q.z) };
            hi = float3 { max(hi.x, q.x), max(hi.y, q.y), max(hi.z, q.z) };
        }
        sizes.push(SceneSize { hash: h, bytes: set.positions.len * 32 + set.indices.len * 4,
                               radius: if lo.x > hi.x { 0.0 } else { length(hi - lo) / 2.0 } });
        var untex = 0;
        var bare_count = 0;
        for &mesh in set.meshes { if mesh.texture < 0 { untex += mesh.vertex_count * 32; bare_count++; } }
        if untex > 0 {
            let nm = name_of(m.entry);
            var slot = -1;
            for b, k in bare { if bare_names[b.name_at..b.name_at + b.name_len] == nm { slot = k; } }
            if slot < 0 {
                bare.push(SceneBare { name_at: bare_names.len, name_len: nm.len, .. });
                bare_names.append(nm);
                slot = bare.len - 1;
            }
            bare[slot].bytes = untex;
            bare[slot].bare = bare_count;
            bare[slot].total = set.meshes.len;
        }
        mesh_time += clock() - t2;
        load_time += t2 - t1;
    }
    print("models: ", archetypes.len, " in ", fs(elapsed(t0), 1), "s wall; thread time load ", fs(load_time, 1), "s (",
          total_bytes >> 20, " MB), meshes+textures ", fs(mesh_time, 1), "s");

    t0 = clock();
    var sc = world::Scene { .. };
    var set = model::MeshSet { .. };
    world::build_scene(sc, set, ents, ml, ix, game_root, catalog) { done, total => };
    print("full Scene.Build (warm texture cache): ", fs(elapsed(t0), 1), "s, ", sc.batches.len, " batches, ", sc.groups.len, " groups");
    var batch_bytes = 0;
    for b in sc.batches { batch_bytes += b.vertex_count * world::STRIDE * 4 + b.index_count * 4; }
    var model_bytes = 0;
    for mb in sc.model_batches {
        for b in sc.merged[mb.first_batch..mb.first_batch + mb.batch_count] { model_bytes += b.vertex_count * world::STRIDE * 4 + b.index_count * 4; }
    }
    print("geometry: batched ", batch_bytes >> 20, " MB, instanced models ", model_bytes >> 20, " MB");
    var bare_total = 0;
    for b in bare { bare_total += b.bytes; }
    print("untextured: ", bare.len, " models, ", bare_total >> 20, " MB");
    var order: i64[>..] = [];
    for k in bare.len { order.push(k); }
    stable_sort(order) { x, y => bare[x].bytes > bare[y].bytes };
    for k, n in order {
        if n >= 15 { break; }
        let b = bare[k];
        print("  ", bare_names[b.name_at..b.name_at + b.name_len], ": ", b.bare, "/", b.total, " meshes bare, ", b.bytes >> 10, " KB");
    }

    var per_arch = Counts { .. };
    for e in ents { add(per_arch, e.archetype); }
    let bounds: f32[7] = [0.0, 2.0, 5.0, 10.0, 20.0, 50.0, 1e9];
    for k in 6 {
        let lo = bounds[k];
        let hi = bounds[k + 1];
        var models = 0;
        var placed_entities = 0;
        var unique = 0;
        var placed = 0;
        for s in sizes {
            if !(s.radius >= lo && s.radius < hi) { continue; }
            let at = per_arch.at.get(s.hash);
            let count = if at { per_arch.values[at] } else { 0 };
            models++;
            placed_entities += count;
            unique += s.bytes;
            placed += s.bytes * count;
        }
        print("  radius [", nf(lo), ", ", nf(hi), "): ", models, " models, ", placed_entities, " entities, unique ",
              unique >> 20, " MB, placed ", placed >> 20, " MB");
    }
    return 0;
}

fn cmd_scene_stats(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let off, ok = parse_hex(a[3]);
    if !ok { return not_a_number(a[3]); }
    var hit = -1;
    for e, i in ix.entries { if hit < 0 && archive_of(i) == a[2] && e.offset == off { hit = i; } }
    if hit < 0 { return not_indexed(str(a[2], "@", a[3])); }
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    var mp = world::MapPlacement { .. };
    if !load_res(hit, false, sys, gfx) { return unreadable(hit); }
    if !world::parse_placement(carve::Res { sys: sys, gfx: gfx }, mp) { return not_placement(hit); }
    lookup();
    var catalog = model::TextureCatalog { .. };
    model::build_catalog(catalog, game_root, 256);
    let t0 = clock();
    var sc = world::Scene { .. };
    var set = model::MeshSet { .. };
    world::build_scene(sc, set, mp.entities, ml, ix, game_root, catalog) { done, total => };
    print("built in ", fs(elapsed(t0), 1), "s: ", sc.models.len, " models, ", scene_mesh_count(sc), " meshes, 0 vertices, 0 triangles");
    print("managed heap after build: ", scene_bytes(sc) >> 20, " MB");
    print("GPU vertex+index upload: 0 MB");
    print("textures uploaded per mesh: 0 = 0 MB (+mips ~0 MB); unique: 0 = 0 MB");
    return 0;
}

fn cmd_awc_multi(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let take, tok = parse_i32(a[2]);
    var found = 0;
    var scanned = 0;
    var head: u8[>..] = [];
    for e, i in ix.entries {
        if e.kind != carve::Kind.Audio { continue; }
        if !tok { return not_a_number(a[2]); }
        if found >= take { break; }
        head.clear();
        var path: u8[>..] = [];
        path_of(i, path);
        var ok = false;
        if index::is_raw(e) {
            ok = read_file(path, e.offset as i64, 16, head) == 16;
        } else {
            let streams = index::streams_of(ix, e);
            var scratch: u8[>..] = [];
            ok = streams.len > 0 && carve::inflate_stream(path, streams[0], head, scratch);
        }
        if !ok {
            if scanned < 2 { print("EndOfStreamException Unable to read beyond the end of the stream."); }
            scanned++;
            continue;
        }
        scanned++;
        if head.len < 8 || (bytes::u16le(head, 6) & 4) == 0 { continue; }
        found++;
        var data: u8[>..] = [];
        read_all(i, data);
        let f, parsed = awc::parse(data, data.len);
        if !parsed { return fail(str(index::display(ix, e), ": the AWC header could not be read.")); }
        let tracks = awc::decode(data);
        var line = index::display(ix, e);
        line.append(" flags 0x");
        hex(line, f.flags, 4);
        line.append(" tracks ");
        for t, k in tracks {
            if k >= 6 { break; }
            if k > 0 { line.push(','); }
            format(line, t.channels, "ch ");
            fixed(line, awc::seconds(t), 1);
            format(line, "s @", t.sample_rate);
        }
        print(line);
        var shown = false;
        for c in f.chunks {
            if shown || c.tag != awc::TAG_STREAM_FORMAT { continue; }
            shown = true;
            for k in min(4, (c.size - 12) / 16) {
                var hexed: u8[>..] = [];
                hexed.append("   ch ");
                let at = c.offset + 12 + k * 16;
                if !bytes::fits(data, at, 16) { return fail(str(index::display(ix, e), ": a stream format chunk runs past the end of the file.")); }
                hex_bytes(hexed, data[at..at + 16]);
                print(hexed);
            }
        }
    }
    print("scanned ", scanned);
    return 0;
}

fn cmd_awc_info(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let take, tok = parse_i32(a[2]);
    if !tok { return not_a_number(a[2]); }
    var tags = Counts { .. };
    var taken = 0;
    for e, i in ix.entries {
        if e.kind != carve::Kind.Audio { continue; }
        if taken >= take { break; }
        taken++;
        var data: u8[>..] = [];
        if !read_all(i, data) { continue; }
        let f, parsed = awc::parse(data, data.len);
        if !parsed { continue; }
        let tracks = awc::decode(data);
        var line = index::display(ix, e);
        line.append(" flags 0x");
        hex(line, f.flags, 4);
        format(line, " streams ", f.streams.len, " decoded ");
        for t, k in tracks {
            if k >= 4 { break; }
            if k > 0 { line.push(','); }
            format(line, t.channels, "ch ", if t.channels > 0 { t.samples.len / t.channels } else { 0 }, "smp @", t.sample_rate);
        }
        print(line);
        for s in min(3, f.streams.len) {
            for c in awc::stream_chunks(f, s) {
                if c.tag == awc::TAG_DATA { continue; }
                add(tags, c.tag);
                let n = min(c.size, 48);
                if !bytes::fits(data, c.offset, n) { return fail(str(index::display(ix, e), ": a chunk runs past the end of the file.")); }
                var row: u8[>..] = [];
                row.append("   tag 0x");
                hex(row, c.tag, 2);
                row.append(" size ");
                align(row, str(c.size), 6);
                row.push(' ');
                hex_bytes(row, data[c.offset..c.offset + n]);
                print(row);
            }
        }
    }
    var line: u8[>..] = [];
    for k in tags.keys.len {
        if k > 0 { line.push(' '); }
        line.append("0x");
        hex(line, tags.keys[k], 2);
        format(line, ":", tags.values[k]);
    }
    print(line);
    return 0;
}

fn index_bytes() -> i64 {
    bytes_of(ix.archives).len + ix.names.len + bytes_of(ix.entries).len + bytes_of(ix.streams).len
        + bytes_of(ix.children).len + bytes_of(ix.archetypes).len
}

fn cmd_memory(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    print("index: ", n0s(ix.entries.len), " entries, ", index_bytes() >> 20, " MB managed");
    var c = model::TextureCatalog { .. };
    model::build_catalog(c, a[1]);
    let held = bytes_of(c.stores).len + c.paths.len + bytes_of(c.chunks).len + bytes_of(c.textures).len;
    print("texture catalog: ", n0s(model::catalog_count(c)), " textures, ", held >> 20, " MB managed");
    print("process working set: ", working_set() >> 20, " MB");
    return 0;
}
