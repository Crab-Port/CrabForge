// Probes of LOD links between map blocks and of what blocks place where:
// tier-diff, lod-links 1 to 4, block-parents, near-entities, placement,
// world-survey, interior-link and lod-float.

import std;
import os;
import math;
import vec;
import binary;
import dictionary;
import core.bytes;
import core.carve.resource;
import core.hashing.joaat;
import core.index.game_index;
import core.index.model_lookup;
import core.world.ordinal;
import core.world.map_placement;
import core.model.mesh;
import core.model.drawable;
import core.model.gltf_export;
import tools.probe.common;
namespace probe;

// ---- shared by the commands of this file ----

fn links_lower(s: const u8[:]) -> u8[>..] { var t: u8[>..] = []; t.append(s); to_lower(t); return t; }

// Environment.GetEnvironmentVariable(name) == want.
fn links_env_is(name: const u8[:], want: const u8[:]) -> bool {
    var v: u8[>..] = [];
    return env(name, v) && v == want;
}

// int.TryParse(Environment.GetEnvironmentVariable(name), out n) ? n : fallback.
fn links_env_int(name: const u8[:], fallback: i64) -> i64 {
    var v: u8[>..] = [];
    if !env(name, v) { return fallback; }
    let n, ok = parse_i32(v);
    return if ok { n } else { fallback };
}

// e.Tag == "mp" && e.HasBounds && Vector2.Distance(bounds, p) <= radius + bounds.W.
fn links_near_block(i: i64, p: float2, radius: f32) -> bool {
    let e = ix.entries[i];
    return e.tag == "mp" && index::has_bounds(e) && distance2(bounds_xy(i), p) <= radius + e.bounds.w;
}

// MapPlacement.Parse(RageResource.Load(..., withGfx: false)) into a fresh `mp`.
fn links_parse(i: i64, mp: world::MapPlacement&) -> bool {
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    if !load_res(i, false, sys, gfx) { return false; }
    return world::parse_placement(carve::Res { sys: sys, gfx: gfx }, mp);
}

// (X:F0,Y:F0,Z:F0) and the like: a position's coordinates, `d` decimals each.
fn links_xyz(out: u8[>..]&, p: float3, d: i64, sep: const u8[:]) {
    fixed(out, p.x, d);
    out.append(sep);
    fixed(out, p.y, d);
    out.append(sep);
    fixed(out, p.z, d);
}

// ---- near-entities ----

fn cmd_near_entities(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    lookup();
    let x, x_ok = parse_f32(a[2]);
    if !x_ok { return not_a_number(a[2]); }
    let y, y_ok = parse_f32(a[3]);
    if !y_ok { return not_a_number(a[3]); }
    let radius, r_ok = parse_f32(a[4]);
    if !r_ok { return not_a_number(a[4]); }
    let p = float2 { x, y };
    for i in ix.entries.len {
        if !links_near_block(i, p, radius) { continue; }
        var mp = world::MapPlacement { .. };
        if !links_parse(i, mp) { continue; }
        for e in mp.entities {
            if distance2(p, xy(e.position)) > radius { continue; }
            var nm: u8[>..] = [];
            let named = model_name(e.archetype, nm);
            if !named { nm.append("0x"); hex(nm, e.archetype, 8); }
            let old_lod = e.child_lod_distance > 0.0 || named && index::is_lod_name(nm);
            var line: u8[>..] = [];
            align(line, name_of(i), -34);
            line.push(' ');
            align(line, nm, -50);
            line.append(" (");
            links_xyz(line, e.position, 0, ",");
            line.append(") level ");
            align(line, level_name(e.level), -8);
            line.append(" oldLod ");
            align(line, net_bool(old_lod), -5);
            line.append(" newLod ");
            align(line, net_bool(index::is_lod_parent(ml, ix, e)), -5);
            line.append(" lod ");
            netf(line, e.lod_distance);
            line.append(" child ");
            netf(line, e.child_lod_distance);
            line.append(" r ");
            let rad, has_rad = index::model_radius(ml, e.archetype);
            if has_rad { netf(line, rad); }
            print(line);
        }
    }
    return 0;
}

// ---- tier-diff ----

// The tier the old name/distance heuristic gave an entity.
fn links_old_tier(e: world::MapEntity) -> const u8[:] {
    var name: u8[>..] = [];
    let named = model_name(e.archetype, name);
    if !(e.child_lod_distance > 0.0 || named && index::is_lod_name(name)) { return "HD"; }
    let lod = index::lod_distance(ml, e);
    if lod <= 0.0 && named {
        let lo = links_lower(name);
        if find(lo, "slod3") >= 0 || find(lo, "slod4") >= 0 { return "SLOD3"; }
        if find(lo, "slod2") >= 0 { return "SLOD2"; }
        if find(lo, "slod") >= 0 { return "SLOD1"; }
        return "LOD";
    }
    return if lod <= 750.0 { "LOD" } else if lod <= 1600.0 { "SLOD1" } else if lod <= 3200.0 { "SLOD2" } else { "SLOD3" };
}

// The tier the entity's own LOD level gives it.
fn links_new_tier(e: world::MapEntity) -> const u8[:] {
    match e.level { Lod => "LOD", Slod1 => "SLOD1", Slod2 => "SLOD2", Slod3, Slod4 => "SLOD3", Unknown => "unknown", _ => "HD" }
}

// A parsed block kept for later: its entities and parent block names are
// runs of the caller's flat arrays.
struct LinksPlaced { entry: i64, name: u64, first_ent: i64, ent_count: i64, first_parent: i64, parent_count: i64 }

fn cmd_tier_diff(a: const u8[:][:]) -> i32 {
    let has_near = a.len >= 5;
    var near = float2_0;
    var near_radius: f32 = 0.0;
    if has_near {
        let x, x_ok = parse_f32(a[2]);
        if !x_ok { return not_a_number(a[2]); }
        let y, y_ok = parse_f32(a[3]);
        if !y_ok { return not_a_number(a[3]); }
        let r, r_ok = parse_f32(a[4]);
        if !r_ok { return not_a_number(a[4]); }
        near = float2 { x, y };
        near_radius = r;
    }
    load_index(a[1]);
    lookup();

    var diff = Tally { .. };
    var levels: i64[8] = [0; 8];
    var placed: LinksPlaced[>..] = [];
    var ents: world::MapEntity[>..] = [];
    var parents: u64[>..] = [];
    var changed = 0;
    for i in ix.entries.len {
        if !is_block(i) { continue; }
        var mp = world::MapPlacement { .. };
        if !links_parse(i, mp) { continue; }
        placed.push(LinksPlaced { entry: i, name: mp.name, first_ent: ents.len, ent_count: mp.entities.len,
                                  first_parent: parents.len, parent_count: mp.parent_blocks.len });
        ents.append(mp.entities);
        parents.append(mp.parent_blocks);
        for e in mp.entities {
            levels[world::ord(e.level)] += 1;
            let o = links_old_tier(e);
            let n = links_new_tier(e);
            var key: u8[>..] = [];
            align(key, o, -5);
            key.append(" -> ");
            key.append(n);
            add(diff, key);
            if o == n { continue; }
            changed++;
            if has_near && distance2(near, xy(e.position)) <= near_radius {
                var line: u8[>..] = [];
                format(line, "near: ", name_of(i), " ");
                model_or_hex(line, e.archetype, "");
                line.append(" pos (");
                links_xyz(line, e.position, 0, ",");
                format(line, ") ", o, " -> ", n, " level ", level_name(e.level), " lodDist ");
                netf(line, e.lod_distance);
                line.append(" child ");
                netf(line, e.child_lod_distance);
                line.append(" parent 0x");
                hex(line, e.parent as! u32, 8);
                print(line);
            }
            var text: u8[>..] = [];
            model_or_hex(text, e.archetype, "");
            text.append(" lodDist ");
            netf(text, e.lod_distance);
            text.append(" child ");
            netf(text, e.child_lod_distance);
            sample(diff, key, text);
        }
    }

    var total = 0;
    for k in diff.keys { total += k.value; }
    var line: u8[>..] = [];
    format(line, n0s(total), " entities, ", n0s(changed), " change tier (");
    fixed(line, 100.0 * changed / total, 2);
    line.append("%)");
    print(line);
    line.clear();
    line.append("levels: ");
    var first = true;
    for c, l in levels {
        if c == 0 { continue; }
        if !first { line.push(' '); }
        first = false;
        let level, ok = world::from_ord<world::LodLevel>(l as u8);
        format(line, level_name(level), ":", n0s(c));
    }
    print(line);
    for k in by_value_desc(diff) {
        let row = diff.keys[k];
        line.clear();
        line.append("  ");
        align(line, key_text(diff, row), -20);
        line.push(' ');
        align(line, n0s(row.value), 10);
        line.append("   ");
        line.append(sample_text(diff, row));
        print(line);
    }

    var by_name = dictionary<u64, i64> {};
    for p, k in placed { if p.name != 0 && !by_name.contains(p.name) { by_name.insert(p.name, k); } }
    var with_link = 0;
    var resolved = 0;
    var multi_with = 0;
    var multi_resolved = 0;
    var single = 0;
    var single_resolved = 0;
    var lod_ents = 0;
    var hd_ents = 0;
    var hd_linked = 0;
    for p in placed {
        var blocks: const world::MapEntity[:][>..] = [];
        for n in parents[p.first_parent..p.first_parent + p.parent_count] {
            let b = by_name.get(n);
            if b {
                let q = placed[b];
                blocks.push(ents[q.first_ent..q.first_ent + q.ent_count]);
            } else {
                blocks.push(ents[0..0]);
            }
        }
        for e in ents[p.first_ent..p.first_ent + p.ent_count] {
            let ord = world::ord(e.level);
            if ord >= 1 && ord <= 4 { lod_ents++; }
            if e.level == world::LodLevel.Hd { hd_ents++; if world::lod_parent_index(e) >= 0 { hd_linked++; } }
            if world::lod_parent_index(e) < 0 { continue; }
            with_link++;
            let bi, ei, ok = world::resolve_lod_parent(e, blocks);
            if ok { resolved++; }
            if p.parent_count > 1 { multi_with++; if ok { multi_resolved++; } } else { single++; if ok { single_resolved++; } }
        }
    }
    line.clear();
    format(line, "LOD parent links: ", n0s(with_link), ", resolved ", n0s(resolved), " (");
    fixed(line, 100.0 * resolved / max(1, with_link), 2);
    format(line, "%); single-parent blocks ", n0s(single_resolved), "/", n0s(single),
           "; multi-parent blocks ", n0s(multi_resolved), "/", n0s(multi_with));
    print(line);
    print("HD (level 0) entities ", n0s(hd_ents), ", with a LOD parent link ", n0s(hd_linked), "; LOD..SLOD3 entities ", n0s(lod_ents));
    return 0;
}

// ---- lod-links 1 to 4: the PSO fields read raw ----

// One block with an entity table. Lists are runs of LinksScan's arrays.
struct LinksBlock {
    entry: i64,
    has_block: bool,            // field 0xd3593fa6
    block_size: i64,
    name64: u64,                // its u64 at +0x10
    name32: u32,                // its u32 at +0x08
    own: u64,                   // the first u64 of field 0x4f, when it holds one
    first_parent: i64,          // the u64s of field 0x4f
    parent_count: i64,
    first_parent32: i64,        // the u32s of field 0x4a
    parent32_count: i64,
    first_child: i64,           // the block field's non-zero u64s other than `own`
    child_count: i64,
    first_ent: i64,
    ent_count: i64,
}

// One 144-byte entity record's link-related values.
struct LinksEnt { pos: float3, arch: u32, link: u32, lo: i64, hi: i64, level: i64, lod: f32, child_lod: f32 }

root struct LinksScan {
    blocks: LinksBlock[>..] = [],
    ents: LinksEnt[>..] = [],
    parents: u64[>..] = [],
    parents32: u32[>..] = [],
    children: u64[>..] = [],
}

fn links_ents(s: const LinksScan&, b: LinksBlock) -> const LinksEnt[:] { s.ents[b.first_ent..b.first_ent + b.ent_count] }
fn links_parents(s: const LinksScan&, b: LinksBlock) -> const u64[:] { s.parents[b.first_parent..b.first_parent + b.parent_count] }
fn links_parents32(s: const LinksScan&, b: LinksBlock) -> const u32[:] { s.parents32[b.first_parent32..b.first_parent32 + b.parent32_count] }
fn links_children(s: const LinksScan&, b: LinksBlock) -> const u64[:] { s.children[b.first_child..b.first_child + b.child_count] }

// Every mp/it block with an entity table, in index order, as all four
// lod-links probes read them; blocks that fail to load are skipped.
fn links_scan(s: LinksScan&) {
    for i in ix.entries.len {
        if !is_block(i) { continue; }
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        if !load_res(i, false, sys, gfx) { continue; }
        let r = carve::Res { sys: sys, gfx: gfx };
        var fields: FieldRow[>..] = [];
        if !read_fields(r, fields) { continue; }
        let ent, has_ent = field_of(fields, world::ENTITIES_FIELD);
        if !has_ent { continue; }
        var b = LinksBlock { entry: i, first_parent: s.parents.len, first_parent32: s.parents32.len,
                             first_child: s.children.len, first_ent: s.ents.len, .. };
        let c, has_c = field_of(fields, world::BLOCK_FIELD);
        if has_c {
            b.has_block = true;
            b.block_size = c.size;
            b.name64 = r.u64at(c.offset + 0x10);
            b.name32 = r.u32at(c.offset + 0x08);
        }
        let pf, has_pf = field_of(fields, world::PARENT_BLOCKS_FIELD);
        if has_pf {
            for k in pf.size / 8 { s.parents.push(r.u64at(pf.offset + 8 * k)); }
            if pf.size >= 8 { b.own = r.u64at(pf.offset); }
        }
        let p4, has_p4 = field_of(fields, 0x4a);
        if has_p4 { for k in p4.size / 4 { s.parents32.push(r.u32at(p4.offset + 4 * k)); } }
        if has_c {
            var q = c.offset;
            while q + 8 <= c.offset + c.size {
                let u = r.u64at(q);
                if u != 0 && u != b.own { s.children.push(u); }
                q += 8;
            }
        }
        for k in ent.size / 144 {
            let b0 = ent.offset + k * 144;
            s.ents.push(LinksEnt {
                pos: float3 { r.f32at(b0 + 0x38), r.f32at(b0 + 0x3c), r.f32at(b0 + 0x40) },
                arch: r.u32at(b0 + 0x44),
                link: r.u32at(b0 + 0x5c),
                lo: r.u16at(b0 + 0x5c),
                hi: r.u16at(b0 + 0x5e),
                level: bytes::u8at(r.sys, b0 + 0x7e),
                lod: r.f32at(b0 + 0x60),
                child_lod: r.f32at(b0 + 0x64),
            });
        }
        b.parent_count = s.parents.len - b.first_parent;
        b.parent32_count = s.parents32.len - b.first_parent32;
        b.child_count = s.children.len - b.first_child;
        b.ent_count = s.ents.len - b.first_ent;
        s.blocks.push(b);
    }
}

// (lookup.Radius(arch) ?? 50f) * 1.5f + 30f.
fn links_reach(arch: u32) -> f32 {
    let r, has = index::model_radius(ml, arch);
    return (if has { r } else { 50.0 }) * 1.5 + 30.0;
}

fn links_dist(a: LinksEnt, b: LinksEnt) -> f32 { distance2(xy(a.pos), xy(b.pos)) }

fn cmd_lod_links(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    lookup();
    var s = LinksScan { .. };
    links_scan(s);
    let n = s.blocks.len;

    // Blocks by own id, in order: the head of each id's chain and each block's next.
    var own_head = dictionary<u64, i64> {};
    var own_tail = dictionary<u64, i64> {};
    var own_next: i64[>..] = [];
    own_next.resize(n, -1);
    for b, k in s.blocks {
        if b.own == 0 { continue; }
        let tail = own_tail.get(b.own);
        if tail { own_next[tail] = k; } else { own_head.insert(b.own, k); }
        own_tail.insert(b.own, k);
    }
    var parent_of: i64[>..] = [];
    parent_of.resize(n, -1);
    var ambiguous = 0;
    let reverse = links_env_is("RAGEFORGE_REVERSE", "1");
    for b, k in s.blocks {
        for child_id in links_children(s, b) {
            let head = own_head.get(child_id);
            if !head { continue; }
            var kid = head;
            if own_next[kid] >= 0 { ambiguous++; }
            if reverse {
                parent_of[k] = kid;
            } else {
                while kid >= 0 {
                    if parent_of[kid] < 0 { parent_of[kid] = k; }
                    kid = own_next[kid];
                }
            }
        }
    }
    var with_parent = 0;
    for p in parent_of { if p >= 0 { with_parent++; } }
    print(n, " blocks parsed, ", own_head.count, " distinct own ids, ", with_parent, " blocks with a parent block, ", ambiguous, " ambiguous child ids");

    var with_index = 0;
    var linked = 0;
    var close = 0;
    var far = 0;
    var out_of_range = 0;
    var no_parent_block = 0;
    var none = 0;
    var far_samples: u8[][>..] = [];
    var far_count = 0;
    for b, k in s.blocks {
        for e in links_ents(s, b) {
            if e.lo == 0xffff { none++; continue; }
            with_index++;
            let pb = parent_of[k];
            if pb < 0 { no_parent_block++; continue; }
            let pv = links_ents(s, s.blocks[pb]);
            if e.lo >= pv.len { out_of_range++; continue; }
            linked++;
            let pe = pv[e.lo];
            let reach = links_reach(pe.arch);
            let d = links_dist(e, pe);
            if d <= reach { close++; continue; }
            far++;
            if far_count < 8 {
                far_count++;
                var t: u8[>..] = [];
                format(t, name_of(b.entry), "->", name_of(s.blocks[pb].entry), " d ");
                fixed(t, d, 0);
                t.append(" reach ");
                fixed(t, reach, 0);
                far_samples.push(copy(t));
            }
        }
    }
    print("entities with parent index: ", n0s(with_index), "; no parent block ", n0s(no_parent_block), "; index out of range ",
          n0s(out_of_range), "; linked ", n0s(linked), ": close ", n0s(close), ", far ", n0s(far));
    for x in far_samples { print("  far: ", x); }
    print("entities with 0xffff (no parent): ", n0s(none));
    return 0;
}

fn cmd_lod_links2(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    lookup();
    var s = LinksScan { .. };
    links_scan(s);
    var by_name = dictionary<u64, i64> {};
    var dup_names = 0;
    for b, k in s.blocks {
        let name = if b.has_block && b.block_size >= 24 { b.name64 } else { 0 };
        if name == 0 { continue; }
        if by_name.contains(name) { dup_names++; } else { by_name.insert(name, k); }
    }

    let concat = links_env_is("RAGEFORGE_CONCAT", "1");
    var linked = 0;
    var close = 0;
    var far = 0;
    var no_block = 0;
    var bad_slot = 0;
    var bad_index = 0;
    var roots = 0;
    var samples: u8[][>..] = [];
    var sample_count = 0;
    for b in s.blocks {
        let parents = links_parents(s, b);
        let ents = links_ents(s, b);
        for e in ents {
            var idx: i64 = e.link & 0xffff;
            var slot: i64 = e.link >> 16;
            if idx == 0xffff { roots++; continue; }
            if concat {
                slot = 0;
                while slot < parents.len {
                    let cb = by_name.get(parents[slot]);
                    if !cb { break; }
                    let cn = s.blocks[cb].ent_count;
                    if idx < cn { break; }
                    idx -= cn;
                    slot++;
                }
            } else if slot == 0xffff {
                slot = 0;
            }
            if slot >= parents.len {
                bad_slot++;
                if sample_count < 14 && bad_slot % 20000 == 1 {
                    sample_count++;
                    var t: u8[>..] = [];
                    format(t, "slot ", slot, " (0x");
                    hex(t, slot as u64);
                    format(t, ") idx ", idx, " but ", parents.len, " parents in ", name_of(b.entry), " (", ents.len, " ents) links: ");
                    for x, j in ents[..min(10, ents.len)] {
                        if j > 0 { t.push(' '); }
                        hex(t, x.link, 8);
                    }
                    samples.push(copy(t));
                }
                continue;
            }
            let pb = by_name.get(parents[slot]);
            if !pb { no_block++; continue; }
            let pe = links_ents(s, s.blocks[pb]);
            if idx >= pe.len { bad_index++; continue; }
            linked++;
            let reach = links_reach(pe[idx].arch);
            let d = links_dist(e, pe[idx]);
            if d <= reach { close++; continue; }
            far++;
            if sample_count < 6 {
                sample_count++;
                var t: u8[>..] = [];
                format(t, name_of(b.entry), " -> ", name_of(s.blocks[pb].entry), "[", idx, "] d ");
                fixed(t, d, 0);
                t.append(" reach ");
                fixed(t, reach, 0);
                samples.push(copy(t));
            }
        }
    }
    print(s.blocks.len, " blocks, ", by_name.count, " named, ", dup_names, " duplicate names");
    print("roots ", n0s(roots), "; parent block not found ", n0s(no_block), "; slot beyond list ", n0s(bad_slot),
          "; index beyond parent ", n0s(bad_index), "; linked ", n0s(linked), ": close ", n0s(close), ", far ", n0s(far));
    for x in samples { print("  far: ", x); }
    return 0;
}

// How many blocks carry a name, and the first of them.
struct LinksHits { first: i64, count: i64 }

fn links_hit(d: dictionary<u64, LinksHits>&, name: u64, k: i64) {
    let h = d.get(name);
    if h { h.count += 1; return; }
    d.insert(name, LinksHits { first: k, count: 1 });
}

// The only block carrying `name`, or -1 (none, or several).
fn links_only(d: dictionary<u64, LinksHits>&, name: u64) -> i64 {
    let h = d.get(name);
    return if h && h.count == 1 { h.first } else { -1 };
}

fn cmd_lod_links3(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    lookup();
    var s = LinksScan { .. };
    links_scan(s);
    var by64 = dictionary<u64, LinksHits> {};
    var by32 = dictionary<u64, LinksHits> {};
    for b, k in s.blocks {
        if b.name64 != 0 { links_hit(by64, b.name64, k); }
        if b.name32 != 0 { links_hit(by32, b.name32, k); }
    }
    var dup64 = 0;
    var dup32 = 0;
    by64.each() { key, h => if h.count > 1 { dup64++; } };
    by32.each() { key, h => if h.count > 1 { dup32++; } };
    print(s.blocks.len, " blocks; name64 distinct ", by64.count, " (dup ", dup64, "), name32 distinct ", by32.count, " (dup ", dup32, ")");

    var p64 = 0;
    var p64_found = 0;
    var p32 = 0;
    var p32_found = 0;
    var same_count = 0;
    var multi = 0;
    for b in s.blocks {
        for p in links_parents(s, b) { p64++; if by64.contains(p) { p64_found++; } }
        for p in links_parents32(s, b) { p32++; if by32.contains(p) { p32_found++; } }
        if b.parent_count == b.parent32_count { same_count++; }
        if b.parent_count > 1 { multi++; }
    }
    print("parent refs u64 ", n0s(p64), " found ", n0s(p64_found), "; u32 ", n0s(p32), " found ", n0s(p32_found),
          "; blocks with equal list lengths ", n0s(same_count), "; multi-parent blocks ", n0s(multi));

    var hi_stats = Tally { .. };
    for b in s.blocks {
        let slots = max(b.parent_count, b.parent32_count);
        for e in links_ents(s, b) {
            let hi = if e.hi == 0xffff { "ffff" } else if e.hi < slots { "<P  " } else { ">=P " };
            add(hi_stats, str("level ", e.level, " lo ", if e.lo == 0xffff { "none" } else { "set " }, " hi ", hi));
        }
    }
    for k in by_key(hi_stats) { print("  ", key_text(hi_stats, hi_stats.keys[k]), ": ", n0s(hi_stats.keys[k].value)); }

    var mode_text: u8[>..] = [];
    if !env("L3_MODE", mode_text) { mode_text.append("0"); }
    let mode, mode_ok = parse_i32(mode_text);
    if !mode_ok { return fail(str("L3_MODE '", mode_text, "' is not a number.")); }
    var linked = 0;
    var close = 0;
    var level_ok = 0;
    var unresolved = 0;
    var multi_linked = 0;
    var multi_total = 0;
    var fails = Tally { .. };
    for b in s.blocks {
        let parents = links_parents(s, b);
        let parents32 = links_parents32(s, b);
        let slots = max(parents.len, parents32.len);
        for e in links_ents(s, b) {
            if e.lo == 0xffff { continue; }
            let is_multi = slots > 1;
            if is_multi { multi_total++; }
            var pb = -1;
            var idx = e.lo;
            var why = "";
            if mode == 0 {
                let slot = if e.hi == 0xffff { 0 } else { e.hi };
                let by_32 = if slot < parents32.len { links_only(by32, parents32[slot]) } else { -1 };
                let by_64 = if by_32 < 0 && slot < parents.len { links_only(by64, parents[slot]) } else { -1 };
                if by_32 >= 0 { pb = by_32; }
                else if by_64 >= 0 { pb = by_64; }
                else { why = if slot >= slots { "slot beyond" } else { "block missing" }; }
            } else {
                for p in parents32 {
                    let only = links_only(by32, p);
                    if only < 0 { why = "block missing"; break; }
                    let cn = s.blocks[only].ent_count;
                    if idx < cn { pb = only; break; }
                    idx -= cn;
                }
                if pb < 0 && why == "" { why = "index beyond all"; }
            }
            if pb < 0 { unresolved++; add(fails, why); continue; }
            let pe = links_ents(s, s.blocks[pb]);
            if idx >= pe.len { unresolved++; add(fails, "index beyond"); continue; }
            linked++;
            if is_multi { multi_linked++; }
            let p0 = pe[idx];
            if links_dist(e, p0) <= model::fmax(links_reach(p0.arch), p0.child_lod) { close++; }
            if ((p0.level >= 1 && p0.level <= 4) || p0.level == 6) && (p0.level > e.level || e.level == 0) && e.level != 5 { level_ok++; }
        }
    }
    var line: u8[>..] = [];
    format(line, "mode ", mode, ": linked ", n0s(linked), " close ", n0s(close), " levelOk ", n0s(level_ok),
           "; unresolved ", n0s(unresolved), " (");
    for k, j in fails.keys {
        if j > 0 { line.append(", "); }
        format(line, key_text(fails, k), " ", n0s(k.value));
    }
    format(line, "); multi-parent: ", n0s(multi_linked), "/", n0s(multi_total));
    print(line);
    return 0;
}

fn cmd_lod_links4(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    lookup();
    var s = LinksScan { .. };
    links_scan(s);
    var by64 = dictionary<u64, i64> {};
    for b, k in s.blocks {
        if b.name64 == 0 { continue; }
        let dup = by64.get(b.name64);
        if dup {
            // The C#'s ToDictionary threw on a repeated name.
            var msg = display_of(s.blocks[dup].entry);
            format(msg, " and ", display_of(b.entry), " share the block name 0x");
            hex(msg, b.name64, 16);
            msg.push('.');
            return fail(msg);
        }
        by64.insert(b.name64, k);
    }

    // The entity at index `lo` of the block named `name`, if that block is indexed and that long.
    fn parent_at(name: u64, lo: i64) -> LinksEnt, bool {
        let pb = by64.get(name);
        if !pb { return default<LinksEnt>(), false; }
        let pents = links_ents(s, s.blocks[pb]);
        if lo >= pents.len { return default<LinksEnt>(), false; }
        return pents[lo], true;
    }

    var stat = Tally { .. };
    var pairs = Tally { .. };
    var sample_count = 0;
    for b in s.blocks {
        let parents = links_parents(s, b);
        for e in links_ents(s, b) {
            if e.lo == 0xffff || e.hi != 0xffff { continue; }
            let multi = if parents.len > 1 { "multi" } else if parents.len == 1 { "single" } else { "none" };
            add(stat, str(multi, " total"));
            var best = -1;
            var best_d: f32 = 3.4028235e38;
            for p, sl in parents {
                let pe, found = parent_at(p, e.lo);
                if !found { continue; }
                let d = links_dist(e, pe);
                let ok = pe.level > e.level && pe.level != 5 && d <= model::fmax(pe.child_lod, 50.0);
                if ok && d < best_d { best_d = d; best = sl; }
            }
            var slot0_ok = false;
            if parents.len > 0 {
                let pe, found = parent_at(parents[0], e.lo);
                if found {
                    let d = links_dist(e, pe);
                    add(stat, str(multi, " slot0 resolved"));
                    let level_fits = pe.level > e.level && pe.level != 5;
                    let within = d <= model::fmax(pe.child_lod, 50.0);
                    if level_fits { add(stat, str(multi, " slot0 level ok")); }
                    if within { add(stat, str(multi, " slot0 within childLod")); }
                    add(pairs, str(e.level, "->", pe.level));
                    slot0_ok = level_fits && within;
                } else {
                    add(stat, str(multi, " slot0 parent block not indexed or idx beyond"));
                }
            }
            if multi == "multi" {
                add(stat, str("multi class ", if slot0_ok { "slot0 plausible" } else if best >= 0 { "only other slot plausible" } else { "none plausible" }));
            }
            if multi == "multi" && !slot0_ok && best >= 0 && sample_count < 6 {
                sample_count++;
                var line: u8[>..] = [];
                format(line, "sample ", name_of(b.entry), " ent lo ", e.lo, " level ", e.level, " arch ");
                if !model_name(e.arch, line) { hex(line, e.arch); }
                line.append(" parents: ");
                for p, sl in parents {
                    if sl > 0 { line.append(" | "); }
                    let pb = by64.get(p);
                    if pb {
                        let pents = links_ents(s, s.blocks[pb]);
                        format(line, "[", sl, "] ", name_of(s.blocks[pb].entry), " n ", pents.len);
                        if e.lo < pents.len {
                            let q = pents[e.lo];
                            format(line, " lvl ", q.level, " d ");
                            fixed(line, links_dist(e, q), 0);
                            line.append(" cl ");
                            netf(line, q.child_lod);
                        }
                    } else {
                        format(line, "[", sl, "] ?");
                    }
                }
                print(line);
            }
            var pick = -1;
            var candidates = 0;
            var picked = default<LinksEnt>();
            for p, sl in parents {
                let pe, found = parent_at(p, e.lo);
                if found && pe.level > e.level && pe.level != 5 {
                    candidates++;
                    if pick < 0 { pick = sl; picked = pe; }
                }
            }
            if pick < 0 {
                add(stat, str(multi, " RULE unresolved"));
            } else {
                add(stat, str(multi, " RULE resolved"));
                if candidates > 1 { add(stat, str(multi, " RULE ambiguous (several slots qualify)")); }
                if links_dist(e, picked) <= model::fmax(picked.child_lod, 50.0) { add(stat, str(multi, " RULE resolved and within childLod")); }
            }
            if best >= 0 { add(stat, str(multi, " plausible slot ", min(best, 3))); } else { add(stat, str(multi, " no plausible slot")); }
        }
    }
    for k in by_key(stat) { print("  ", key_text(stat, stat.keys[k]), ": ", n0s(stat.keys[k].value)); }
    var line: u8[>..] = [];
    line.append("  level pairs child->parent (slot0): ");
    for k, j in by_value_desc(pairs) {
        if j > 0 { line.push(' '); }
        format(line, key_text(pairs, pairs.keys[k]), ":", n0s(pairs.keys[k].value));
    }
    print(line);
    var refs = 0;
    var found = 0;
    var slot0 = 0;
    var slot0_found = 0;
    for b in s.blocks {
        let parents = links_parents(s, b);
        refs += parents.len;
        for p in parents { if by64.contains(p) { found++; } }
        if parents.len > 0 {
            slot0++;
            if by64.contains(parents[0]) { slot0_found++; }
        }
    }
    print("  parent block refs ", n0s(refs), ", found ", n0s(found), "; slot0 ", n0s(slot0), " found ", n0s(slot0_found));
    return 0;
}

// ---- block-parents ----

fn cmd_block_parents(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    lookup();
    var names = dictionary<u64, i64> {};
    var names32 = dictionary<u32, i64> {};
    for i in ix.entries.len {
        if !is_block(i) { continue; }
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        if !load_res(i, false, sys, gfx) { continue; }
        let r = carve::Res { sys: sys, gfx: gfx };
        var fields: FieldRow[>..] = [];
        if !read_fields(r, fields) { continue; }
        let c, has_c = field_of(fields, world::BLOCK_FIELD);
        if !has_c { continue; }
        let n64 = r.u64at(c.offset + 0x10);
        let n32 = r.u32at(c.offset + 0x08);
        if !names.contains(n64) { names.insert(n64, i); }
        if !names32.contains(n32) { names32.insert(n32, i); }
    }
    let hit = find_named(a[2], "mp it");
    if hit < 0 { return not_indexed(a[2]); }
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    if !load_res(hit, false, sys, gfx) { return unreadable(hit); }
    let rr = carve::Res { sys: sys, gfx: gfx };
    var ff: FieldRow[>..] = [];
    if !read_fields(rr, ff) { return no_fields(hit); }
    let co_row, has_co = field_of(ff, world::BLOCK_FIELD);
    if !has_co { return no_field(hit, world::BLOCK_FIELD); }
    let co = co_row.offset;
    let hb = ix.entries[hit].bounds;
    var line: u8[>..] = [];
    format(line, name_of(hit), ": name32 ");
    hex(line, rr.u32at(co + 8), 8);
    line.append(" name64 ");
    hex(line, rr.u64at(co + 0x10), 16);
    line.append(" bounds (");
    fixed(line, hb.x, 0);
    line.push(',');
    fixed(line, hb.y, 0);
    line.append(") r ");
    fixed(line, hb.w, 0);
    print(line);
    line.clear();
    format(line, "  +0x18: ", rr.u32at(co + 0x18), " ", rr.u32at(co + 0x1c), " ", rr.u32at(co + 0x20),
           " | +0x58: ", rr.u32at(co + 0x58), " ", rr.u16at(co + 0x60), " ", rr.u16at(co + 0x62), " | fields order ");
    for f, k in ff {
        if k > 0 { line.push(' '); }
        hex(line, f.hash);
    }
    print(line);

    var parents: u64[>..] = [];
    var parents32: u32[>..] = [];
    let pf, has_pf = field_of(ff, world::PARENT_BLOCKS_FIELD);
    if has_pf { for k in pf.size / 8 { parents.push(rr.u64at(pf.offset + 8 * k)); } }
    let p4, has_p4 = field_of(ff, 0x4a);
    if has_p4 { for k in p4.size / 4 { parents32.push(rr.u32at(p4.offset + 4 * k)); } }

    // Each parent block's entities, as runs of `pents`; -1 count where it did not parse.
    var pents: world::MapEntity[>..] = [];
    var pfirst: i64[>..] = [];
    var pcount: i64[>..] = [];
    for p, k in parents {
        var b = -1;
        let by64 = names.get(p);
        if by64 { b = by64; }
        if b < 0 && k < parents32.len {
            let by32 = names32.get(parents32[k]);
            if by32 { b = by32; }
        }
        pfirst.push(pents.len);
        var count = -1;
        if b >= 0 {
            var mp = world::MapPlacement { .. };
            if links_parse(b, mp) {
                pents.append(mp.entities);
                count = mp.entities.len;
            }
        }
        pcount.push(count);
        line.clear();
        format(line, "  parent[", k, "] ");
        hex(line, p, 16);
        line.append(" / ");
        if k < parents32.len { hex(line, parents32[k], 8); } else { line.push('-'); }
        line.append(" -> ");
        line.append(if b >= 0 { name_of(b) } else { "?" });
        line.push(' ');
        if b >= 0 {
            let bb = ix.entries[b].bounds;
            line.push('(');
            fixed(line, bb.x, 0);
            line.push(',');
            fixed(line, bb.y, 0);
            line.append(") r ");
            fixed(line, bb.w, 0);
            line.append(" ents ");
            if count >= 0 { format(line, count); }
        }
        print(line);
    }

    var me = world::MapPlacement { .. };
    if !world::parse_placement(rr, me) { return not_placement(hit); }
    var shown = 0;
    for e in me.entities {
        let link = e.parent as! u32;
        let lo: i64 = link & 0xffff;
        let hi: i64 = (link >> 16) & 0xffff;
        shown++;
        if shown > 60 { continue; }
        var nm: u8[>..] = [];
        model_or_hex(nm, e.archetype);
        var cands: u8[>..] = [];
        for count, k in pcount {
            if k > 0 { cands.push(' '); }
            format(cands, "[", k, "]");
            if count >= 0 && lo < count {
                fixed(cands, distance2(xy(e.position), xy(pents[pfirst[k] + lo].position)), 0);
            } else {
                cands.push('-');
            }
        }
        line.clear();
        line.append("  ");
        align(line, nm, -40);
        line.append(" lo ");
        align(line, str(lo), 5);
        line.append(" hi ");
        align(line, str(hi), 5);
        line.append(" lod ");
        align(line, nf(e.lod_distance), 5);
        line.append(" pos (");
        fixed(line, e.position.x, 0);
        line.push(',');
        fixed(line, e.position.y, 0);
        format(line, ") dist-to-candidates ", cands);
        print(line);
    }
    return 0;
}

// ---- placement ----

fn cmd_placement(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let off, off_ok = parse_hex(a[3]);
    if !off_ok { return not_a_number(a[3]); }
    var hit = -1;
    for e, i in ix.entries {
        if e.offset == off && archive_of(i) == a[2] { hit = i; break; }
    }
    if hit < 0 { write_stderr("No entry at that offset.\n"); return 1; }
    var mp = world::MapPlacement { .. };
    if !links_parse(hit, mp) { write_stderr("Not a placement resource.\n"); return 1; }

    var names = dictionary<u32, i64> {};
    for i in ix.entries.len {
        if !is_model(i) { continue; }
        let h = hashing::joaat(name_of(i));
        if !names.contains(h) { names.insert(h, i); }
    }
    var resolved = 0;
    var unique = dictionary<u32, bool> {};
    for e in mp.entities {
        if names.contains(e.archetype) { resolved++; }
        unique.insert(e.archetype, true);
    }
    print(if world::is_interior(mp) { "interior" } else { "map placement" }, ": ", mp.entities.len, " entities (", resolved,
          " resolved to models), ", mp.rooms.len, " rooms, ", mp.portal_count, " portals, ", mp.entity_sets.len,
          " entity sets, ", unique.count, " unique archetypes");
    var line: u8[>..] = [];
    line.append("rooms: ");
    for r, k in mp.rooms[..min(8, mp.rooms.len)] {
        if k > 0 { line.push(' '); }
        line.append("0x");
        hex(line, r, 8);
    }
    print(line);
    line.clear();
    line.append("entity sets: ");
    for r, k in mp.entity_sets[..min(6, mp.entity_sets.len)] {
        if k > 0 { line.push(' '); }
        line.append("0x");
        hex(line, r, 8);
    }
    print(line);
    let rows = clamp(links_env_int("RAGEFORGE_ROWS", 12), 0, mp.entities.len);
    for e in mp.entities[..rows] {
        line.clear();
        line.append("  ");
        let n = names.get(e.archetype);
        var nm: u8[>..] = [];
        if n { nm.append(name_of(n)); } else { nm.append("0x"); hex(nm, e.archetype, 8); }
        align(line, nm, -44);
        line.append(" pos (");
        align(line, fs(e.position.x, 2), 8);
        line.push(' ');
        align(line, fs(e.position.y, 2), 8);
        line.push(' ');
        align(line, fs(e.position.z, 2), 8);
        line.append(")  rot (");
        fixed(line, e.rotation.x, 2);
        line.push(' ');
        fixed(line, e.rotation.y, 2);
        line.push(' ');
        fixed(line, e.rotation.z, 2);
        line.push(' ');
        fixed(line, e.rotation.w, 2);
        line.append(")  scale ");
        fixed(line, e.scale_xy, 2);
        line.push('/');
        fixed(line, e.scale_z, 2);
        format(line, "  parent ", e.parent);
        print(line);
    }
    return 0;
}

// ---- world-survey ----

// GroupBy over floats: Equals treats NaNs as one value and -0 as 0.
fn links_float_key(v: f32) -> u32 {
    if is_nan(v) { return 0x7fc00000; }
    if v == 0.0 { return 0; }
    return binary::bits_of_f32(v);
}

struct LinksSurveyed { cls: i64, lod: f32 }
struct LinksUnresolved { e: world::MapEntity, blk: i64, w: f32 }

fn cmd_world_survey(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    var place = -1;
    for e, i in ix.entries { if e.tag == "mp" && name_of(i) == a[2] { place = i; break; } }
    if place < 0 { return not_a_block(a[2]); }
    let radius, r_ok = parse_f32(a[3]);
    if !r_ok { return not_a_number(a[3]); }
    let center = bounds_xy(place);
    var names = dictionary<u32, i64> {};
    for i in ix.entries.len {
        if !is_model(i) { continue; }
        let h = hashing::joaat(name_of(i));
        if !names.contains(h) { names.insert(h, i); }
    }
    var blocks: i64[>..] = [];
    for i in ix.entries.len { if links_near_block(i, center, radius) { blocks.push(i); } }
    var buckets = Tally { .. };
    for b in blocks {
        let w = ix.entries[b].bounds.w;
        add(buckets, if w < 150.0 { "<150" } else if w < 500.0 { "<500" } else if w < 1500.0 { "<1500" } else if w < 4000.0 { "<4000" } else { ">=4000" });
    }
    var line: u8[>..] = [];
    format(line, blocks.len, " blocks; radius buckets: ");
    for k, j in buckets.keys {
        if j > 0 { line.push(' '); }
        format(line, key_text(buckets, k), "=", k.value);
    }
    print(line);

    var classes = Tally { .. };
    var surveyed: LinksSurveyed[>..] = [];
    var unresolved: LinksUnresolved[>..] = [];
    for b in blocks {
        var mp = world::MapPlacement { .. };
        if !links_parse(b, mp) { continue; }
        let w = ix.entries[b].bounds.w;
        for e in mp.entities {
            if distance2(xy(e.position), center) > radius { continue; }
            var cls: u8[>..] = [];
            let n = names.get(e.archetype);
            if !n {
                cls.append("unresolved");
                unresolved.push(LinksUnresolved { e: e, blk: b, w: w });
            } else {
                let nm = name_of(n);
                cls.append(if find(nm, "slod3") >= 0 { "slod3" } else if find(nm, "slod2") >= 0 { "slod2" }
                           else if find(nm, "slod") >= 0 { "slod" } else if find(nm, "_lod") >= 0 || starts_with(nm, "lod_") { "lod" }
                           else { "hd" });
            }
            if w >= 1500.0 { cls.append(" (big block)"); }
            surveyed.push(LinksSurveyed { cls: key_row(classes, cls), lod: e.lod_distance });
            add(classes, cls);
        }
    }
    for k in by_key(classes) {
        let row = classes.keys[k];
        // GroupBy(LodDistance), in first-seen order, then the five most common.
        var lods: f32[>..] = [];
        var counts: i64[>..] = [];
        var at = dictionary<u32, i64> {};
        for x in surveyed {
            if x.cls != k { continue; }
            let key = links_float_key(x.lod);
            let g = at.get(key);
            if g { counts[g] += 1; continue; }
            at.insert(key, lods.len);
            lods.push(x.lod);
            counts.push(1);
        }
        var order: i64[>..] = [];
        for g in lods.len { order.push(g); }
        stable_sort(order) { p, q => counts[p] > counts[q] };
        line.clear();
        line.append("  ");
        align(line, key_text(classes, row), -24);
        line.push(' ');
        align(line, str(row.value), 7);
        line.append(" entities, lodDist: ");
        for g, j in order[..min(5, order.len)] {
            if j > 0 { line.push(' '); }
            netf(line, lods[g]);
            format(line, "x", counts[g]);
        }
        print(line);
    }

    var by_arch = Counts { .. };
    var first_of: i64[>..] = [];
    for u, k in unresolved {
        let before = by_arch.keys.len;
        add(by_arch, u.e.archetype);
        if by_arch.keys.len > before { first_of.push(k); }
    }
    let order = by_value_desc(by_arch);
    let take = clamp(links_env_int("RAGEFORGE_ROWS", 15), 0, order.len);
    for g in order[..take] {
        let u = unresolved[first_of[g]];
        line.clear();
        line.append("  unresolved 0x");
        hex(line, by_arch.keys[g], 8);
        format(line, " x", by_arch.values[g], " first at (");
        links_xyz(line, u.e.position, 1, " ");
        line.append(") lodDist ");
        netf(line, u.e.lod_distance);
        line.append(" flags 0x");
        hex(line, u.e.flags, 8);
        format(line, " block ", name_of(u.blk), " W ");
        fixed(line, u.w, 0);
        print(line);
    }
    return 0;
}

// ---- interior-link ----

fn cmd_interior_link(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    var place = -1;
    for e, i in ix.entries { if e.tag == "mp" && name_of(i) == a[2] { place = i; break; } }
    if place < 0 { return not_a_block(a[2]); }
    var interior = -1;
    for e, i in ix.entries { if e.tag == "it" && name_of(i) == a[3] { interior = i; break; } }
    if interior < 0 { return not_indexed(a[3]); }
    let radius, r_ok = parse_f32(a[4]);
    if !r_ok { return not_a_number(a[4]); }
    let center = bounds_xy(place);
    var models = dictionary<u32, bool> {};
    for i in ix.entries.len { if is_model(i) { models.insert(hashing::joaat(name_of(i)), true); } }
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    if !load_res(interior, false, sys, gfx) { return unreadable(interior); }
    for b in ix.entries.len {
        if !links_near_block(b, center, radius) { continue; }
        var mp = world::MapPlacement { .. };
        if !links_parse(b, mp) { continue; }
        for e in mp.entities {
            if models.contains(e.archetype) || distance2(xy(e.position), center) > radius { continue; }
            var hits: i64[>..] = [];
            var o = 0;
            while o + 4 <= sys.len && hits.len < 4 {
                if bytes::u32le(sys, o) == e.archetype { hits.push(o); }
                o += 4;
            }
            var guid_hits: i64[>..] = [];
            o = 0;
            while o + 8 <= sys.len && guid_hits.len < 4 {
                if bytes::u64le(sys, o) == e.guid { guid_hits.push(o); }
                o += 8;
            }
            if hits.len == 0 && guid_hits.len == 0 && e.flags == 0x00180090 { continue; }
            var line: u8[>..] = [];
            line.append("0x");
            hex(line, e.archetype, 8);
            line.append(" at (");
            links_xyz(line, e.position, 1, " ");
            line.append(") flags 0x");
            hex(line, e.flags, 8);
            line.append(" lod ");
            netf(line, e.lod_distance);
            line.append(" guid ");
            hex(line, e.guid, 16);
            format(line, " block ", name_of(b), ": archetype in interior at [");
            for h, k in hits {
                if k > 0 { line.push(','); }
                line.append("0x");
                hex(line, h as u64);
            }
            line.append("] guid at [");
            for h, k in guid_hits {
                if k > 0 { line.push(','); }
                line.append("0x");
                hex(line, h as u64);
            }
            line.push(']');
            print(line);
        }
    }
    return 0;
}

// ---- lod-float ----

struct LinksLodRow { e: world::MapEntity, blk: i64 }
struct LinksZ { lo: f32, hi: f32 }

fn cmd_lod_float(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    lookup();
    var place = -1;
    for e, i in ix.entries { if e.tag == "mp" && name_of(i) == a[2] { place = i; break; } }
    if place < 0 { return not_a_block(a[2]); }
    let center = bounds_xy(place);
    let radius, r_ok = parse_f32(a[3]);
    if !r_ok { return not_a_number(a[3]); }
    var rows: LinksLodRow[>..] = [];
    for b in ix.entries.len {
        if !links_near_block(b, center, radius) { continue; }
        var mp = world::MapPlacement { .. };
        if !links_parse(b, mp) { continue; }
        for e in mp.entities {
            if distance2(xy(e.position), center) > radius { continue; }
            var nm: u8[>..] = [];
            if !model_name(e.archetype, nm) { continue; }
            if e.child_lod_distance > 0.0 || find(nm, "lod") >= 0 { rows.push(LinksLodRow { e: e, blk: b }); }
        }
    }
    print(rows.len, " LOD entities");
    var cache = dictionary<u32, LinksZ> {};
    for row in rows {
        let e = row.e;
        var z = default<LinksZ>();
        let known = cache.get(e.archetype);
        if known {
            z = known;
        } else {
            let m = ml.models.get(e.archetype);
            guard m else { continue; }
            var lo: f32 = 3.4028235e38;
            var hi: f32 = -3.4028235e38;
            var sys: u8[>..] = [];
            var gfx: u8[>..] = [];
            if load_res(m.entry, true, sys, gfx) {
                var set = model::MeshSet { .. };
                model::extract_meshes(carve::Res { sys: sys, gfx: gfx }, set, null, if m.has_drawable { m.drawable } else { -1 });
                for &mesh in set.meshes {
                    for p in model::positions_of(set, mesh) {
                        lo = model::fmin(lo, p.z);
                        hi = model::fmax(hi, p.z);
                    }
                }
            }
            z = LinksZ { lo: lo, hi: hi };
            cache.insert(e.archetype, z);
        }
        let world_min: f32 = e.position.z + z.lo * e.scale_z;
        if !(world_min > 60.0) { continue; }
        var line: u8[>..] = [];
        line.append("  floating ");
        model_name(e.archetype, line);
        line.append(" pos z ");
        fixed(line, e.position.z, 1);
        line.append(" local z ");
        fixed(line, z.lo, 1);
        line.append("..");
        fixed(line, z.hi, 1);
        line.append(" -> world min ");
        fixed(line, world_min, 1);
        line.append(" lod ");
        netf(line, e.lod_distance);
        line.append(" child ");
        netf(line, e.child_lod_distance);
        line.append(" flags 0x");
        hex(line, e.flags, 8);
        format(line, " block ", name_of(row.blk));
        print(line);
    }
    return 0;
}
