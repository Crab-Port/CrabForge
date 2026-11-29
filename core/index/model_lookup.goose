// Which index entry holds the model an archetype hash names (a drawable
// dictionary child, a drawable or a fragment), and every archetype
// definition by name.

import std;
import dictionary;
import core.hashing.joaat;
import core.world.map_placement;
import core.world.archetype_defs;
import core.index.game_index;
namespace index;

// Row `entry` of the index; with `has_drawable`, child `drawable` (a
// system-page offset) of that drawable dictionary.
struct ModelRef { entry: i64, drawable: i32 = 0, has_drawable: bool = false }

root struct ModelLookup {
    models: dictionary<u32, ModelRef> = dictionary<u32, ModelRef> {},
    archetypes: dictionary<u32, world::ArchetypeDef> = dictionary<u32, world::ArchetypeDef> {},
}

// The first claim to a hash wins: dictionary children, then drawables
// without children, then fragments, each in index order.
fn build_model_lookup(ml: ModelLookup&, ix: Index&) {
    ml.models.clear();
    ml.archetypes.clear();
    for e, i in ix.entries {
        for c in children_of(ix, e) {
            if !ml.models.contains(c.hash) { ml.models.insert(c.hash, ModelRef { entry: i, drawable: c.drawable, has_drawable: true }); }
        }
        for d in archetypes_of(ix, e) {
            if !ml.archetypes.contains(d.name) { ml.archetypes.insert(d.name, d); }
        }
    }
    for e, i in ix.entries {
        if e.tag == "dr" && e.child_count == 0 { claim(ml, ix, e, i); }
    }
    for e, i in ix.entries {
        if e.tag == "ft" { claim(ml, ix, e, i); }
    }
}

fn claim(ml: ModelLookup&, ix: Index&, e: Entry, i: i64) {
    let h = hashing::joaat(name(ix, e));
    if !ml.models.contains(h) { ml.models.insert(h, ModelRef { entry: i, .. }); }
}

// "name", or "name:<drawable in hex>" for a dictionary child.
fn model_ref_name(out: u8[>..]&, ix: Index&, r: ModelRef) {
    out.append(name(ix, ix.entries[r.entry]));
    if r.has_drawable {
        out.push(':');
        format_uint(out, r.drawable as! u32, 16);
    }
}

fn lod_distance(ml: ModelLookup&, e: world::MapEntity) -> f32 {
    if e.lod_distance > 0.0 { return e.lod_distance; }
    let d = ml.archetypes.get(e.archetype);
    if d && d.lod_distance > 0.0 { return d.lod_distance; }
    return 0.0;
}

fn is_lod_name(text: const u8[:]) -> bool {
    var lo: u8[>..] = [];
    lo.append(text);
    to_lower(lo);
    return find(lo, "_lod") >= 0 || find(lo, "slod") >= 0 || starts_with(lo, "lod_");
}

// A dictionary child's ":<hex>" suffix cannot add "_lod", "slod" or a
// "lod_" prefix, so the entry name alone decides.
fn is_lod_parent(ml: ModelLookup&, ix: Index&, e: world::MapEntity) -> bool {
    if world::has_lod_level(e) { return world::is_lod(e); }
    if e.child_lod_distance > 0.0 { return true; }
    let m = ml.models.get(e.archetype);
    if m { return is_lod_name(name(ix, ix.entries[m.entry])); }
    return false;
}

fn model_radius(ml: ModelLookup&, archetype: u32) -> f32, bool {
    let d = ml.archetypes.get(archetype);
    if d && d.radius > 0.0 { return d.radius, true; }
    return 0.0, false;
}
