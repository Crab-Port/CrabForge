// PS09 pipeline cache: the driver's blob of compiled RDNA2 shaders.
//
// Layout, as far as RageForge reads it: a 0x80-byte header with the cache
// id and driver strings and four table counts, then the graphics PSO table
// (0x70 bytes each), the compute PSO table (0x18), the metadata index (8),
// the shader table (offset, size), a metadata blob, and the code region.
// The code region's start is found by probing for the shader prologue near
// where the tables say it should be.
//
// C# read past the end as 0 but threw on a negative offset; here a negative
// metadata offset makes the parse fail the same way, and nothing aborts.

import std;
import core.bytes;
import core.shaders.rdna2;
namespace shaders;

enum ShaderStage { Compute, Pixel, Vertex, Mesh, RayTracing, Unknown }

struct ShaderBinding { kind: u8[..8], offset: u32, slot: u32, dwords: u32 }

struct Threads { x: i64, y: i64, z: i64 }

// Bindings live in the cache's `bindings` array, from `binding_first` on.
struct ShaderEntry {
    index: i64,
    code_offset: i64,
    code_size: i64,
    stage: ShaderStage,
    instruction_count: i64,
    pso_hash: u64,
    has_threads: bool,
    threads: Threads,
    binding_first: i64,
    binding_count: i64,
}

root struct Ps09Cache {
    raw: const u8[:],
    id: u8[..32] = [],
    driver: u8[..32] = [],
    graphics_psos: i64 = 0,
    compute_psos: i64 = 0,
    code_base: i64 = 0,
    shaders: ShaderEntry[>..] = [],
    bindings: ShaderBinding[>..] = [],
}

// What the PSO tables say about one shader; the first table to mention it wins.
struct Meta {
    set: bool,
    compute: bool,
    has_threads: bool,
    threads: Threads,
    has_bind: bool,
    bind: u32,
    hash: u64,
}

fn stage_tag(e: ShaderEntry) -> const u8[:] {
    match e.stage {
        Compute => "CS", Pixel => "PS", Vertex => "VS", Mesh => "NGG", RayTracing => "RT", Unknown => "??",
    }
}

fn stage_name(s: ShaderStage) -> const u8[:] {
    match s {
        Compute => "Compute", Pixel => "Pixel", Vertex => "Vertex", Mesh => "Mesh", RayTracing => "RayTracing",
        Unknown => "Unknown",
    }
}

// C#'s {v:N0}: digits grouped by thousands with commas.
fn format_grouped(out: u8[>..]&, v: i64) {
    var digits: u8[>..] = [];
    format(digits, v);
    let lead = if v < 0 { 1 } else { 0 };
    for c, k in digits {
        if k > lead && (digits.len - k) % 3 == 0 { out.push(','); }
        out.push(c);
    }
}

fn pad_left(out: u8[>..]&, s: const u8[:], n: i64) {
    for k in n - s.len { out.push(' '); }
    out.append(s);
}

fn display(e: ShaderEntry) -> u8[>..] {
    var size: u8[>..] = [];
    format_grouped(size, e.code_size);
    var out: u8[>..] = [];
    out.push('#');
    format_int(out, e.index, 10, 5, '0');
    format(out, " ", stage_tag(e), " ");
    pad_left(out, size, 7);
    out.append(" B  ");
    format_int(out, e.instruction_count, 10, 5);
    out.append(" insn");
    return out;
}

fn has_magic(b: const u8[:]) -> bool { b.len >= 4 && b[..4] == "PS\0\t" }

fn code(c: Ps09Cache&, e: ShaderEntry) -> const u8[:] {
    let start = c.code_base + e.code_offset;
    if start < 0 || start >= c.raw.len { return c.raw[0..0]; }
    return c.raw[start..start + min(e.code_size, c.raw.len - start)];
}

fn shader_bindings(c: Ps09Cache&, e: ShaderEntry) -> const ShaderBinding[:] {
    c.bindings[e.binding_first..e.binding_first + e.binding_count]
}

// A u32 field read the way C# read it: past the end is 0, before the start
// is a fault.
fn u32_at(raw: const u8[:], o: i64, bad: bool&) -> u32 {
    if o < 0 { bad = true; return 0; }
    return bytes::u32le(raw, o);
}

fn int_at(raw: const u8[:], o: i64) -> i64 { bytes::u32le(raw, o) as! i32 }

// Encoding.ASCII.GetString(...).Trim() of the bytes before the first NUL.
fn cstr(out: u8[..32]&, b: const u8[:]) {
    let s = bytes::cstr_at(b, 0);
    var lo = 0;
    var hi = s.len;
    while lo < hi && is_space(s[lo]) { lo++; }
    while hi > lo && is_space(s[hi - 1]) { hi--; }
    for c in s[lo..hi] { out.push(if c >= 0x80 { '?' } else { c }); }
}

// char.IsWhiteSpace over ASCII, which counts the 0x1c-0x1f separators too.
fn is_space(c: u8) -> bool { c == ' ' || (c >= 0x09 && c <= 0x0d) || (c >= 0x1c && c <= 0x1f) }

fn binding_kind(v: u32) -> const u8[:] {
    match v { 0x0300 => "SRV", 0x0302 => "CBV", 0x0303 => "UAV", 0x0401 => "TABLE", 0x0002 => "SAMPLER", _ => "DESC" }
}

fn locate_code_base(raw: const u8[:], expected: i64) -> i64 {
    for delta in [0, -0x10000, 0x10000, -0x20000, 0x20000] {
        let cand = expected + delta;
        if cand >= 0 && cand + 0x28 <= raw.len
            && (bytes::u32le(raw, cand + 0x18) == 0xd5800000 || bytes::u32le(raw, cand + 0x24) == 0xbfa00003) {
            return cand;
        }
    }
    return clamp(expected, 0, raw.len);
}

// Fills `c` from `raw`, which it keeps viewing; false, with `c` empty, if
// this is not a PS09 cache or its tables do not fit.
fn parse_ps09(c: Ps09Cache&, raw: const u8[:]) -> bool {
    c.raw = raw;
    if fill(c, raw) { return true; }
    c.shaders.clear();
    c.bindings.clear();
    c.id = [];
    c.driver = [];
    c.graphics_psos = 0;
    c.compute_psos = 0;
    c.code_base = 0;
    return false;
}

fn fill(c: Ps09Cache&, raw: const u8[:]) -> bool {
    c.shaders.clear();
    c.bindings.clear();
    c.id = [];
    c.driver = [];
    if raw.len < 0x80 || !has_magic(raw) { return false; }

    let c0 = int_at(raw, 0x50);
    let c1 = int_at(raw, 0x54);
    let c2 = int_at(raw, 0x58);
    let c3 = int_at(raw, 0x5c);
    if c0 < 0 || c1 < 0 || c2 < 0 || c3 < 0 || 0x80 + c0 * 0x70 + c1 * 0x18 + (c2 + c3) * 8 > raw.len {
        return false;
    }
    let off_c0 = 0x80;
    let off_c1 = off_c0 + c0 * 0x70;
    let off_c2 = off_c1 + c1 * 0x18;
    let off_c3 = off_c2 + c2 * 8;
    let off_meta = off_c3 + c3 * 8;
    // C# added the metadata size in 32-bit ints, wrapping.
    let expected: i64 = ((off_meta as! u32) + bytes::u32le(raw, 0x60)) as! i32;
    let code_base = locate_code_base(raw, expected);
    let nmeta = c2 as u32;
    var bad = false;

    // Only shaders 0..c3 are ever looked up, so other keys are dropped.
    var meta: Meta[>..] = [];
    push_n(meta, default<Meta>(), c3);
    for i in c1 {
        let p = off_c1 + i * 0x18;
        if p + 0x18 > raw.len { break; }
        let shader = int_at(raw, p + 16);
        let m_rsrc = bytes::u32le(raw, p + 8);
        var has_threads = false;
        var threads = Threads { 0, 0, 0 };
        if m_rsrc < nmeta {
            let mo = int_at(raw, off_c2 + (m_rsrc as i64) * 8);
            let xy = u32_at(raw, off_meta + mo + 12, bad);
            let z = u32_at(raw, off_meta + mo + 16, bad);
            if bad { return false; }
            threads = Threads { xy & 0xffff, xy >> 16, z & 0xffff };
            has_threads = threads.x > 0 && threads.x <= 1024 && threads.y > 0 && threads.y <= 1024
                && threads.z > 0 && threads.z <= 1024;
            if !has_threads { threads = Threads { 0, 0, 0 }; }
        }
        let cs_bind = bytes::u32le(raw, p + 20);
        if shader >= 0 && shader < c3 && !meta[shader].set {
            meta[shader] = Meta { set: true, compute: true, has_threads: has_threads, threads: threads,
                                  has_bind: cs_bind < nmeta, bind: cs_bind, hash: bytes::u64le(raw, p) };
        }
    }
    for i in c0 {
        let p = off_c0 + i * 0x70;
        if p + 0x70 > raw.len { break; }
        for slot in 7 {
            let shader = bytes::u32le(raw, p + 0x38 + slot * 8);
            let bind = bytes::u32le(raw, p + 0x3c + slot * 8);
            if shader != 0xffffffff && shader < c3 && !meta[shader].set {
                meta[shader] = Meta { set: true, compute: false, has_threads: false, threads: Threads { 0, 0, 0 },
                                      has_bind: bind < nmeta, bind: bind, hash: bytes::u64le(raw, p) };
            }
        }
    }

    for i in c3 {
        let so = int_at(raw, off_c3 + i * 8);
        let ss = min(bytes::u32le(raw, off_c3 + i * 8 + 4) as i64, 0x7fffffff);
        let at = code_base + so;
        let body = if so >= 0 && at >= 0 && at < raw.len { raw[at..at + min(ss, raw.len - at)] } else { raw[0..0] };
        let auto, insns = classify(body);
        let m = meta[i];

        let first = c.bindings.len;
        if m.has_bind && m.bind < nmeta {
            let mo = int_at(raw, off_c2 + (m.bind as i64) * 8);
            let ms = int_at(raw, off_c2 + (m.bind as i64) * 8 + 4);
            let start = off_meta + mo;
            let end = min(raw.len, start + ms);
            var k = start;
            while k + 32 <= end {
                if u32_at(raw, k, bad) == 0x41 {
                    var kind: u8[..8] = [];
                    kind.append(binding_kind(bytes::u32le(raw, k + 4)));
                    c.bindings.push(ShaderBinding { kind: kind, offset: bytes::u32le(raw, k + 8),
                                                    slot: bytes::u32le(raw, k + 12), dwords: bytes::u32le(raw, k + 16) });
                    k += 32;
                } else {
                    k += 4;
                }
                if bad { return false; }
            }
        }

        let stage = match auto {
            RayTracing, Mesh => auto,
            _ => if m.compute { ShaderStage.Compute } else { auto },
        };
        c.shaders.push(ShaderEntry {
            index: i, code_offset: so, code_size: ss, stage: stage, instruction_count: insns,
            pso_hash: m.hash, has_threads: m.has_threads, threads: m.threads,
            binding_first: first, binding_count: c.bindings.len - first,
        });
    }

    cstr(c.id, raw[4..0x24]);
    cstr(c.driver, raw[0x24..0x44]);
    c.graphics_psos = c0;
    c.compute_psos = c1;
    c.code_base = code_base;
    return true;
}
