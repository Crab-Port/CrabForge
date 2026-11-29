// Probes that read placement PSO fields, schemas and raw system pages:
// schema-dump, entity-schema, tint-check, entity-raw, field-entities,
// who-places, small-fields, field-rows, sys-dump, interior-header,
// placement-survey, parent-probe, parent-fields, hash-hunt, tag-stats,
// lod-stats, near-blocks, dict-pairing.
//
// The C# ran several of these with Parallel.ForEach over archives; here
// they run in index order, which is the C#'s grouping order. Where it
// enumerated a ConcurrentDictionary, first-seen order stands in for the
// hash order it happened to have; sorts are stable.

import std;
import os;
import math;
import vec;
import dictionary;
import core.bytes;
import core.carve.kind;
import core.carve.resource;
import core.hashing.joaat;
import core.index.game_index;
import core.index.model_lookup;
import core.world.map_placement;
import core.world.placement_schema;
import core.world.archetype_defs;
import core.model.mesh;
import core.model.drawable;
import core.model.drawable_tree;
import core.model.tint_palette;
import tools.probe.common;
namespace probe;

// Convert.ToUInt32(s.Replace("0x", ""), 16).
fn fields_hex32(text: const u8[:]) -> u32, bool {
    let v, ok = parse_hex(text);
    if !ok || v > 0xffffffff { return 0, false; }
    return v as u32, true;
}

// Convert.ToInt32(s.Replace("0x", ""), 16): eight hex digits wrap to negative.
fn fields_hex_i32(text: const u8[:]) -> i64, bool {
    let v, ok = fields_hex32(text);
    let s: i32 = v as! i32;
    return s, ok;
}

// A C# int's {v:xN}: its 32-bit two's complement.
fn fields_hex_int(out: u8[>..]&, v: i64, width: i64 = 0) {
    let w: i32 = v as! i32;
    hex(out, w as! u32, width);
}

// string.Join(" ", n little-endian words from `at`, each {w:x8}).
fn fields_words(out: u8[>..]&, d: const u8[:], at: i64, n: i64) {
    for i in n {
        if i > 0 { out.push(' '); }
        hex(out, bytes::u32le(d, at + 4 * i), 8);
    }
}

fn fields_display(out: u8[>..]&, i: i64) { out.append(index::display(ix, ix.entries[i])); }

// "a@0xo" when the argument has an '@', else the first block of that name.
fn fields_hit(name: const u8[:], tags: const u8[:]) -> i64 {
    if position(name, '@') >= 0 { return find_where(name); }
    return find_named(name, tags);
}

// Vector2.Distance(block centre, p) <= radius + W, false for NaN as in C#.
fn fields_near(i: i64, p: float2, radius: f32) -> bool {
    let e = ix.entries[i];
    return tag_of(i) == "mp" && index::has_bounds(e) && distance2(bounds_xy(i), p) <= radius + e.bounds.w;
}

// Comparer<float>.Default: NaN orders before every number.
fn fields_float_less(a: f32, b: f32) -> bool {
    if is_nan(a) { return !is_nan(b); }
    if is_nan(b) { return false; }
    return a < b;
}

fn fields_has_part(parts: const u8[:][:], s: const u8[:]) -> bool {
    for p in parts { if p == s { return true; } }
    return false;
}

// ---- schema-dump <root> <block> ----

fn cmd_schema_dump(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let hit = fields_hit(a[2], "mp it");
    if hit < 0 { return not_indexed(a[2]); }
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    if !load_res(hit, false, sys, gfx) { return unreadable(hit); }
    let r = carve::Res { sys: sys, gfx: gfx };
    var line: u8[>..] = [];
    fields_display(line, hit);
    format(line, " @", archive_of(hit), "@0x");
    hex(line, ix.entries[hit].offset);
    print(line);
    var fields: FieldRow[>..] = [];
    if !read_fields(r, fields) { return no_fields(hit); }
    for f in fields {
        line.clear();
        line.append("  field 0x");
        hex(line, f.hash, 8);
        line.append(" at 0x");
        hex(line, f.offset as u64);
        format(line, " size ", f.size, ": ");
        fields_words(line, r.sys, f.offset, min(f.size, 64) / 4);
        print(line);
    }
    var structs: world::SchemaStruct[>..] = [];
    var members: world::SchemaMember[>..] = [];
    world::schema_structs(r, structs, members);
    for s in structs {
        line.clear();
        line.append("struct 0x");
        hex(line, s.name, 8);
        line.append(" size 0x");
        hex(line, s.size as u64);
        format(line, " members ", s.count);
        print(line);
        for m in members[s.first..s.first + s.count] {
            line.clear();
            line.append("    0x");
            hex(line, m.name, 8);
            line.append(" +0x");
            hex(line, m.offset as u64, 3);
            line.append(" type 0x");
            hex(line, m.kind, 8);
            line.append(" ref 0x");
            hex(line, m.reference, 8);
            print(line);
        }
    }
    return 0;
}

// ---- entity-schema <root> ----

// st.OffsetOf(member)?.ToString("x") ?? "-".
fn fields_offset_text(out: u8[>..]&, st: world::SchemaStruct, members: const world::SchemaMember[:], member: u32) {
    let o, ok = world::offset_of(st, members, member);
    if ok { hex(out, o as u64); } else { out.push('-'); }
}

fn fields_lod_kind(nm: const u8[:]) -> const u8[:] {
    if nm.len == 0 { return "unknown"; }
    if find(nm, "slod4") >= 0 { return "slod4"; }
    if find(nm, "slod3") >= 0 { return "slod3"; }
    if find(nm, "slod2") >= 0 { return "slod2"; }
    if find(nm, "slod") >= 0 { return "slod1"; }
    if find(nm, "_lod") >= 0 || starts_with(nm, "lod_") { return "lod"; }
    return "plain";
}

fn cmd_entity_schema(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    lookup();
    var layouts = Tally { .. };
    var tints = Counts { .. };
    var lod_vs_name = Tally { .. };
    var enums = Tally { .. };
    var blocks = 0;
    var no_schema = 0;
    for e, i in ix.entries {
        if !is_block(i) { continue; }
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        if !load_res(i, false, sys, gfx) { continue; }
        let r = carve::Res { sys: sys, gfx: gfx };
        var fields: FieldRow[>..] = [];
        if !read_fields(r, fields) { continue; }
        let ent, has_ent = field_of(fields, world::ENTITIES_FIELD);
        if !has_ent { continue; }
        blocks++;
        var members: world::SchemaMember[>..] = [];
        let st, has_st = world::schema_struct(r, world::ENTITIES_FIELD, members);
        if !has_st { no_schema++; continue; }

        var key: u8[>..] = [];
        key.append("size 0x");
        hex(key, st.size as u64);
        format(key, " n ", st.count, " tint ");
        fields_offset_text(key, st, members, 0x3c852527);
        key.append(" lod ");
        fields_offset_text(key, st, members, 0x6c8f1715);
        key.append(" pri ");
        fields_offset_text(key, st, members, 0x2691f019);
        key.append(" parent ");
        fields_offset_text(key, st, members, 0xd89231bd);
        add(layouts, key);

        var enum_rows: world::SchemaEnum[>..] = [];
        var values: world::SchemaEnumValue[>..] = [];
        world::schema_enums(r, enum_rows, values);
        for en in enum_rows {
            key.clear();
            key.append("0x");
            hex(key, en.name, 8);
            key.append(": ");
            var order: i64[>..] = [];
            for k in en.count { order.push(en.first + k); }
            stable_sort(order) { x, y => values[x].value < values[y].value };
            for v, j in order {
                if j > 0 { key.push(','); }
                format(key, values[v].value, "=");
                hex(key, values[v].key, 8);
            }
            add(enums, key);
        }

        let tint_at, has_tint = world::offset_of(st, members, 0x3c852527);
        let level_at, has_level = world::offset_of(st, members, 0x6c8f1715);
        let to: i64 = if has_tint { tint_at } else { 0x70 };
        let lo: i64 = if has_level { level_at } else { 0x7e };
        var nm: u8[>..] = [];
        for k in ent.size / 0x90 {
            let b = ent.offset + k * 0x90;
            add(tints, r.u32at(b + to));
            nm.clear();
            model_name(r.u32at(b + 0x44), nm);
            to_lower(nm);
            let child = r.f32at(b + 0x64) > 0.0;
            // C#: r.Sys[b + lo] threw here, and the catch dropped the rest of the block.
            if b + lo >= r.sys.len { break; }
            key.clear();
            format(key, "lodLevel ", r.sys[b + lo], " name ");
            align(key, fields_lod_kind(nm), -7);
            format(key, " child ", if child { 1 } else { 0 }, " parent ", if r.u16at(b + 0x5c) == 0xffff { "none" } else { "set" });
            add(lod_vs_name, key);
        }
    }

    var line: u8[>..] = [];
    n0(line, blocks);
    line.append(" blocks, ");
    n0(line, no_schema);
    line.append(" without entity schema");
    print(line);
    for k in by_value_desc(layouts) {
        line.clear();
        format(line, "  layout ", key_text(layouts, layouts.keys[k]), ": ");
        n0(line, layouts.keys[k].value);
        print(line);
    }
    for k, j in by_value_desc(enums) {
        if j >= 10 { break; }
        line.clear();
        format(line, "  enum ", key_text(enums, enums.keys[k]), ": ");
        n0(line, enums.keys[k].value);
        print(line);
    }
    var total = 0;
    for v in tints.values { total += v; }
    line.clear();
    line.append("tint values over ");
    n0(line, total);
    line.append(" entities: ");
    for k, j in by_key(tints) {
        if j >= 40 { break; }
        if j > 0 { line.push(' '); }
        format(line, tints.keys[k], ":");
        n0(line, tints.values[k]);
    }
    print(line);
    for k in by_key(lod_vs_name) {
        line.clear();
        format(line, "  ", key_text(lod_vs_name, lod_vs_name.keys[k]), ": ");
        n0(line, lod_vs_name.keys[k].value);
        print(line);
    }
    return 0;
}

// ---- tint-check <root> <everyNthBlock> <models> ----

struct FieldsTint { arch: u32, tint: u32, offset: i64 }
struct FieldsOver { arch: u32, tint: u32, rows: i64 }

let FIELDS_TINT_OFFSETS: i64[6] = [0x70, 0x74, 0x78, 0x7d, 0x80, 0x81];

fn cmd_tint_check(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    lookup();
    let every, every_ok = parse_i32(a[2]);
    if !every_ok { return not_a_number(a[2]); }
    if every == 0 { return fail("everyNthBlock cannot be 0."); }
    var ents: FieldsTint[>..] = [];
    var nth = 0;
    for e, i in ix.entries {
        if !is_block(i) { continue; }
        let keep = nth % every == 0;
        nth++;
        if !keep { continue; }
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        if !load_res(i, false, sys, gfx) { continue; }
        let r = carve::Res { sys: sys, gfx: gfx };
        var fields: FieldRow[>..] = [];
        if !read_fields(r, fields) { continue; }
        let ent, has_ent = field_of(fields, world::ENTITIES_FIELD);
        if !has_ent { continue; }
        for k in ent.size / 0x90 {
            let b = ent.offset + k * 0x90;
            for o in FIELDS_TINT_OFFSETS {
                let v: u32 = if o == 0x70 || o == 0x74 || o == 0x78 { r.u32at(b + o) } else { bytes::u8at(r.sys, b + o) };
                ents.push(FieldsTint { arch: r.u32at(b + 0x44), tint: v, offset: o });
            }
        }
    }

    var groups = Counts { .. };
    for x in ents { if x.offset == 0x70 { add(groups, x.arch, if x.tint != 0 { 1 } else { 0 }); } }
    let take, take_ok = parse_i32(a[3]);
    if !take_ok { return not_a_number(a[3]); }
    var use_max: u8[>..] = [];
    env("TC_MAX", use_max);
    var rows_of = Counts { .. };
    for k, j in by_value_desc(groups) {
        if j >= take { break; }
        let h = groups.keys[k];
        let m = ml.models.get(h);
        if !m { continue; }
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        if !load_res(m.entry, true, sys, gfx) { continue; }
        let r = carve::Res { sys: sys, gfx: gfx };
        var s = model::MeshSet { .. };
        model::extract_meshes(r, s, null, if m.has_drawable { m.drawable } else { -1 });
        var rows = -1;
        for &mesh in s.meshes {
            if mesh.tint < 0 { continue; }
            let n = model::tint_rows(s, mesh);
            if rows < 0 || (use_max == "1" && n > rows) || (use_max != "1" && n < rows) { rows = n; }
        }
        add(rows_of, h, max(rows, 0));
    }

    var with_palette = 0;
    for v in rows_of.values { if v > 0 { with_palette++; } }
    var line: u8[>..] = [];
    n0(line, ents.len / 6);
    format(line, " entities sampled, ", rows_of.keys.len, " models loaded, ", with_palette, " with a palette");
    print(line);
    for off in FIELDS_TINT_OFFSETS {
        var pal = 0;
        var pal_non_zero = 0;
        var below = 0;
        var no_pal = 0;
        var no_pal_non_zero = 0;
        var over: FieldsOver[>..] = [];
        for x in ents {
            if x.offset != off { continue; }
            let ri = rows_of.at.get(x.arch);
            if !ri { continue; }
            let rows = rows_of.values[ri];
            if rows == 0 {
                no_pal++;
                if x.tint != 0 { no_pal_non_zero++; }
                continue;
            }
            pal++;
            if x.tint != 0 { pal_non_zero++; }
            if x.tint < rows { below++; } else if over.len < 6 { over.push(FieldsOver { arch: x.arch, tint: x.tint, rows: rows }); }
        }
        line.clear();
        line.append("+0x");
        hex(line, off as u64, 2);
        line.append(": palette models: ");
        n0(line, pal);
        line.append(" entities, non-zero ");
        n0(line, pal_non_zero);
        line.append(" (");
        fixed(line, 100.0 * pal_non_zero / max(1, pal), 1);
        line.append("%), below row count ");
        n0(line, below);
        line.append(" (");
        fixed(line, 100.0 * below / max(1, pal), 2);
        line.append("%); no-palette models: ");
        n0(line, no_pal);
        line.append(" entities, non-zero ");
        n0(line, no_pal_non_zero);
        print(line);
        for o in over {
            line.clear();
            line.append("    over: ");
            model_name(o.arch, line);
            format(line, " value ", o.tint, " rows ", o.rows);
            print(line);
        }
    }
    var hist = Counts { .. };
    for v in rows_of.values { if v > 0 { add(hist, v as u32); } }
    line.clear();
    line.append("palette rows per model: ");
    for k, j in by_key(hist) {
        if j > 0 { line.push(' '); }
        format(line, hist.keys[k], ":", hist.values[k]);
    }
    print(line);
    return 0;
}

// ---- entity-raw <root> <where> <count> ----

// The first dr/ft entry per name hash (the C#'s names.TryAdd).
fn fields_model_names(out: dictionary<u32, i64>&) {
    for e, i in ix.entries {
        if !is_model(i) { continue; }
        let h = hashing::joaat(name_of(i));
        if !out.contains(h) { out.insert(h, i); }
    }
}

fn cmd_entity_raw(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let hit = find_where(a[2]);
    if hit < 0 { return not_indexed(a[2]); }
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    if !load_res(hit, false, sys, gfx) { return unreadable(hit); }
    let r = carve::Res { sys: sys, gfx: gfx };
    var names = dictionary<u32, i64> {};
    fields_model_names(names);
    var fields: FieldRow[>..] = [];
    if !read_fields(r, fields) { return no_fields(hit); }
    let ent, has_ent = field_of(fields, world::ENTITIES_FIELD);
    if !has_ent { return no_field(hit, world::ENTITIES_FIELD); }
    var line: u8[>..] = [];
    fields_display(line, hit);
    format(line, ": ", ent.size / 0x90, " entities");
    print(line);
    let want, want_ok = parse_i32(a[3]);
    if !want_ok { return not_a_number(a[3]); }
    for k in min(want, ent.size / 0x90) {
        let b = ent.offset + k * 0x90;
        let arch = r.u32at(b + 0x44);
        var nm: u8[>..] = [];
        let n = names.get(arch);
        if n { nm.append(name_of(n)); } else { nm.append("0x"); hex(nm, arch, 8); }
        line.clear();
        line.append("  [");
        align(line, str(k), 3);
        line.append("] ");
        align(line, nm, -40);
        line.push(' ');
        fields_words(line, r.sys, b + 0x40, 0x14);
        print(line);
    }
    return 0;
}

// ---- field-entities <root> <where> <field> <count> ----

// string.Join("_", nm.Split('_').Take(3)): everything before the third '_'.
fn fields_prefix3(nm: const u8[:]) -> const u8[:] {
    var seen = 0;
    for c, i in nm {
        if c == '_' {
            seen++;
            if seen == 3 { return nm[..i]; }
        }
    }
    return nm;
}

fn cmd_field_entities(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    lookup();
    let hit = find_where(a[2]);
    if hit < 0 { return not_indexed(a[2]); }
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    if !load_res(hit, false, sys, gfx) { return unreadable(hit); }
    let r = carve::Res { sys: sys, gfx: gfx };
    var fields: FieldRow[>..] = [];
    let readable = read_fields(r, fields);
    let field, field_ok = fields_hex32(a[3]);
    if !field_ok { return not_a_number(a[3]); }
    if !readable { return no_fields(hit); }
    let f, has_f = field_of(fields, field);
    if !has_f { return no_field(hit, field); }
    var line: u8[>..] = [];
    fields_display(line, hit);
    line.append(" field 0x");
    hex(line, field, 8);
    format(line, ": ", f.size, " bytes = ");
    fixed(line, f.size / 144.0, 2);
    line.append(" records of 144");
    print(line);
    let want, want_ok = parse_i32(a[4]);
    var counts = Tally { .. };
    var nm: u8[>..] = [];
    for k in f.size / 144 {
        let b = f.offset + k * 144;
        nm.clear();
        model_or_hex(nm, r.u32at(b + 0x44));
        if !want_ok { return not_a_number(a[4]); }
        if k < want {
            line.clear();
            line.append("  [");
            align(line, str(k), 3);
            line.append("] ");
            align(line, nm, -50);
            line.append(" pos (");
            fixed(line, r.f32at(b + 0x38), 1);
            line.push(' ');
            fixed(line, r.f32at(b + 0x3c), 1);
            line.push(' ');
            fixed(line, r.f32at(b + 0x40), 1);
            line.append(") flags 0x");
            hex(line, r.u32at(b + 0x48), 8);
            line.append(" lod ");
            netf(line, r.f32at(b + 0x60));
            line.append(" child ");
            netf(line, r.f32at(b + 0x64));
            line.append(" +5c 0x");
            hex(line, r.u32at(b + 0x5c), 8);
            print(line);
        }
        add(counts, fields_prefix3(nm));
    }
    line.clear();
    line.append("  by prefix: ");
    for k, j in by_value_desc(counts) {
        if j >= 10 { break; }
        if j > 0 { line.append(", "); }
        format(line, key_text(counts, counts.keys[k]), " x", counts.keys[k].value);
    }
    print(line);
    return 0;
}

// ---- who-places <root> <name> <x> <y> <radius> ----

fn cmd_who_places(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let target = hashing::joaat(a[2]);
    let x, x_ok = parse_f32(a[3]);
    if !x_ok { return not_a_number(a[3]); }
    let y, y_ok = parse_f32(a[4]);
    if !y_ok { return not_a_number(a[4]); }
    let radius, radius_ok = parse_f32(a[5]);
    if !radius_ok { return not_a_number(a[5]); }
    let p = float2 { x, y };
    var line: u8[>..] = [];
    for e, i in ix.entries {
        if !fields_near(i, p, radius) { continue; }
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        if !load_res(i, false, sys, gfx) { continue; }
        let r = carve::Res { sys: sys, gfx: gfx };
        var fields: FieldRow[>..] = [];
        if !read_fields(r, fields) { continue; }
        let ent, has_ent = field_of(fields, world::ENTITIES_FIELD);
        if !has_ent { continue; }
        for k in ent.size / 144 {
            let o = ent.offset + k * 144;
            if r.u32at(o + 0x44) != target { continue; }
            line.clear();
            fields_display(line, i);
            format(line, " [", k, "] of ", ent.size / 144, ": pos (");
            fixed(line, r.f32at(o + 0x38), 1);
            line.push(' ');
            fixed(line, r.f32at(o + 0x3c), 1);
            line.append(") flags 0x");
            hex(line, r.u32at(o + 0x48), 8);
            print(line);
            line.clear();
            line.append("  +40..");
            fields_words(line, r.sys, o + 0x40, 20);
            print(line);
            line.clear();
            line.append("  block header +60..");
            fields_words(line, r.sys, 0x60, 8);
            line.append("  fields ");
            for f, j in fields {
                if j > 0 { line.push(' '); }
                hex(line, f.hash, 8);
            }
            print(line);
        }
    }
    return 0;
}

// ---- small-fields <root> <where...> ----

fn cmd_small_fields(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    var line: u8[>..] = [];
    for w in a[2..] {
        let hit = find_where(w);
        if hit < 0 { return not_indexed(w); }
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        if !load_res(hit, false, sys, gfx) { return unreadable(hit); }
        let r = carve::Res { sys: sys, gfx: gfx };
        line.clear();
        line.append("== ");
        fields_display(line, hit);
        print(line);
        var fields: FieldRow[>..] = [];
        if !read_fields(r, fields) { return no_fields(hit); }
        for f in fields {
            if f.size > 160 { continue; }
            line.clear();
            line.append("  field 0x");
            hex(line, f.hash, 8);
            line.append(" size ");
            align(line, str(f.size), 4);
            line.append(": ");
            fields_words(line, r.sys, f.offset, (f.size + 3) / 4);
            print(line);
        }
    }
    return 0;
}

// ---- field-rows <root> <where> <field> <stride> ----

fn cmd_field_rows(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let hit = find_where(a[2]);
    if hit < 0 { return not_indexed(a[2]); }
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    if !load_res(hit, false, sys, gfx) { return unreadable(hit); }
    let r = carve::Res { sys: sys, gfx: gfx };
    var fields: FieldRow[>..] = [];
    let readable = read_fields(r, fields);
    let field, field_ok = fields_hex32(a[3]);
    if !field_ok { return not_a_number(a[3]); }
    if !readable { return no_fields(hit); }
    let f, has_f = field_of(fields, field);
    if !has_f { return no_field(hit, field); }
    let stride, stride_ok = fields_hex_i32(a[4]);
    if !stride_ok { return not_a_number(a[4]); }
    // The C# threw for a stride below -3 and printed rows forever for -3..0.
    if stride <= 0 { return fail(str("'", a[4], "' is not a valid stride: use 1 or more.")); }
    var line: u8[>..] = [];
    fields_display(line, hit);
    line.append(": own 0x4a ");
    let a4, has_a4 = field_of(fields, 0x4a);
    if has_a4 { hex(line, r.u32at(a4.offset), 8); } else { line.push('-'); }
    line.append(" own 0x4f ");
    let a5, has_a5 = field_of(fields, 0x4f);
    if has_a5 { hex(line, r.u64at(a5.offset), 16); } else { line.push('-'); }
    print(line);
    var o = f.offset;
    while o + stride <= f.offset + f.size {
        line.clear();
        line.append("  +0x");
        fields_hex_int(line, o - f.offset, 3);
        line.append(": ");
        fields_words(line, r.sys, o, stride / 4);
        print(line);
        o += stride;
    }
    return 0;
}

// ---- sys-dump <root> <where> <start> <length> ----

fn cmd_sys_dump(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let hit = find_where(a[2]);
    if hit < 0 { return not_indexed(a[2]); }
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    if !load_res(hit, false, sys, gfx) { return unreadable(hit); }
    let from, from_ok = fields_hex_i32(a[3]);
    if !from_ok { return not_a_number(a[3]); }
    let length, length_ok = fields_hex_i32(a[4]);
    if !length_ok { return not_a_number(a[4]); }
    let sum32: i32 = (from + length) as! i32;             // C# int addition wraps
    let wrapped: i64 = sum32;
    let end = min(wrapped, sys.len - 15);
    var line: u8[>..] = [];
    var o = from;
    while o < end {
        line.clear();
        line.append("  +0x");
        fields_hex_int(line, o, 4);
        line.append(": ");
        fields_words(line, sys, o, 4);
        print(line);
        o += 16;
    }
    return 0;
}

// ---- interior-header <root> <name> ----

fn cmd_interior_header(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let hit = fields_hit(a[2], "it");
    if hit < 0 { return not_indexed(a[2]); }
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    if !load_res(hit, false, sys, gfx) { return unreadable(hit); }
    let r = carve::Res { sys: sys, gfx: gfx };
    print("sys ", sys.len, " bytes");
    var line: u8[>..] = [];
    var o = 0;
    while o < min(0x100, sys.len) {
        line.clear();
        line.append("  +0x");
        hex(line, o as u64, 3);
        line.append(": ");
        fields_words(line, sys, o, 4);
        print(line);
        o += 16;
    }
    var fields: FieldRow[>..] = [];
    if read_fields(r, fields) {
        for f in fields {
            line.clear();
            line.append("  field 0x");
            hex(line, f.hash, 8);
            line.append(" at 0x");
            hex(line, f.offset as u64);
            format(line, " size ", f.size);
            print(line);
        }
    }
    return 0;
}

// ---- placement-survey <root> <archive> ----

fn cmd_placement_survey(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    var res: i64[>..] = [];
    for e, i in ix.entries {
        if e.kind == carve::Kind.Resource && e.tag.len == 0 && archive_of(i) == a[2] { res.push(i); }
    }
    var by_sub = Tally { .. };
    for i in res { add(by_sub, ix.entries[i].sub); }
    var line: u8[>..] = [];
    line.append("unnamed resources: ");
    for k in by_sub.keys.len {
        if k > 0 { line.push(' '); }
        format(line, "r", key_text(by_sub, by_sub.keys[k]), "=", by_sub.keys[k].value);
    }
    print(line);

    var stats = Tally { .. };
    var freq = Counts { .. };
    var samples: u8[>..] = [];
    var sample_count = 0;
    for i in res {
        if ix.entries[i].sub != "7a" { continue; }
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        if !load_res(i, false, sys, gfx) { add(stats, "error"); continue; }
        let r = carve::Res { sys: sys, gfx: gfx };
        let table = r.sys_off(r.u64at(0x38));
        let n: i64 = r.u16at(0x4c);
        if table < 0 || n == 0 || n > 512 { add(stats, "no table"); continue; }
        var ok = 0;
        var ent_count: u32 = 0;
        for k in n {
            let row = table + 16 * k;
            let h = r.u32at(row);
            let size = r.u32at(row + 4);
            if r.sys_off(r.u64at(row + 8)) < 0 { break; }
            ok++;
            add(freq, h);
            if h == 0xce501483 { ent_count = size / 144; }
        }
        var kind: u8[>..] = [];
        if ok == n {
            kind.append(if ent_count > 0 { "table+entities" } else { "table, no 0xce501483" });
        } else {
            format(kind, "table broken ", ok, "/", n);
        }
        add(stats, kind);
        if ent_count > 0 && sample_count < 12 {
            sample_count++;
            samples.append("  @0x");
            hex(samples, ix.entries[i].offset);
            format(samples, " fields ", n, " entities ", ent_count, "\n");
        }
    }
    for k in by_value_desc(stats) {
        line.clear();
        line.append("  ");
        align(line, n0s(stats.keys[k].value), 7);
        format(line, "  ", key_text(stats, stats.keys[k]));
        print(line);
    }
    write_stdout(samples);
    print("most common field hashes:");
    for k, j in by_value_desc(freq) {
        if j >= 25 { break; }
        line.clear();
        line.append("  0x");
        hex(line, freq.keys[k], 8);
        line.push(' ');
        align(line, n0s(freq.values[k]), 7);
        print(line);
    }
    return 0;
}

// ---- parent-probe <root> <place> <radius> ----

struct FieldsGuid { blk: i64, index: i64, lod: f32 }
struct FieldsRow { blk: i64, index: i64 }

fn cmd_parent_probe(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let place = find_named(a[2], "mp");
    if place < 0 { return not_a_block(a[2]); }
    let center = bounds_xy(place);
    let radius, radius_ok = parse_f32(a[3]);
    if !radius_ok { return not_a_number(a[3]); }
    var guids = dictionary<u64, FieldsGuid> {};
    var rows: FieldsRow[>..] = [];
    var raw: u8[>..] = [];                              // 0x90 bytes per row
    for e, i in ix.entries {
        if !fields_near(i, center, radius) { continue; }
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        if !load_res(i, false, sys, gfx) { continue; }
        let r = carve::Res { sys: sys, gfx: gfx };
        var fields: FieldRow[>..] = [];
        if !read_fields(r, fields) { continue; }
        let ent, has_ent = field_of(fields, world::ENTITIES_FIELD);
        if !has_ent { continue; }
        for k in ent.size / 0x90 {
            let o = ent.offset + k * 0x90;
            let guid = r.u64at(o + 8);
            if !guids.contains(guid) { guids.insert(guid, FieldsGuid { blk: i, index: k, lod: r.f32at(o + 0x60) }); }
            rows.push(FieldsRow { blk: i, index: k });
            raw.append(sys[o..o + 0x90]);
        }
    }
    print(rows.len, " entities, ", guids.count, " guids");
    var line: u8[>..] = [];
    var at = 0x10;
    while at + 8 <= 0x90 {
        var hits = 0;
        var first = -1;
        for k in rows.len {
            let v = bytes::u64le(raw, 0x90 * k + at);
            if guids.contains(v) && v != bytes::u64le(raw, 0x90 * k + 8) {
                hits++;
                if first < 0 { first = k; }
            }
        }
        if hits > 0 {
            let s = rows[first];
            let t = guids.get(bytes::u64le(raw, 0x90 * first + at));
            if t {
                line.clear();
                line.append("  u64 at +0x");
                hex(line, at as u64, 2);
                format(line, ": ", hits, " entities point at another entity's guid, e.g. ", name_of(s.blk), "[", s.index, "] -> ",
                       name_of(t.blk), "[", t.index, "] lodDist ");
                netf(line, t.lod);
                print(line);
            }
        }
        at += 4;
    }
    return 0;
}

// ---- parent-fields <root> ----

fn cmd_parent_fields(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    var highs = Tally { .. };
    var sizes = Tally { .. };
    var key: u8[>..] = [];
    for e, i in ix.entries {
        if !is_block(i) { continue; }
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        if !load_res(i, false, sys, gfx) { continue; }
        let r = carve::Res { sys: sys, gfx: gfx };
        var fields: FieldRow[>..] = [];
        if !read_fields(r, fields) { continue; }
        let ent, has_ent = field_of(fields, world::ENTITIES_FIELD);
        if !has_ent { continue; }
        let pf, has_pf = field_of(fields, 0x4f);
        let parents = if has_pf { pf.size / 8 } else { 0 };
        let a4, has_a4 = field_of(fields, 0x4a);
        key.clear();
        format(key, "0x4f x", parents, ", 0x4a x", if has_a4 { a4.size / 4 } else { 0 });
        add(sizes, key);
        for k in ent.size / 144 {
            let v = r.u32at(ent.offset + k * 144 + 0x5c);
            key.clear();
            format(key, "parents=", min(parents, 6), " hi=");
            if v >> 16 == 0xffff { key.append("ffff"); } else if v >> 16 < 16 { format(key, v >> 16); } else { key.append("big"); }
            key.append(if (v & 0xffff) == 0xffff { " lo=none" } else { " lo=idx" });
            add(highs, key);
        }
    }
    var line: u8[>..] = [];
    for k, j in by_value_desc(sizes) {
        if j >= 12 { break; }
        line.clear();
        format(line, "  blocks ", key_text(sizes, sizes.keys[k]), ": ");
        n0(line, sizes.keys[k].value);
        print(line);
    }
    for k, j in by_value_desc(highs) {
        if j >= 25 { break; }
        line.clear();
        format(line, "  entities ", key_text(highs, highs.keys[k]), ": ");
        n0(line, highs.keys[k].value);
        print(line);
    }
    return 0;
}

// ---- hash-hunt <root> <hash> <subs> ----

fn cmd_hash_hunt(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    var named = Tally { .. };
    var unnamed = Tally { .. };
    var untagged = Tally { .. };
    var key: u8[>..] = [];
    for e, i in ix.entries {
        if is_model(i) {
            key.clear();
            format(key, e.tag, ":", e.sub);
            add(named, key);
        }
        if e.tag.len == 0 && e.kind == carve::Kind.Resource { add(unnamed, e.sub); }
        if e.tag.len == 0 {
            key.clear();
            format(key, kind_name(e.kind), "/", e.sub);
            add(untagged, key);
        }
    }
    var line: u8[>..] = [];
    line.append("subs of named models: ");
    for k in named.keys.len {
        if k > 0 { line.push(' '); }
        format(line, key_text(named, named.keys[k]), "=", named.keys[k].value);
    }
    print(line);
    line.clear();
    line.append("subs of unnamed resources: ");
    for k, j in by_value_desc(unnamed) {
        if j >= 12 { break; }
        if j > 0 { line.push(' '); }
        format(line, key_text(unnamed, unnamed.keys[k]), "=", unnamed.keys[k].value);
    }
    print(line);
    let target, target_ok = fields_hex32(a[2]);
    if !target_ok { return not_a_number(a[2]); }
    let subs = split(a[3], ',');
    line.clear();
    line.append("kinds of untagged entries: ");
    for k, j in by_value_desc(untagged) {
        if j >= 10 { break; }
        if j > 0 { line.push(' '); }
        format(line, key_text(untagged, untagged.keys[k]), "=", untagged.keys[k].value);
    }
    print(line);

    var pool: i64[>..] = [];
    for e, i in ix.entries {
        if e.kind != carve::Kind.Resource && e.kind != carve::Kind.RageObj { continue; }
        let untagged_hit = e.tag.len == 0 && (fields_has_part(subs, e.sub) || fields_has_part(subs, kind_name(e.kind)));
        if fields_has_part(subs, e.tag) || untagged_hit { pool.push(i); }
    }
    print("searching ", pool.len, " resources");
    var found = 0;
    for i in pool {
        if found >= 3 { break; }
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        if !load_res(i, false, sys, gfx) { continue; }
        var o = 0;
        while o + 4 <= sys.len {
            if bytes::u32le(sys, o) == target {
                found++;
                line.clear();
                format(line, "hit ", archive_of(i), " 0x");
                hex(line, ix.entries[i].offset);
                format(line, " sub ", ix.entries[i].sub, " sys ", sys.len, " at +0x");
                hex(line, o as u64);
                print(line);
                var k = 0;
                while k < 0x60 && k + 16 <= sys.len {
                    line.clear();
                    line.append("  +0x");
                    hex(line, k as u64, 2);
                    line.append(": ");
                    fields_words(line, sys, k, 4);
                    print(line);
                    k += 16;
                }
                break;
            }
            o += 4;
        }
    }
    return 0;
}

// ---- tag-stats <root> ----

fn fields_tag_key(i: i64) -> const u8[:] { if ix.entries[i].tag.len == 0 { "(none)" } else { tag_of(i) } }

fn cmd_tag_stats(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    var groups = Tally { .. };
    for e, i in ix.entries { add(groups, fields_tag_key(i)); }
    var line: u8[>..] = [];
    for k in by_value_desc(groups) {
        let tag = key_text(groups, groups.keys[k]);
        line.clear();
        line.append("  ");
        align(line, tag, -8);
        line.push(' ');
        align(line, str(groups.keys[k].value), 8);
        line.append("  e.g. ");
        var shown = 0;
        for e, i in ix.entries {
            if shown == 3 { break; }
            if fields_tag_key(i) != tag { continue; }
            if shown > 0 { line.append(", "); }
            line.append(name_of(i));
            shown++;
        }
        print(line);
    }
    var first = dictionary<u32, i64> {};
    for e, i in ix.entries {
        if e.tag.len == 0 { continue; }
        let h = hashing::joaat(name_of(i));
        if !first.contains(h) { first.insert(h, i); }
    }
    let probes: u32[3] = [0x4bf5cd37, 0x89f75ed5, 0x44a79688];
    for h in probes {
        line.clear();
        line.append("  0x");
        hex(line, h, 8);
        let hit = first.get(h);
        if hit {
            line.append(" = ");
            fields_display(line, hit);
            format(line, " in ", archive_of(hit));
        } else {
            line.append(" not named");
        }
        print(line);
    }
    return 0;
}

// ---- lod-stats <root> ----

fn cmd_lod_stats(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    lookup();
    var dictionaries = 0;
    var models = 0;
    var archetype_files = 0;
    for e in ix.entries {
        if e.child_count > 0 { dictionaries++; }
        models += e.child_count;
        if e.arch_count > 0 { archetype_files++; }
    }
    var line: u8[>..] = [];
    line.append("dictionaries: ");
    n0(line, dictionaries);
    line.append(" (");
    n0(line, models);
    line.append(" models), archetype files: ");
    n0(line, archetype_files);
    print(line);
    line.clear();
    line.append("lookup: ");
    n0(line, ml.models.count);
    line.append(" models, ");
    n0(line, ml.archetypes.count);
    line.append(" archetypes");
    print(line);
    let probes: u32[3] = [0x4bf5cd37, 0x44a79688, 0x89f75ed5];
    for h in probes {
        line.clear();
        line.append("  0x");
        hex(line, h, 8);
        var nm: u8[>..] = [];
        if model_name(h, nm) {
            format(line, " -> ", nm, " lod ");
            let d = ml.archetypes.get(h);
            netf(line, if d { d.lod_distance } else { 0.0 });
        } else {
            line.append(" missing");
        }
        print(line);
    }
    return 0;
}

// ---- near-blocks <root> <x> <y> ----

struct FieldsNear { entry: i64, d: f32 }

fn cmd_near_blocks(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let x, x_ok = parse_f32(a[2]);
    if !x_ok { return not_a_number(a[2]); }
    let y, y_ok = parse_f32(a[3]);
    if !y_ok { return not_a_number(a[3]); }
    let p = float2 { x, y };
    var near: FieldsNear[>..] = [];
    for e, i in ix.entries {
        if tag_of(i) == "mp" && index::has_bounds(e) && e.bounds.w < 300.0 { near.push(FieldsNear { entry: i, d: distance2(bounds_xy(i), p) }); }
    }
    stable_sort(near) { l, r => fields_float_less(l.d, r.d) };
    var line: u8[>..] = [];
    for n, j in near {
        if j >= 8 { break; }
        let b = ix.entries[n.entry].bounds;
        line.clear();
        align(line, name_of(n.entry), -40);
        line.append(" (");
        fixed(line, b.x, 0);
        line.append(", ");
        fixed(line, b.y, 0);
        line.append(", ");
        fixed(line, b.z, 0);
        line.append(") r ");
        fixed(line, b.w, 0);
        print(line);
    }
    return 0;
}

// ---- dict-pairing <root> <dict> <archetypes> ----

// Six floats as "{a:F3},{b:F3},{c:F3} .. {d:F3},{e:F3},{f:F3}".
fn fields_box(out: u8[>..]&, r: carve::Res, lo: i64, hi: i64) {
    for k in 3 {
        if k > 0 { out.push(','); }
        fixed(out, r.f32at(lo + 4 * k), 3);
    }
    out.append(" .. ");
    for k in 3 {
        if k > 0 { out.push(','); }
        fixed(out, r.f32at(hi + 4 * k), 3);
    }
}

struct FieldsSpan { at: i64, len: i64 }

fn cmd_dict_pairing(a: const u8[:][:]) -> i32 {
    load_index(a[1]);
    let di = find_where(a[2]);
    if di < 0 { return not_indexed(a[2]); }
    var dsys: u8[>..] = [];
    var dgfx: u8[>..] = [];
    if !load_res(di, false, dsys, dgfx) { return unreadable(di); }
    let dict = carve::Res { sys: dsys, gfx: dgfx };
    let ai = find_where(a[3]);
    if ai < 0 { return not_indexed(a[3]); }
    var asys: u8[>..] = [];
    var agfx: u8[>..] = [];
    if !load_res(ai, false, asys, agfx) { return unreadable(ai); }
    let arch = carve::Res { sys: asys, gfx: agfx };
    var fields: FieldRow[>..] = [];
    if !read_fields(arch, fields) { return no_fields(ai); }
    let f, has_f = field_of(fields, world::ARCHETYPE_FIELD);
    if !has_f { return no_field(ai, world::ARCHETYPE_FIELD); }

    // Dictionary<uint, string>: a repeated key overwrites in place.
    var keys: u32[>..] = [];
    var spans: FieldsSpan[>..] = [];
    var text: u8[>..] = [];
    var row_of = dictionary<u32, i64> {};
    var b = f.offset;
    while b + 0xb8 <= f.offset + f.size {
        let h = arch.u32at(b + 0x74);
        let at = text.len;
        fields_box(text, arch, b + 0x40, b + 0x4c);
        let span = FieldsSpan { at: at, len: text.len - at };
        let row = row_of.get(h);
        if row {
            spans[row] = span;
        } else {
            row_of.insert(h, keys.len);
            keys.push(h);
            spans.push(span);
        }
        b += 0xb8;
    }

    var kids: model::DictChild[>..] = [];
    if !model::drawable_dictionary(dict, kids) { return fail(str(display_of(di), " is not a drawable dictionary.")); }
    var line: u8[>..] = [];
    var bx: u8[>..] = [];
    for c in kids {
        let d = c.drawable;
        bx.clear();
        fields_box(bx, dict, d + 0x30, d + 0x40);
        line.clear();
        line.append("slot hash 0x");
        hex(line, c.hash, 8);
        line.append(" @0x");
        fields_hex_int(line, d);
        format(line, ": box ", bx);
        print(line);
        line.clear();
        line.append("    archetype of slot hash: ");
        let own = row_of.get(c.hash);
        if own { line.append(text[spans[own].at..spans[own].at + spans[own].len]); } else { line.append("not in this file"); }
        print(line);
        line.clear();
        line.append("    archetypes with identical box: ");
        var shown = 0;
        for h, k in keys {
            if text[spans[k].at..spans[k].at + spans[k].len] != bx { continue; }
            if shown > 0 { line.append(", "); }
            line.append("0x");
            hex(line, h, 8);
            shown++;
        }
        print(line);
    }
    return 0;
}
