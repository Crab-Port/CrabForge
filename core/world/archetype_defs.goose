// Archetype definitions (#ytyp-style records in a PSO field): each model's
// name hash, LOD distance and bounding radius.

import std;
import dictionary;
import core.carve.carver;
import core.carve.resource;
import core.world.map_placement;
namespace world;

struct ArchetypeDef { name: u32, lod_distance: f32, radius: f32 }

let ARCHETYPE_FIELD: u32 = 0x82d6fc83;
let ARCHETYPE_RECORD_SIZE = 0xb8;

// Appends the records to `out`; false when the resource has none.
fn parse_archetype_defs(r: carve::Res, out: ArchetypeDef[>..]&) -> bool {
    var fields = dictionary<u32, Field> {};
    if !read_fields(r, fields) { return false; }
    let f = fields.get(ARCHETYPE_FIELD);
    guard f else { return false; }
    if f.size == 0 || f.size % ARCHETYPE_RECORD_SIZE != 0 { return false; }
    for k in f.size / ARCHETYPE_RECORD_SIZE {
        let b = f.offset + k * ARCHETYPE_RECORD_SIZE;
        out.push(ArchetypeDef { name: r.u32at(b + 0x74), lod_distance: r.f32at(b + 0x38), radius: r.f32at(b + 0x64) });
    }
    return true;
}
