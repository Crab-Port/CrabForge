// Naming one carved resource: its own "<name>.#<tag>", or what its
// contents show it to be (texture dictionary, map placement, archetype
// definitions, drawable dictionary). One entry per call, with no state
// shared between calls, so a worker thread can run it.

import std;
import vec;
import dictionary;
import core.carve.kind;
import core.carve.carver;
import core.carve.resource;
import core.hashing.joaat;
import core.world.map_placement;
import core.world.archetype_defs;
import core.model.drawable_tree;
import core.model.texture_dictionary;
import core.index.asset_category;
import core.index.game_index;
namespace index;

// DrawableTree.Dictionary as index rows. Appends nothing unless the
// resource is a drawable dictionary.
fn drawable_dictionary(r: carve::Res, out: Child[>..]&) -> bool {
    var kids: model::DictChild[>..] = [];
    if !model::drawable_dictionary(r, kids) { return false; }
    for k in kids {
        // A system-page offset, under 2^28, so it always fits.
        if k.drawable >= 0 && k.drawable <= 0x7fffffff { out.push(Child { hash: k.hash, drawable: k.drawable as i32 }); }
    }
    return true;
}

// What naming found for one entry. Text and runs live in the Naming the
// row was appended to. A placement row gets its name from
// name_placements once every model of the archive is known.
struct Named {
    entry: i64,
    name_at: i64,
    name_len: i64,
    tag: u8[..2],
    skel: Category,
    has_skel: bool,
    placement: bool,
    interior: bool,
    bounds: float4,
    first_ref: i64,            // distinct archetype hashes the placement uses
    ref_count: i64,
    first_child: i64,
    child_count: i64,
    first_arch: i64,
    arch_count: i64,
}

root struct Naming {
    rows: Named[>..] = [],
    text: u8[>..] = [],
    refs: u32[>..] = [],
    children: Child[>..] = [],
    archetypes: world::ArchetypeDef[>..] = [],
}

fn set_name(out: Naming&, row: Named&, prefix: const u8[:], offset: u64) {
    row.name_at = out.text.len;
    out.text.append(prefix);
    format_uint(out.text, offset, 16);
    row.name_len = out.text.len - row.name_at;
}

// Names entry `index` (carved entry `e`, whose streams are rows of
// `table`) of the archive at `path`. False when it cannot be read or
// nothing names it; a row is appended to `out` otherwise.
fn name_entry(path: const u8[:], index: i64, e: carve::Entry, table: const carve::ZStream[:], out: Naming&) -> bool {
    if e.first < 0 || e.count < 0 || e.first + e.count > table.len { return false; }
    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    if !carve::load(path, table[e.first..e.first + e.count], sys, gfx, false) { return false; }
    let r = carve::Res { sys: sys, gfx: gfx };
    var row = Named { entry: index, .. };

    let nm, tg = carve::find_resource_name(sys);
    if nm.len > 0 {
        row.name_at = out.text.len;
        row.name_len = nm.len;
        out.text.append(nm);
        row.tag.append(tg);
        if tg == "ft" { row.skel, row.has_skel = vehicle_from_skeleton(sys, nm); }
        if tg == "dr" {
            let first = out.children.len;
            if drawable_dictionary(r, out.children) && out.children.len - first > 1 {
                row.first_child = first;
                row.child_count = out.children.len - first;
            } else {
                out.children.resize(first);
            }
        }
        out.rows.push(row);
        return true;
    }

    let td, td_count, is_td = model::probe_texture_dictionary(sys);
    if is_td {
        row.name_at = out.text.len;
        row.name_len = td.len;
        out.text.append(td);
        row.tag.append("td");
        out.rows.push(row);
        return true;
    }

    var mp = world::MapPlacement { .. };
    let first_arch = out.archetypes.len;
    let first_child = out.children.len;
    if world::parse_placement(r, mp) {
        row.placement = true;
        row.interior = world::is_interior(mp);
        row.bounds = world::bounds(mp);
        row.first_ref = out.refs.len;
        var seen = dictionary<u32, bool> {};
        for x in mp.entities {
            if seen.insert(x.archetype, true) { out.refs.push(x.archetype); }
        }
        row.ref_count = out.refs.len - row.first_ref;
        if world::parse_archetype_defs(r, out.archetypes) {
            row.first_arch = first_arch;
            row.arch_count = out.archetypes.len - first_arch;
        }
    } else if world::parse_archetype_defs(r, out.archetypes) {
        set_name(out, row, "archetypes_", e.offset);
        row.tag.append("at");
        row.first_arch = first_arch;
        row.arch_count = out.archetypes.len - first_arch;
    } else if drawable_dictionary(r, out.children) {
        set_name(out, row, "drawables_", e.offset);
        row.tag.append("dd");
        row.first_child = first_child;
        row.child_count = out.children.len - first_child;
    } else {
        out.children.resize(first_child);
        return false;
    }
    out.rows.push(row);
    return true;
}

let GENERIC_PREFIXES = ["prop_", "mint_", "p_", "v_", "cvar_", "w_", "veg_", "lo_", "decal_", "td_"];

struct TextSpan { at: i64, len: i64 }

// The name up to its third '_'.
fn first_three_parts(n: const u8[:]) -> const u8[:] {
    var seen = 0;
    for c, i in n {
        if c == '_' {
            seen++;
            if seen == 3 { return n[..i]; }
        }
    }
    return n;
}

// Placements are named after the models they place: the most common
// three-part prefix among the non-generic model names (or all of them),
// ties going to the ordinally smallest, then the entry offset in hex.
fn placement_name(out: Naming&, row: Named&, models: dictionary<u32, TextSpan>&, offset: u64) {
    var names: const u8[:][>..] = [];
    for h in out.refs[row.first_ref..row.first_ref + row.ref_count] {
        let s = models.get(h);
        if s { names.push(out.text[s.at..s.at + s.len]); }
    }
    var specific = 0;
    for n in names { if !starts_any(n, GENERIC_PREFIXES) { specific++; } }
    var prefixes: const u8[:][>..] = [];
    for n in names {
        if specific > 0 && starts_any(n, GENERIC_PREFIXES) { continue; }
        prefixes.push(first_three_parts(n));
    }
    sort(prefixes) { a, b => compare(a, b) < 0 };
    var best = -1;
    var best_run = 0;
    var i = 0;
    while i < prefixes.len {
        var j = i + 1;
        while j < prefixes.len && prefixes[j] == prefixes[i] { j++; }
        if j - i > best_run { best = i; best_run = j - i; }
        i = j;
    }

    row.name_at = out.text.len;
    if best >= 0 {
        out.text.append(prefixes[best]);
        out.text.push('_');
    } else {
        out.text.append("placement_");
    }
    format_uint(out.text, offset, 16);
    row.name_len = out.text.len - row.name_at;
}

// Names the placement rows, once every row of the archive is in.
fn name_placements(out: Naming&, entries: const carve::Entry[:]) {
    var any = false;
    for r in out.rows { if r.placement { any = true; } }
    if !any { return; }
    var models = dictionary<u32, TextSpan> {};
    for r in out.rows {
        if r.tag == "dr" || r.tag == "ft" {
            let h = hashing::joaat(out.text[r.name_at..r.name_at + r.name_len]);
            if !models.contains(h) { models.insert(h, TextSpan { at: r.name_at, len: r.name_len }); }
        }
    }
    for &r in out.rows {
        if !r.placement { continue; }
        placement_name(out, r, models, entries[r.entry].offset);
        r.tag.append(if r.interior { "it" } else { "mp" });
    }
}
