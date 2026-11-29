// Geometry records: a vertex buffer whose blob parses, and at +0x38 a
// holder pointing at an index buffer (one without a blob). Found by
// scanning the system page rather than walking the drawable's tree, so
// fragments and odd layouts work too.

import std;
import dictionary;
import core.carve.resource;
import core.model.mesh_blob;
namespace model;

struct Geometry { vertex_buffer: i64, index_buffer: i64, record_off: i64 }

fn find_geometries(r: carve::Res, bufs: const GfxBuffer[:], out: Geometry[>..]&) {
    var by_struct = dictionary<i64, i64> {};
    for b, i in bufs { by_struct.insert(b.struct_off, i); }

    fn target(ptr: u64) -> i64 {
        let o = r.sys_off(ptr);
        if o < 0 { return -1; }
        let idx = by_struct.get(o);
        return if idx { idx } else { -1 };
    }

    // C# kept the first record per vertex buffer, ordered by vertex buffer.
    var first = dictionary<i64, bool> {};
    let start = out.len;
    var off = 0;
    while off + 0x40 <= r.sys.len {
        let vb = target(r.u64at(off));
        if vb >= 0 && bufs[vb].has_blob && !first.contains(vb) {
            let holder = r.sys_off(r.u64at(off + 0x38));
            if holder >= 0 {
                let ib = target(r.u64at(holder));
                if ib >= 0 && !bufs[ib].has_blob {
                    first.insert(vb, true);
                    out.push(Geometry { vertex_buffer: vb, index_buffer: ib, record_off: off });
                }
            }
        }
        off += 8;
    }
    sort(out[start..]) { a, b => a.vertex_buffer < b.vertex_buffer };
}
