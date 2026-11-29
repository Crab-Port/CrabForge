// Probes over models: LOD trees, vertex blobs, decoded meshes and their
// materials around a map block, and the raw carve of an archive.

import std;
import os;
import math;
import vec;
import dictionary;
import core.bytes;
import core.carve.kind;
import core.carve.carver;
import core.carve.resource;
import core.index.game_index;
import core.index.model_lookup;
import core.world.map_placement;
import core.model.mesh_blob;
import core.model.geometry;
import core.model.mesh;
import core.model.drawable_tree;
import core.model.drawable;
import core.model.texture_catalog;
import core.model.gltf_export;
import tools.probe.common;
namespace probe;

// Enumerable.Min over one component of the uvs: NaN as soon as one is met.
fn models_min(uv: const float2[:], k: i64) -> f32 {
    if uv.len == 0 { return 0.0; }                      // never: kept meshes have vertices
    var v = if k == 0 { uv[0].x } else { uv[0].y };
    if is_nan(v) { return v; }
    for p in uv[1..] {
        let x = if k == 0 { p.x } else { p.y };
        if x < v { v = x; } else if is_nan(x) { return x; }
    }
    return v;
}

// Enumerable.Max: NaN counts below everything.
fn models_max(uv: const float2[:], k: i64) -> f32 {
    if uv.len == 0 { return 0.0; }                      // never: kept meshes have vertices
    var i = 0;
    var v = if k == 0 { uv[0].x } else { uv[0].y };
    while is_nan(v) {
        i++;
        if i >= uv.len { return v; }
        v = if k == 0 { uv[i].x } else { uv[i].y };
    }
    for p in uv[i + 1..] {
        let x = if k == 0 { p.x } else { p.y };
        if x > v { v = x; }
    }
    return v;
}

// A float's "E3" text: d.dddE+ddd, the exact value rounded half up like `fixed`.
fn models_e3(out: u8[>..]&, v: f32) {
    if is_nan(v) { out.append("NaN"); return; }
    if is_inf(v) { out.append(if v > 0.0 { "Infinity" } else { "-Infinity" }); return; }
    if v < 0.0 || (v == 0.0 && copysign(1.0 as f32, v) < 0.0) { out.push('-'); }
    var text: u8[>..] = [];
    format_flt(text, abs(v as f64), 160);      // every float's exact decimal digits
    var digits: u8[>..] = [];
    var point = 0;
    for c in text { if c == '.' { point = digits.len; } else { digits.push(c - '0'); } }
    var lead = 0;
    while lead < digits.len && digits[lead] == 0 { lead++; }
    if lead == digits.len { out.append("0.000E+000"); return; }
    var exp = point - lead - 1;
    var m = 0;
    for k in 4 { m = m * 10 + (if lead + k < digits.len { digits[lead + k] as i64 } else { 0 }); }
    if lead + 4 < digits.len && digits[lead + 4] >= 5 { m++; }
    if m == 10000 { m = 1000; exp++; }
    format(out, m / 1000, ".");
    format_int(out, m % 1000, 10, 3, '0');
    out.append(if exp < 0 { "E-" } else { "E+" });
    format_int(out, abs(exp), 10, 3, '0');
}

// Vector3.Min / Vector3.Max per component, value1 being the running bound.
fn models_vmin(a: f32, b: f32) -> f32 { if a < b { a } else { b } }
fn models_vmax(a: f32, b: f32) -> f32 { if a > b { a } else { b } }

// Path.GetFileNameWithoutExtension, as CarvedEntry ids start.
fn models_archive_id(path: const u8[:]) -> const u8[:] {
    let slash = rfind(path, "/");
    let file = if slash >= 0 { path[slash + 1..] } else { path };
    let dot = rfind(file, ".");
    return if dot >= 0 { file[..dot] } else { file };
}

// The archetypes of the entities within `radius` of map block `place`, in
// first-seen order; lods 0 takes all, 1 only LOD parents, 2 none of them.
// Returns 0, or 1 after reporting a bad place or radius.
fn models_area(place: const u8[:], radius_text: const u8[:], lods: i64, out: u32[>..]&) -> i32 {
    var at = -1;
    for e, i in ix.entries { if e.tag == "mp" && name_of(i) == place { at = i; break; } }
    if at < 0 { return not_a_block(place); }
    let center = bounds_xy(at);
    let radius, ok = parse_f32(radius_text);
    if !ok { return not_a_number(radius_text); }
    var seen = dictionary<u32, bool> {};
    for e, i in ix.entries {
        if e.tag != "mp" || !index::has_bounds(e) || !(distance2(bounds_xy(i), center) <= radius + e.bounds.w) { continue; }
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        if !load_res(i, false, sys, gfx) { continue; }
        let r = carve::Res { sys: sys, gfx: gfx };
        var mp = world::MapPlacement { .. };
        if !world::parse_placement(r, mp) { continue; }
        for x in mp.entities {
            if !(distance2(xy(x.position), center) <= radius) { continue; }
            if lods == 1 && !index::is_lod_parent(ml, ix, x) { continue; }
            if lods == 2 && index::is_lod_parent(ml, ix, x) { continue; }
            if seen.insert(x.archetype, true) { out.push(x.archetype); }
        }
    }
    return 0;
}

// Drawable.ExtractMeshes of a lookup model onto `s`: how many meshes, or
// false when its resource cannot be read.
fn models_extract(m: index::ModelRef, s: model::MeshSet&, catalog: const model::TextureCatalog?) -> i64, bool {
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    if !load_res(m.entry, true, sys, gfx) { return 0, false; }
    let r = carve::Res { sys: sys, gfx: gfx };
    return model::extract_meshes(r, s, catalog, if m.has_drawable { m.drawable } else { -1 }), true;
}

fn models_label_text(text: const u8[:], l: models_Label) -> const u8[:] { text[l.at..l.at + l.len] }

struct models_Label { at: i64, len: i64 }

// lod-levels <root> <take>: every 97th single drawable, its LOD collections
// and its vertex count whole against its high LOD alone.
fn cmd_lod_levels(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let take, ok = parse_i32(a[2]);
    if !ok { return not_a_number(a[2]); }
    var n = 0;
    var all_v = 0;
    var lod0_v = 0;
    var k = 0;
    var taken = 0;
    for e, i in ix.entries {
        if taken >= take { break; }
        if e.tag != "dr" || e.child_count != 0 { continue; }
        k++;
        if (k - 1) % 97 != 0 { continue; }
        taken++;
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        if !load_res(i, true, sys, gfx) { print(name_of(i), " InvalidDataException"); continue; }
        let r = carve::Res { sys: sys, gfx: gfx };
        var root = -1;
        for q in 64 { if model::is_drawable(r, q * 16) { root = q * 16; break; } }
        var levels: u8[>..] = [];
        for l in 4 {
            if l > 0 { levels.push(','); }
            if root < 0 { levels.append("-1"); continue; }
            var set = dictionary<i64, bool> {};
            model::geometry_structs(r, root, set, l);
            format(levels, set.count);
        }
        var s = model::MeshSet { .. };
        let every = model::extract_meshes(r, s);
        let va = s.positions.len;
        var only = every;
        var vo = va;
        if root >= 0 {
            only = model::extract_meshes(r, s, null, root);
            vo = s.positions.len - va;
        }
        all_v += va;
        lod0_v += vo;
        n++;
        var line: u8[>..] = [];
        align(line, name_of(i), -40);
        line.append(" root ");
        if root >= 0 { hex(line, root as u64); } else { line.push('-'); }
        format(line, " geoms/lod ", levels, "  all ", every, " meshes ", va, " v   lod0 ", only, " meshes ", vo, " v");
        print(line);
    }
    print(n, " files: all ", n0s(all_v), " vertices, lod0 ", n0s(lod0_v), " vertices");
    return 0;
}

// lod-dict <root> <take>: every 211th drawable dictionary that placed
// models come from, its children's LOD collections and vertex counts.
fn cmd_lod_dict(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    lookup();
    // The entries behind dictionary-child models, in the lookup's insertion order.
    var placed: i64[>..] = [];
    for e, i in ix.entries {
        for c in index::children_of(ix, e) {
            let m = ml.models.get(c.hash);
            if m && m.has_drawable && m.entry == i { placed.push(i); break; }
        }
    }
    let take, ok = parse_i32(a[2]);
    if !ok { return not_a_number(a[2]); }
    var v: i64[4] = [0, 0, 0, 0];
    var has: i64[4] = [0, 0, 0, 0];
    var drawables = 0;
    var taken = 0;
    for i, k in placed {
        if taken >= take { break; }
        if k % 211 != 0 { continue; }
        taken++;
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        if !load_res(i, true, sys, gfx) { print(name_of(i), " InvalidDataException The resource could not be read."); continue; }
        let r = carve::Res { sys: sys, gfx: gfx };
        var bufs: model::GfxBuffer[>..] = [];
        model::find_buffers(r, bufs);
        var geoms: model::Geometry[>..] = [];
        model::find_geometries(r, bufs, geoms);
        var kids: model::DictChild[>..] = [];
        model::drawable_dictionary(r, kids);
        for c in kids {
            drawables++;
            for l in 4 {
                var set = dictionary<i64, bool> {};
                if !model::geometry_structs(r, c.drawable, set, l) { continue; }
                has[l]++;
                for g in geoms {
                    let b = bufs[g.vertex_buffer];
                    if set.contains(g.record_off - 8) && b.has_blob { v[l] += b.blob.vertex_count; }
                }
            }
        }
    }
    var line: u8[>..] = [];
    format(line, drawables, " drawables; with lod0..3: ", has[0], ",", has[1], ",", has[2], ",", has[3], "; vertices lod0..3: ");
    for l in 4 { if l > 0 { line.push(','); } n0(line, v[l]); }
    print(line);
    return 0;
}

// drawable-tree <root> <name or archive@offset>: the pointer arrays that
// lead to each geometry record, up to five levels out.
fn cmd_drawable_tree(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let hit = if position(a[2], '@') >= 0 { find_where(a[2]) } else { find_named(a[2], "dr ft") };
    if hit < 0 { return not_indexed(a[2]); }
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    if !load_res(hit, true, sys, gfx) { return unreadable(hit); }
    let r = carve::Res { sys: sys, gfx: gfx };
    var bufs: model::GfxBuffer[>..] = [];
    model::find_buffers(r, bufs);
    var geoms: model::Geometry[>..] = [];
    model::find_geometries(r, bufs, geoms);
    print(index::display(ix, ix.entries[hit]), ": sys ", sys.len, ", ", geoms.len, " geometries");

    var text: u8[>..] = [];
    var targets = dictionary<i64, models_Label> {};
    for g, k in geoms {
        var back = 0;
        while back <= 0x80 {
            let at = text.len;
            format(text, "G", k, "(", bufs[g.vertex_buffer].bytes / 1024, "KB)-");
            hex(text, back as u64);
            targets.insert(g.record_off - back, models_Label { at: at, len: text.len - at });
            back += 8;
        }
    }
    var next = dictionary<i64, models_Label> {};
    var level = 0;
    while level < 5 && targets.count > 0 {
        var ref_off: i64[>..] = [];
        var ref_label: models_Label[>..] = [];
        var o = 0;
        while o + 8 <= sys.len {
            let t = r.sys_off(r.u64at(o));
            if t >= 0 {
                let l = targets.get(t);
                if l { ref_off.push(o); ref_label.push(l); }
            }
            o += 8;
        }
        print("level ", level, ": ", ref_off.len, " pointers");

        var run_start: i64[>..] = [];
        var run_first: i64[>..] = [];
        var run_count: i64[>..] = [];
        for off, j in ref_off {
            let last = run_start.len - 1;
            if last >= 0 && run_start[last] + 8 * run_count[last] == off { run_count[last]++; continue; }
            run_start.push(off);
            run_first.push(j);
            run_count.push(1);
        }
        next.clear();
        for q in min(run_start.len, 40) {
            let start = run_start[q];
            let count = run_count[q];
            var line: u8[>..] = [];
            line.append("  array @0x");
            hex(line, start as u64);
            format(line, " [", count, "]:");
            for j in min(count, 12) {
                line.push(' ');
                line.append(models_label_text(text, ref_label[run_first[q] + j]));
            }
            print(line);
            let at = text.len;
            text.append("A@0x");
            hex(text, start as u64);
            format(text, "[", count, "]");
            next.insert(start, models_Label { at: at, len: text.len - at });
            var back = 8;
            while back <= 0x40 {
                if !next.contains(start - back) {
                    let bat = text.len;
                    text.append("A@0x");
                    hex(text, start as u64);
                    format(text, "[", count, "]-");
                    hex(text, back as u64);
                    next.insert(start - back, models_Label { at: bat, len: text.len - bat });
                }
                back += 8;
            }
        }
        targets.clear();
        next.each() { key, l => targets.insert(key, l); };
        level++;
    }
    return 0;
}

// dict-show <root> <archive@offset>: a drawable dictionary's children, their
// textures, uv ranges and bounding boxes.
fn cmd_dict_show(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let hit = find_where(a[2]);
    if hit < 0 { return not_indexed(a[2]); }
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    if !load_res(hit, true, sys, gfx) { return unreadable(hit); }
    let r = carve::Res { sys: sys, gfx: gfx };
    var c = model::TextureCatalog { .. };
    model::build_catalog(c, game_root, 128);
    var s = model::MeshSet { .. };
    let whole = model::extract_meshes(r, s, c);
    print(index::display(ix, ix.entries[hit]), ": whole resource ", whole, " meshes, ", n0s(s.positions.len), " vertices");
    var kids: model::DictChild[>..] = [];
    if !model::drawable_dictionary(r, kids) { print("not a drawable dictionary"); return 0; }
    for kid in kids {
        let first = s.meshes.len;
        let count = model::extract_meshes(r, s, c, kid.drawable);
        let big: f32 = 3.4028235e38;
        var lo = float3 { big, big, big };
        var hi = float3 { -big, -big, -big };
        var vertices = 0;
        var textured = 0;
        var head: u8[>..] = [];
        head.append("  0x");
        hex(head, kid.hash, 8);
        head.append(" @0x");
        hex(head, kid.drawable as u64);
        head.append(": ");
        var line: u8[>..] = [];
        line.append(head);
        line.append("shaderGroup 0x");
        let sg = model::shader_group(r, kid.drawable);
        if sg >= 0 { hex(line, sg as u64); }
        line.append(", textures ");
        for &m, j in s.meshes[first..first + count] {
            if j > 0 { line.push(' '); }
            if m.has_texture_hash { hex(line, m.texture_hash, 16); } else { line.append("none"); }
            for p in model::positions_of(s, m) {
                lo = float3 { models_vmin(lo.x, p.x), models_vmin(lo.y, p.y), models_vmin(lo.z, p.z) };
                hi = float3 { models_vmax(hi.x, p.x), models_vmax(hi.y, p.y), models_vmax(hi.z, p.z) };
            }
            vertices += m.vertex_count;
            if m.texture >= 0 { textured++; }
        }
        print(line);
        for &m in s.meshes[first..first + count] {
            for k in m.uv_slots.len {
                let uv = model::uv_of(s, m, k);
                print("    uv slot ", m.uv_slots[k], ": u ", fs(models_min(uv, 0), 3), "..", fs(models_max(uv, 0), 3),
                      "  v ", fs(models_min(uv, 1), 3), "..", fs(models_max(uv, 1), 3));
            }
        }
        print(head, count, " meshes (", textured, " textured), ", n0s(vertices), " vertices, box ",
              fs(lo.x, 1), ",", fs(lo.y, 1), ",", fs(lo.z, 1), " .. ", fs(hi.x, 1), ",", fs(hi.y, 1), ",", fs(hi.z, 1));
    }
    return 0;
}

// lod-uvs <root> <place> <radius>: how the uv sets of nearby LOD models span
// their textures.
fn cmd_lod_uvs(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    lookup();
    var archetypes: u32[>..] = [];
    let bad = models_area(a[2], a[3], 1, archetypes);
    if bad != 0 { return bad; }
    var stats = Tally { .. };
    for h in archetypes {
        let m = ml.models.get(h);
        if !m { continue; }
        var s = model::MeshSet { .. };
        let n, ok = models_extract(m, s, null);
        if !ok { continue; }
        var name: u8[>..] = [];
        index::model_ref_name(name, ix, m);
        for &mesh in s.meshes {
            var key: u8[>..] = [];
            var shape: u8[>..] = [];
            for k in mesh.uv_slots.len {
                if k > 0 { key.push(' '); shape.push(' '); }
                let uv = model::uv_of(s, mesh, k);
                let slot = mesh.uv_slots[k];
                let du = models_max(uv, 0) - models_min(uv, 0);
                format(key, "s", slot, ":", fs(du, 2), "x", fs(models_max(uv, 1) - models_min(uv, 1), 2));
                format(shape, "s", slot, ":", if du > 0.9 { "full" } else { "part" });
            }
            add(stats, shape);
            sample(stats, shape, str(name, ": ", key));
        }
    }
    print(archetypes.len, " LOD archetypes");
    for k in by_value_desc(stats) {
        let row = stats.keys[k];
        var line: u8[>..] = [];
        line.append("  ");
        align(line, str(row.value), 5);
        line.append(" meshes  ");
        align(line, key_text(stats, row), -30);
        line.append(" e.g. ");
        line.append(sample_text(stats, row));
        print(line);
    }
    return 0;
}

// blob-dump <root> <name>: the biggest model of that name, its buffers and
// each vertex blob's header.
fn cmd_blob_dump(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    var hit = -1;
    for e, i in ix.entries {
        if e.tag.len == 0 || !contains_word("dr ft", e.tag) || name_of(i) != a[2] { continue; }
        if hit < 0 || e.size > ix.entries[hit].size { hit = i; }
    }
    if hit < 0 { return not_indexed(a[2]); }
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    if !load_res(hit, true, sys, gfx) { return unreadable(hit); }
    let r = carve::Res { sys: sys, gfx: gfx };
    print("sys ", sys.len, " gfx ", gfx.len);
    var bufs: model::GfxBuffer[>..] = [];
    model::find_buffers(r, bufs);
    for b in bufs {
        var line: u8[>..] = [];
        line.append("  buf struct 0x");
        hex(line, b.struct_off as u64);
        line.append(" gfx 0x");
        hex(line, b.gfx_off as u64);
        format(line, " bytes ", b.bytes, " kind 0x");
        hex(line, b.kind_hint);
        line.append(" blob ");
        line.append(if b.has_blob { "yes" } else { "-" });
        print(line);
    }
    for b in bufs {
        if !b.has_blob { continue; }
        let h = b.blob;
        let blob = model::buffer_span(gfx, b);
        // VertexCount was null when no section bounded the positions.
        let p0: u32 = if h.float_positions { 0x60 } else { 0x80 };
        var bounded = false;
        for x in h.sections { if x.offset > p0 && x.offset <= blob.len { bounded = true; } }
        var line: u8[>..] = [];
        line.append("gfx 0x");
        hex(line, b.gfx_off as u64);
        format(line, " bytes ", b.bytes, " magic 0x");
        hex(line, bytes::u32le(blob, 0));
        format(line, " float ", net_bool(h.float_positions), " vcount ");
        if bounded { format(line, h.vertex_count); }
        print(line);
        line.clear();
        line.append("  sections ");
        for x, j in h.sections {
            if j > 0 { line.push(' '); }
            format(line, "s", x.slot, "@0x");
            hex(line, x.offset);
            line.append(":f");
            hex(line, x.format, 2);
        }
        print(line);
        line.clear();
        let base: f32[3] = [h.position_base.x, h.position_base.y, h.position_base.z];
        let step: f32[3] = [h.position_step.x, h.position_step.y, h.position_step.z];
        line.append("  base ");
        for f, k in base { if k > 0 { line.push(','); } fixed(line, f, 4); }
        line.append(" step ");
        for f, k in step { if k > 0 { line.push(','); } models_e3(line, f); }
        print(line);
        line.clear();
        line.append("  head ");
        hex_bytes(line, blob[..0x80]);
        print(line);
        if blob.len < 0xa0 {
            // The C# Slice(0x60, 0x40) threw here.
            var msg = display_of(hit);
            msg.append(": the vertex blob at gfx 0x");
            hex(msg, b.gfx_off as u64);
            format(msg, " is ", blob.len, " bytes, too short to show its first positions.");
            return fail(msg);
        }
        line.clear();
        line.append("  pos0 ");
        hex_bytes(line, blob[0x60..0xa0]);
        print(line);
    }
    return 0;
}

// mesh-info <root> <name>: the first twelve meshes, their uv ranges and
// vertex colour ranges.
fn cmd_mesh_info(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let hit = find_named(a[2], "dr ft");
    if hit < 0 { return not_indexed(a[2]); }
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    if !load_res(hit, true, sys, gfx) { return unreadable(hit); }
    let r = carve::Res { sys: sys, gfx: gfx };
    var s = model::MeshSet { .. };
    model::extract_meshes(r, s, null);
    for &m in s.meshes[..min(s.meshes.len, 12)] {
        var line: u8[>..] = [];
        align(line, pass_name(m.pass), -7);
        line.push(' ');
        align(line, str(m.vertex_count), 6);
        line.append(" v  tex ");
        if m.has_texture_hash { hex(line, m.texture_hash, 16); } else { line.append("none"); }
        line.append("  ");
        for k in m.uv_slots.len {
            if k > 0 { line.push(' '); }
            let uv = model::uv_of(s, m, k);
            format(line, "s", m.uv_slots[k], "[", fs(models_min(uv, 0), 2), "..", fs(models_max(uv, 0), 2), ",",
                   fs(models_min(uv, 1), 2), "..", fs(models_max(uv, 1), 2), "]");
        }
        line.append("  ");
        let cs = model::colors_of(s, m);
        if cs.len > 0 {
            format(line, cs.len / 4, " colors, rgba ranges");
            for k in 4 {
                var lo: u8 = 255;
                var hi: u8 = 0;
                var i = k;
                while i < cs.len { lo = min(lo, cs[i]); hi = max(hi, cs[i]); i += 4; }
                format(line, " ", lo, "-", hi);
            }
        } else {
            line.append("no colors");
        }
        print(line);
    }
    return 0;
}

// bad-geom <root> <place> <radius>: meshes of nearby models with vertices
// far outside twice the archetype's radius.
fn cmd_bad_geom(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    lookup();
    var archetypes: u32[>..] = [];
    let bad = models_area(a[2], a[3], 0, archetypes);
    if bad != 0 { return bad; }
    var checked = 0;
    var bad = 0;
    var text: u8[>..] = [];
    var rows: models_Label[>..] = [];
    for h in archetypes {
        let m = ml.models.get(h);
        if !m { continue; }
        let radius, has_radius = index::model_radius(ml, h);
        if !has_radius { continue; }
        var s = model::MeshSet { .. };
        let n, ok = models_extract(m, s, null);
        if !ok { continue; }
        checked++;
        var name: u8[>..] = [];
        index::model_ref_name(name, ix, m);
        for &mesh, k in s.meshes {
            var far: f32 = 0.0;
            var outside = 0;
            for p in model::positions_of(s, mesh) {
                let len = sqrt(p.x * p.x + p.y * p.y + p.z * p.z);
                far = model::fmax(far, len);
                if len > radius * 2.0 + 5.0 { outside++; }
            }
            if outside == 0 { continue; }
            bad++;
            let at = text.len;
            format(text, name, " mesh ", k, "/", n, ": ", outside, "/", mesh.vertex_count, " vertices beyond 2x radius ",
                   fs(radius, 1), " (max ", fs(far, 1), ") pass ", pass_name(mesh.pass), " uv slots ");
            for j in mesh.uv_slots.len { if j > 0 { text.push(','); } format(text, mesh.uv_slots[j]); }
            rows.push(models_Label { at: at, len: text.len - at });
        }
    }
    print(checked, " models checked, ", bad, " bad meshes");
    // shortcut: ordinal order, where the C# OrderBy compared by culture.
    stable_sort(rows) { x, y => compare(models_label_text(text, x), models_label_text(text, y)) < 0 };
    for row in rows[..min(rows.len, 40)] { print("  ", models_label_text(text, row)); }
    return 0;
}

// shader-survey <root> <place> <radius>: shaders whose meshes fell back to an
// sRGB texture or are terrain, by vertex count.
fn cmd_shader_survey(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    lookup();
    var archetypes: u32[>..] = [];
    let bad = models_area(a[2], a[3], 2, archetypes);
    if bad != 0 { return bad; }
    var c = model::TextureCatalog { .. };
    model::build_catalog(c, game_root, 64);
    var stats = Tally { .. };         // key "<shader x8> <kind>", value meshes
    var verts: i64[>..] = [];
    for h in archetypes {
        let m = ml.models.get(h);
        if !m { continue; }
        var s = model::MeshSet { .. };
        let n, ok = models_extract(m, s, c);
        if !ok { continue; }
        var name: u8[>..] = [];
        index::model_ref_name(name, ix, m);
        for &mesh in s.meshes {
            var key: u8[>..] = [];
            hex(key, mesh.shader, 8);
            key.push(' ');
            key.append(if mesh.has_terrain { "terrain" } else if mesh.has_terrain_material { "terrain-undecoded" }
                       else if mesh.texture_fallback { "srgb-fallback" } else if mesh.texture >= 0 { "diffuse" } else { "untextured" });
            let cs = model::colors_of(s, mesh);
            var red: bool[256] = [false; 256];
            var distinct = 0;
            var i = 0;
            while i < cs.len { if !red[cs[i]] { red[cs[i]] = true; distinct++; } i += 4; }
            if distinct > 4 { key.append(" +vcolor"); }
            let row = key_row(stats, key);
            if row == verts.len { verts.push(0); }
            stats.keys[row].value += 1;
            verts[row] += mesh.vertex_count;
            sample(stats, key, name);
        }
    }
    var order: i64[>..] = [];
    for row, k in stats.keys {
        let kind = key_text(stats, row)[9..];
        if starts_with(kind, "srgb") || starts_with(kind, "terrain") { order.push(k); }
    }
    stable_sort(order) { x, y => verts[x] > verts[y] };
    for k in order[..min(order.len, 25)] {
        let row = stats.keys[k];
        let key = key_text(stats, row);
        var line: u8[>..] = [];
        format(line, "  shader 0x", key[..8], " ");
        align(line, key[9..], -26);
        line.push(' ');
        align(line, str(row.value), 6);
        line.append(" meshes ");
        align(line, n0s(verts[k]), 10);
        line.append(" verts  e.g. ");
        line.append(sample_text(stats, row));
        print(line);
    }
    return 0;
}

// decal-survey <root> <place> <radius>: decal and alpha meshes of nearby
// models by vertex alpha, texture alpha, cutout and terrain.
fn cmd_decal_survey(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    lookup();
    var archetypes: u32[>..] = [];
    let bad = models_area(a[2], a[3], 2, archetypes);
    if bad != 0 { return bad; }
    var c = model::TextureCatalog { .. };
    model::build_catalog(c, game_root, 32);
    var stats = Tally { .. };
    for h in archetypes {
        let m = ml.models.get(h);
        if !m { continue; }
        var s = model::MeshSet { .. };
        let n, ok = models_extract(m, s, c);
        if !ok { continue; }
        var name: u8[>..] = [];
        index::model_ref_name(name, ix, m);
        for &mesh in s.meshes {
            if mesh.pass != model::MaterialPass.Decal && mesh.pass != model::MaterialPass.Alpha { continue; }
            var key: u8[>..] = [];
            format(key, pass_name(mesh.pass), " ");
            let cs = model::colors_of(s, mesh);
            if cs.len > 0 {
                var lo: u8 = 255;
                var hi: u8 = 0;
                var i = 3;
                while i < cs.len { lo = min(lo, cs[i]); hi = max(hi, cs[i]); i += 4; }
                format(key, "vtxA ", lo, "-", hi);
            } else {
                key.append("no vtx colors");
            }
            var tex_alpha = false;
            if mesh.texture >= 0 {
                let t = s.textures[mesh.texture];
                let px = model::rgba_of(s, t);
                for i in (t.width as i64) * t.height { if 4 * i + 3 < px.len && px[4 * i + 3] < 250 { tex_alpha = true; break; } }
            }
            format(key, " texAlpha=", net_bool(tex_alpha), " cutout=", net_bool(mesh.texture_cutout), " terrain=", net_bool(mesh.has_terrain));
            add(stats, key);
            sample(stats, key, name);
        }
    }
    let order = by_value_desc(stats);
    for k in order[..min(order.len, 20)] {
        let row = stats.keys[k];
        var line: u8[>..] = [];
        line.append("  ");
        align(line, str(row.value), 6);
        line.append("  ");
        align(line, key_text(stats, row), -60);
        line.append(" e.g. ");
        line.append(sample_text(stats, row));
        print(line);
    }
    return 0;
}

// The optional [maxMb] [startMb] of drawables and carve (ulong.TryParse, in MB).
fn models_mb(a: const u8[:][:], k: i64) -> u64, bool {
    if a.len <= k { return 0, false; }
    let v, ok = parse_uint(trim(a[k]));
    return v * (1 << 20), ok;
}

// Rpf9Carver.ScanArchive with the C#'s progress line on stderr.
fn models_scan(path: const u8[:], a: const u8[:][:], entries: carve::Entry[>..]&, table: carve::ZStream[>..]&) {
    let max, has_max = models_mb(a, 2);
    let start, has_start = models_mb(a, 3);
    // maxBytes 0 scanned nothing in the C#; here 0 means the whole archive.
    if has_max && max == 0 { return; }
    carve::scan_archive(path, entries, table, start, max) { done, total =>
        var s: u8[>..] = [];
        s.append("\rScanning... ");
        fixed(s, 100.0 * done / total, 0);
        s.append("%   ");
        write_stderr(s);
    };
}

// drawables <archive> [maxMb] [startMb]: the .#dr/.#ft resources of an
// archive and how many decode to geometry.
fn cmd_drawables(a: const u8[:][:]) -> i32 {
    let path = a[1];
    if !file_exists(path) { write_stderr(str("File not found: ", path, "\n")); return 1; }
    write_stderr("Scanning... ");
    var entries: carve::Entry[>..] = [];
    var table: carve::ZStream[>..] = [];
    models_scan(path, a, entries, table);
    write_stderr("\rScanned.            \n");

    var tagged = 0;
    var drawables = 0;
    var total_geom = 0;
    var total_verts = 0;
    var text: u8[>..] = [];
    var samples: models_Label[>..] = [];
    for e in entries {
        if e.kind != carve::Kind.Resource && e.kind != carve::Kind.RageObj { continue; }
        if e.count <= 0 || e.first < 0 || e.first + e.count > table.len { continue; }
        let streams = table[e.first..e.first + e.count];
        var sys_only: u8[>..] = [];
        var none: u8[>..] = [];
        if !carve::load(path, streams, sys_only, none, false) { continue; }
        let nm, tg = carve::find_resource_name(sys_only);
        if nm.len == 0 || (tg != "dr" && tg != "ft") { continue; }
        tagged++;

        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        if !carve::load(path, streams, sys, gfx, true) { continue; }
        let r = carve::Res { sys: sys, gfx: gfx };
        var bufs: model::GfxBuffer[>..] = [];
        model::find_buffers(r, bufs);
        var geoms: model::Geometry[>..] = [];
        model::find_geometries(r, bufs, geoms);
        if geoms.len == 0 { continue; }
        drawables++;
        total_geom += geoms.len;
        var verts = 0;
        for g in geoms { let b = bufs[g.vertex_buffer]; if b.has_blob { verts += b.blob.vertex_count; } }
        total_verts += verts;
        if samples.len < 15 {
            let at = text.len;
            format(text, models_archive_id(path), "@");
            hex(text, e.offset);
            format(text, "  ", nm, ".#", tg, "  ", geoms.len, " geom, ", verts, " verts");
            samples.push(models_Label { at: at, len: text.len - at });
        }
    }
    print("\n.#dr/.#ft resources: ", tagged, "   decodable drawables: ", drawables, "  (", total_geom, " geometries, ", n0s(total_verts), " vertices)");
    for row in samples { print("  ", models_label_text(text, row)); }
    return 0;
}

// carve <archive> [maxMb] [startMb]: what the carver finds in an archive, by
// kind and by resource type id.
fn cmd_carve(a: const u8[:][:]) -> i32 {
    let path = a[1];
    if !file_exists(path) { write_stderr(str("File not found: ", path, "\n")); return 1; }
    write_stderr("Scanning... ");
    let t0 = clock();
    var entries: carve::Entry[>..] = [];
    var table: carve::ZStream[>..] = [];
    models_scan(path, a, entries, table);
    write_stderr(str("\rScanned in ", fs(elapsed(t0), 1), "s         \n"));

    var kinds: carve::Kind[>..] = [];
    var counts: i64[>..] = [];
    var mbs: f64[>..] = [];
    var subs = Tally { .. };
    for e in entries {
        var k = position(kinds, e.kind);
        if k < 0 { k = kinds.len; kinds.push(e.kind); counts.push(0); mbs.push(0.0); }
        counts[k]++;
        mbs[k] += e.usize;
        if e.kind == carve::Kind.Resource { add(subs, e.sub[..]); }
    }
    var order: i64[>..] = [];
    for k in kinds.len { order.push(k); }
    stable_sort(order) { x, y => counts[x] > counts[y] };
    print("\n", entries.len, " entries:");
    for k in order {
        var line: u8[>..] = [];
        line.append("  ");
        align(line, kind_name(kinds[k]), -10);
        line.push(' ');
        align(line, str(counts[k]), 7);
        line.append("  ");
        align(line, fs(mbs[k] / 1048576.0, 1), 10);
        line.append(" MB");
        print(line);
    }
    print("\nResource sub-types (type id):");
    for k in by_value_desc(subs) {
        let row = subs.keys[k];
        var line: u8[>..] = [];
        line.append("  r");
        align(line, key_text(subs, row), -6);
        format(line, " ", row.value);
        print(line);
    }
    return 0;
}
