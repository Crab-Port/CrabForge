// Per-vertex normals for lighting: the mesh's own when they mostly agree
// with its winding, face normals accumulated per vertex otherwise.

import std;
import vec;
import core.model.mesh;
namespace model;

fn normalized(v: float3) -> float3 { v / sqrt(dot(v, v)) }

fn safe_normalize(v: float3) -> float3 { if dot(v, v) > 1e-20 { normalized(v) } else { float3 { 0.0, 0.0, 1.0 } } }

// C# MeshNormals.Compute: appends one normal per vertex of `m` to `out`.
fn mesh_normals(s: const MeshSet&, m: const Mesh&, out: float3[>..]&) {
    let vc = m.vertex_count;
    let pos = positions_of(s, m);
    let idx = indices_of(s, m);
    let base = out.len;
    out.resize(base + vc, float3_0);
    let faces = out[base..];
    var t = 0;
    while t + 2 < idx.len {
        let a = idx[t] as i64; let b = idx[t + 1] as i64; let c = idx[t + 2] as i64;
        t += 3;
        if a >= vc || b >= vc || c >= vc { continue; }
        let f = cross(pos[b] - pos[a], pos[c] - pos[a]);
        faces[a] += f;
        faces[b] += f;
        faces[c] += f;
    }

    if m.has_normals {
        let given = normals_of(s, m);
        var agree = 0;
        var total = 0;
        var i = 0;
        while i < vc && total < 4000 {
            if dot(faces[i], faces[i]) >= 1e-20 {
                total++;
                if dot(faces[i], given[i]) > 0.0 { agree++; }
            }
            i += max(1, vc / 4000);
        }
        if total > 0 && agree * 10 >= total * 7 {
            for &f, k in faces {
                let n = given[k];
                f = if dot(n, n) > 1e-12 { normalized(n) } else { safe_normalize(f) };
            }
            return;
        }
    }
    for &f in faces { f = safe_normalize(f); }
}
