// The drawable structure itself: a drawable dictionary's children, and a
// drawable's shader group and LOD model collections.

import std;
import dictionary;
import core.carve.resource;
namespace model;

let SHADER_GROUP_OFFSET = 0x10;
let LOD_OFFSET = 0x50;
let MAX_DICTIONARY = 8192;

struct DictChild { hash: u32, drawable: i64 }

fn is_drawable(r: carve::Res, d: i64) -> bool {
    d >= 0 && d + LOD_OFFSET + 0x20 <= r.sys.len
        && r.sys_off(r.u64at(d + SHADER_GROUP_OFFSET)) >= 0
        && r.sys_off(r.u64at(d + LOD_OFFSET)) >= 0
}

// Appends the children of a drawable dictionary (hash, drawable offset);
// false (nothing appended) when the page is not one.
fn drawable_dictionary(r: carve::Res, out: DictChild[>..]&) -> bool {
    if r.sys.len < 0x40 { return false; }
    let n = r.u16at(0x28) as i64;
    if n == 0 || n > MAX_DICTIONARY || n != r.u16at(0x2a) || n != r.u16at(0x38) || n != r.u16at(0x3a) { return false; }
    let hashes = r.sys_off(r.u64at(0x20));
    let items = r.sys_off(r.u64at(0x30));
    if hashes < 0 || items < 0 { return false; }
    if hashes + 4 * n > r.sys.len || items + 8 * n > r.sys.len { return false; }
    for k in n {
        let d = r.sys_off(r.u64at(items + 8 * k));
        if d < 0 || !is_drawable(r, d) { return false; }
    }
    for k in n { out.push(DictChild { hash: r.u32at(hashes + 4 * k), drawable: r.sys_off(r.u64at(items + 8 * k)) }); }
    return true;
}

// The drawable's shader group offset, or -1.
fn shader_group(r: carve::Res, d: i64) -> i64 { r.sys_off(r.u64at(d + SHADER_GROUP_OFFSET)) }

// Adds the geometry structs of one LOD (0 = high) of a drawable to the
// set `out` (pass an empty one); false when the LOD has none.
fn geometry_structs(r: carve::Res, d: i64, out: dictionary<i64, bool>&, lod: i64 = 0) -> bool {
    if lod < 0 || lod > 3 { return false; }
    let collection = r.sys_off(r.u64at(d + LOD_OFFSET + 8 * lod));
    if collection < 0 || collection + 0x10 > r.sys.len { return false; }
    let models = r.sys_off(r.u64at(collection));
    if models < 0 { return false; }
    let count = r.u16at(collection + 8) as i64;
    var found = false;
    var k = 0;
    while k < count && models + 8 * k + 8 <= r.sys.len {
        let m = r.sys_off(r.u64at(models + 8 * k));
        k++;
        if m < 0 || m + 0x18 > r.sys.len { continue; }
        let geoms = r.sys_off(r.u64at(m + 8));
        if geoms < 0 { continue; }
        let n = r.u16at(m + 0x10) as i64;
        var j = 0;
        while j < n && geoms + 8 * j + 8 <= r.sys.len {
            let g = r.sys_off(r.u64at(geoms + 8 * j));
            if g >= 0 { out.insert(g, true); found = true; }
            j++;
        }
    }
    return found;
}
