// RDNA2 (GFX10.3) shader ISA: instruction lengths, a text disassembly in
// the LLVM style, a stage guess from the exports a shader makes, and a
// rough lift to pseudo-HLSL for reading.
//
// Every read goes through `w`, which gives 0 past the end, so a truncated
// or garbage code block decodes to something instead of aborting.

import std;
import core.bytes;
import core.shaders.tables;
import core.shaders.ps09;
namespace shaders;

enum InsnEncoding {
    Sop2, Sopk, Sop1, Sopc, Sopp, Smem, Vop2, Vop1, Vopc, Vop3, Vop3P, Vintrp, Ds, Flat, Mubuf, Mtbuf,
    Mimg, Exp, Unknown,
}

// The longest instruction is a MIMG with three extra address dwords: 5 words.
struct Instruction {
    offset: i64,
    words: u32[..5],
    encoding: InsnEncoding,
    opcode: u32,
    mnemonic: u8[..32],
    operands: u8[..160],
}

let XYZW: const u8[:][4] = ["x", "xy", "xyz", "xyzw"];

fn w(c: const u8[:], o: i64) -> u32 { bytes::u32le(c, o) }

fn hex(v: u64) -> u8[>..] {
    var s: u8[>..] = [];
    s.append("0x");
    format_uint(s, v, 16);
    return s;
}

// C# formats a negative int with :x as its 32-bit two's complement.
fn hex32(v: i64) -> u8[>..] { hex(v as! u32) }

fn literal_if(c: bool) -> i64 { if c { 4 } else { 0 } }

fn skip_prologue(code: const u8[:]) -> const u8[:] {
    if code.len >= 0x28 && w(code, 0x18) == 0xd5800000 && w(code, 0x1c) == 0x03fe0100 {
        return code[0x24..];
    }
    return code;
}

fn identify(w0: u32) -> InsnEncoding {
    if (w0 & 0x80000000) == 0 {
        return match w0 >> 25 { 0x3f => InsnEncoding.Vop1, 0x3e => InsnEncoding.Vopc, _ => InsnEncoding.Vop2 };
    }
    if (w0 >> 30) == 2 {
        let op = w0 >> 23;
        if op == 0x17d { return InsnEncoding.Sop1; }
        if op == 0x17e { return InsnEncoding.Sopc; }
        if op == 0x17f { return InsnEncoding.Sopp; }
        return if (w0 >> 28) == 0xb { InsnEncoding.Sopk } else { InsnEncoding.Sop2 };
    }
    return match w0 >> 26 {
        0x32 => InsnEncoding.Vintrp,
        0x33 => InsnEncoding.Vop3P,
        0x35 => InsnEncoding.Vop3,
        0x36 => InsnEncoding.Ds,
        0x37 => InsnEncoding.Flat,
        0x38 => InsnEncoding.Mubuf,
        0x3a => InsnEncoding.Mtbuf,
        0x3c => InsnEncoding.Mimg,
        0x3d => InsnEncoding.Smem,
        0x3e => InsnEncoding.Exp,
        _ => InsnEncoding.Unknown,
    };
}

// VOP2 opcodes that carry an inline constant (madmk/madak/fmamk/fmaak).
fn vop2_has_k(op: u32) -> bool { match op { 32, 33, 44, 45, 55, 56 => true, _ => false } }

fn vop_extra(w0: u32) -> i64 { match w0 & 0x1ff { 255, 250, 233, 249 => 4, _ => 0 } }

fn has_literal3(w1: u32) -> bool {
    (w1 & 0x1ff) == 255 || ((w1 >> 9) & 0x1ff) == 255 || ((w1 >> 18) & 0x1ff) == 255
}

fn sop_literal(w0: u32) -> bool { (w0 & 0xff) == 255 || ((w0 >> 8) & 0xff) == 255 }

// Bytes the instruction at `i` takes; a cut-off one takes what is left.
fn length(code: const u8[:], i: i64) -> i64 {
    let w0 = w(code, i);
    let len = match identify(w0) {
        Sop2, Sopc => 4 + literal_if(sop_literal(w0)),
        Sopk => 4 + literal_if(((w0 >> 23) & 0x1f) == 21),
        Sop1 => 4 + literal_if((w0 & 0xff) == 255),
        Sopp, Vintrp => 4,
        Vop1, Vopc => 4 + vop_extra(w0),
        Vop2 => 4 + max(vop_extra(w0), literal_if(vop2_has_k((w0 >> 25) & 0x3f))),
        Vop3, Vop3P => 8 + literal_if(has_literal3(w(code, i + 4))),
        Mimg => 8 + ((w0 >> 1) & 3) as i64 * 4,
        Unknown => 4,
        _ => 8,
    };
    return if i + len <= code.len { len } else { max(4, code.len - i) };
}

fn decode(code: const u8[:], max_instructions: i64 = 0x7fffffff) -> Instruction[>..] {
    var list: Instruction[>..] = [];
    var i = 0;
    while i + 4 <= code.len && list.len < max_instructions {
        let len = length(code, i);
        var words: u32[..5] = [];
        for k in len / 4 { words.push(w(code, i + 4 * k)); }
        let insn .= list.push(format_insn(i, words));
        i += len;
        if insn.mnemonic == "s_endpgm" || insn.mnemonic == "s_code_end" { break; }
    }
    return list;
}

// Guesses the stage from what the shader exports: colour targets or
// interpolation mean a pixel shader, positions a vertex shader, a primitive
// export a mesh (NGG) shader, a BVH query ray tracing.
fn classify(code: const u8[:]) -> ShaderStage, i64 {
    let body = skip_prologue(code);
    var mrt = false;
    var pos = false;
    var prim = false;
    var rt = false;
    var interp = false;
    var count = 0;
    var i = 0;
    while i + 4 <= body.len {
        let w0 = w(body, i);
        count++;
        if w0 == 0xbf810000 || w0 == 0xbf9f0000 { break; }
        match identify(w0) {
            Exp => {
                let tgt = (w0 >> 4) & 0x3f;
                if tgt <= 8 { mrt = true; } else if tgt >= 12 && tgt <= 15 { pos = true; } else if tgt == 20 { prim = true; }
            },
            Mimg => {
                let op = (w0 >> 18) & 0x7f;
                if op == 0x66 || op == 0x67 { rt = true; }
            },
            Vintrp => { interp = true; },
            _ => {},
        }
        i += length(body, i);
    }
    let stage = if rt { ShaderStage.RayTracing } else if prim { ShaderStage.Mesh }
        else if mrt || interp { ShaderStage.Pixel } else if pos { ShaderStage.Vertex } else { ShaderStage.Compute };
    return stage, count;
}

fn src(s: u32, literal: u32) -> u8[>..] {
    if s >= 256 { return str("v", s - 256); }
    if s <= 105 { return str("s", s); }
    if s >= 129 && s <= 192 { return str(s - 128); }
    if s >= 193 && s <= 208 { return str(-((s - 192) as i64)); }
    let name = match s {
        106 => "vcc_lo", 107 => "vcc_hi", 124 => "m0", 125 => "null", 126 => "exec_lo", 127 => "exec_hi",
        128 => "0", 235 => "src_shared_base", 236 => "src_shared_limit", 237 => "src_private_base",
        238 => "src_private_limit", 239 => "src_pops_exiting_wave_id", 240 => "0.5", 241 => "-0.5",
        242 => "1.0", 243 => "-1.0", 244 => "2.0", 245 => "-2.0", 246 => "4.0", 247 => "-4.0",
        248 => "0.15915494", 233 => "dpp8", 249 => "sdwa", 250 => "dpp", 251 => "vccz", 252 => "execz",
        253 => "scc", 254 => "lds_direct",
        _ => "",
    };
    if name.len > 0 { return str(name); }
    if s == 255 { return hex(literal); }
    return str("src", s);
}

fn sreg(s: u32, count: i64) -> u8[>..] {
    if count <= 1 || s > 105 { return src(s, 0); }
    return str("s[", s, ":", s + count - 1, "]");
}

fn vreg(v: u32, count: i64) -> u8[>..] {
    if count <= 1 { return str("v", v); }
    return str("v[", v, ":", v + count - 1, "]");
}

// SOP operand: 255 is the trailing literal dword, anything else a register.
fn sop_src(s: u32, lit: u32, wd: i64) -> u8[>..] { if s == 255 { hex(lit) } else { sreg(s, wd) } }

// VOP src0, where 249/250/233 mean SDWA/DPP/DPP8 and the real register is in word 1.
fn vsrc0(w0: u32, w1: u32, lit: u32) -> u8[>..] {
    let s = w0 & 0x1ff;
    if s == 249 { return if ((w1 >> 23) & 1) != 0 { str("s", w1 & 0xff) } else { str("v", w1 & 0xff) }; }
    if s == 250 || s == 233 { return str("v", w1 & 0xff); }
    return src(s, lit);
}

fn width(mnemonic: const u8[:]) -> i64 {
    if mnemonic.ends_with("_b64") || mnemonic.ends_with("_u64") || mnemonic.ends_with("_i64")
        || mnemonic.ends_with("_f64") { 2 } else { 1 }
}

fn has(s: const u8[:], part: const u8[:]) -> bool { find(s, part) >= 0 }

fn lookup(name: const u8[:], fallback: const u8[:], op: u32) -> u8[>..] {
    if name.len > 0 { return str(name); }
    return str(fallback, "_", op);
}

fn format_insn(offset: i64, wd: u32[..5]) -> Instruction {
    let w0 = wd[0];
    let w1: u32 = if wd.len > 1 { wd[1] } else { 0 };
    let lit = wd[wd.len - 1];
    let enc = identify(w0);
    var op: u32 = 0;
    var name: u8[>..] = [];
    var ops: u8[>..] = [];

    match enc {
        Sop2 => {
            op = (w0 >> 23) & 0x7f;
            name = lookup(sop2_name(op), "s_sop2", op);
            let n = width(name);
            format(ops, sreg((w0 >> 16) & 0x7f, n), ", ", sop_src(w0 & 0xff, lit, n), ", ",
                   sop_src((w0 >> 8) & 0xff, lit, n));
        },
        Sopk => {
            op = (w0 >> 23) & 0x1f;
            name = lookup(sopk_name(op), "s_sopk", op);
            if op == 21 {
                format(ops, "hwreg(", hex(w0 & 0xffff), "), ", hex(lit));
            } else {
                format(ops, src((w0 >> 16) & 0x7f, 0), ", ", hex(w0 & 0xffff));
            }
        },
        Sop1 => {
            op = (w0 >> 8) & 0xff;
            name = lookup(sop1_name(op), "s_sop1", op);
            let n = if width(name) == 2 || name.ends_with("saveexec_b64") || has(name, "pc_b64") { 2 } else { 1 };
            format(ops, sreg((w0 >> 16) & 0x7f, n), ", ", sop_src(w0 & 0xff, lit, n));
        },
        Sopc => {
            op = (w0 >> 16) & 0x7f;
            name = lookup(sopc_name(op), "s_sopc", op);
            let n = width(name);
            format(ops, sop_src(w0 & 0xff, lit, n), ", ", sop_src((w0 >> 8) & 0xff, lit, n));
        },
        Sopp => {
            op = (w0 >> 16) & 0x7f;
            name = lookup(sopp_name(op), "s_sopp", op);
            sopp(ops, op, (w0 & 0xffff) as! u16, offset);
        },
        Smem => {
            op = (w0 >> 18) & 0xff;
            name = lookup(smem_name(op), "s_smem", op);
            let n = if name.ends_with("x16") { 16 } else if name.ends_with("x8") { 8 }
                else if name.ends_with("x4") { 4 } else if name.ends_with("x2") { 2 } else { 1 };
            let sbase = (w0 & 0x3f) * 2;
            let base_n = if name.starts_with("s_buffer") { 4 } else { 2 };
            let off: i64 = ((w1 << 11) as! i32) >> 11;
            let soff = (w1 >> 25) & 0x7f;
            if name == "s_memtime" || name == "s_memrealtime" || name == "s_dcache_inv" || name == "s_gl1_inv" {
                if name.starts_with("s_mem") { ops.append(sreg((w0 >> 6) & 0x7f, 2)); }
            } else {
                format(ops, sreg((w0 >> 6) & 0x7f, n), ", ", sreg(sbase, base_n), ", ", hex32(off));
                if soff != 125 { format(ops, ", ", src(soff, 0)); }
            }
        },
        Vop2 => {
            op = (w0 >> 25) & 0x3f;
            name = lookup(vop2_name(op), "v_vop2", op);
            format(ops, "v", (w0 >> 17) & 0xff, ", ", vsrc0(w0, w1, lit), ", v", (w0 >> 9) & 0xff);
            if vop2_has_k(op) { format(ops, ", ", hex(lit)); }
            if op == 1 || op == 40 || op == 41 || op == 42 { ops.append(", vcc_lo"); }
        },
        Vop1 => {
            op = (w0 >> 9) & 0xff;
            name = lookup(vop1_name(op), "v_vop1", op);
            if op != 0 { format(ops, "v", (w0 >> 17) & 0xff, ", ", vsrc0(w0, w1, lit)); }
        },
        Vopc => {
            op = (w0 >> 17) & 0xff;
            name = vopc_name(op);
            format(ops, "vcc_lo, ", vsrc0(w0, w1, lit), ", v", (w0 >> 9) & 0xff);
        },
        Vop3 => {
            op = (w0 >> 16) & 0x3ff;
            vop3(name, ops, op, w0, w1, lit);
        },
        Vop3P => {
            op = (w0 >> 16) & 0x7f;
            name = lookup(vop3p_name(op), "v_vop3p", op);
            let nsrc = if has(name, "fma") || has(name, "mad") || has(name, "dot") { 3 } else { 2 };
            format(ops, "v", w0 & 0xff);
            for k in nsrc { format(ops, ", ", src((w1 >> (9 * k)) & 0x1ff, lit)); }
        },
        Vintrp => {
            op = (w0 >> 16) & 3;
            name.append(match op { 0 => "v_interp_p1_f32", 1 => "v_interp_p2_f32", _ => "v_interp_mov_f32" });
            let chan = "xyzw"[(w0 >> 8) & 3];
            let attr = (w0 >> 10) & 0x3f;
            format(ops, "v", (w0 >> 18) & 0xff, ", ");
            if op == 2 {
                ops.append(match w0 & 0xff { 0 => "p10", 1 => "p20", _ => "p0" });
            } else {
                format(ops, "v", w0 & 0xff);
            }
            format(ops, ", attr", attr, ".");
            ops.push(chan);
        },
        Ds => {
            op = (w0 >> 18) & 0xff;
            name = lookup(ds_name(op), "ds_op", op);
            let addr = w1 & 0xff;
            let d0 = (w1 >> 8) & 0xff;
            let d1 = (w1 >> 16) & 0xff;
            let vdst = w1 >> 24;
            if has(name, "read") || has(name, "permute") || has(name, "swizzle") {
                format(ops, "v", vdst, ", v", addr);
            } else {
                format(ops, "v", addr, ", v", d0);
                if has(name, "2") { format(ops, ", v", d1); }
            }
            format(ops, " offset0:", w0 & 0xff, " offset1:", (w0 >> 8) & 0xff);
        },
        Flat => {
            op = (w0 >> 18) & 0x7f;
            let seg = (w0 >> 14) & 3;
            name.append(match seg { 1 => "scratch_", 2 => "global_", _ => "flat_" });
            name.append(lookup(flat_name(op), "op", op));
            let off: i64 = ((w0 << 21) as! i32) >> 21;
            let addr = w1 & 0xff;
            let data = (w1 >> 8) & 0xff;
            let saddr = (w1 >> 16) & 0x7f;
            let vdst = w1 >> 24;
            let sa = if saddr == 0x7d || seg == 0 { str("off") } else { sreg(saddr, 2) };
            let va = vreg(addr, if saddr == 0x7d { 2 } else { 1 });
            if has(name, "load") || has(name, "atomic") {
                format(ops, "v", vdst, ", ", va, ", ", sa, " offset:", off);
            } else {
                format(ops, va, ", v", data, ", ", sa, " offset:", off);
            }
        },
        Mubuf => {
            op = (w0 >> 18) & 0x7f;
            name = lookup(mubuf_name(op), "buffer_op", op);
            format(ops, "v", (w1 >> 8) & 0xff, ", v", w1 & 0xff, ", ", sreg(((w1 >> 16) & 0x1f) * 4, 4), ", ",
                   src(w1 >> 24, 0), " offset:", w0 & 0xfff);
            if (w0 & 0x1000) != 0 { ops.append(" offen"); }
            if (w0 & 0x2000) != 0 { ops.append(" idxen"); }
            if (w0 & 0x4000) != 0 { ops.append(" glc"); }
        },
        Mtbuf => {
            op = ((w0 >> 16) & 7) | (((w1 >> 21) & 1) << 3);
            if op < 4 { format(name, "tbuffer_load_format_", XYZW[op]); }
            else if op < 8 { format(name, "tbuffer_store_format_", XYZW[op - 4]); }
            else { format(name, "tbuffer_op", op); }
            format(ops, "v", (w1 >> 8) & 0xff, ", v", w1 & 0xff, ", ", sreg(((w1 >> 16) & 0x1f) * 4, 4), ", ",
                   src(w1 >> 24, 0), " offset:", w0 & 0xfff, " format:", (w0 >> 19) & 0x7f);
        },
        Mimg => {
            op = (w0 >> 18) & 0x7f;
            name = lookup(mimg_name(op), "image_op", op);
            let dmask = (w0 >> 8) & 0xf;
            var comps = max(1, popcount(dmask));
            if op == 0x66 || op == 0x67 { comps = 4; }
            let dim = match (w0 >> 3) & 7 {
                0 => "1D", 1 => "2D", 2 => "3D", 3 => "CUBE", 4 => "1D_ARRAY", 5 => "2D_ARRAY", 6 => "2D_MSAA",
                _ => "2D_MSAA_ARRAY",
            };
            format(ops, vreg((w1 >> 8) & 0xff, comps), ", v", w1 & 0xff, ", ", sreg(((w1 >> 16) & 0x1f) * 4, 8));
            if has(name, "sample") || has(name, "gather") || has(name, "lod") {
                format(ops, ", ", sreg(((w1 >> 21) & 0x1f) * 4, 4));
            }
            format(ops, " dmask:", hex(dmask), " dim:", dim);
        },
        Exp => {
            name.append("exp");
            let tgt = (w0 >> 4) & 0x3f;
            let en = w0 & 0xf;
            if tgt <= 7 { format(ops, "mrt", tgt); }
            else if tgt == 8 { ops.append("mrtz"); }
            else if tgt == 9 { ops.append("null"); }
            else if tgt >= 12 && tgt <= 15 { format(ops, "pos", tgt - 12); }
            else if tgt == 20 { ops.append("prim"); }
            else if tgt >= 32 && tgt <= 63 { format(ops, "param", tgt - 32); }
            else { format(ops, "target", tgt); }
            ops.push(' ');
            for k in 4 {
                if k > 0 { ops.append(", "); }
                if ((en >> k) & 1) != 0 { format(ops, "v", (w1 >> (8 * k)) & 0xff); } else { ops.append("off"); }
            }
            if (w0 & 0x800) != 0 { ops.append(" done"); }
            if (w0 & 0x1000) != 0 { ops.append(" vm"); }
            if (w0 & 0x400) != 0 { ops.append(" compr"); }
        },
        Unknown => {
            name.append(".word");
            ops.append("0x");
            format_uint(ops, w0, 16, 8, '0');
        },
    }

    return Instruction { offset: offset, words: wd, encoding: enc, opcode: op, mnemonic: name, operands: ops };
}

fn sopp(out: u8[>..]&, op: u32, simm: u16, offset: i64) {
    match op {
        1, 10, 27, 30, 31 => {},
        2, 4..10 => {
            let rel: i64 = simm as! i16;
            out.append(hex32(offset + 4 + rel * 4));
        },
        12 => { waitcnt(out, simm); },
        _ => { out.append(hex(simm)); },
    }
}

fn waitcnt(out: u8[>..]&, s: u16) {
    let vm = (s & 0xf) | (((s >> 14) & 3) << 4);
    let exp = (s >> 4) & 7;
    let lgkm = (s >> 8) & 0x3f;
    let start = out.len;
    if vm != 63 { format(out, "vmcnt(", vm, ")"); }
    if exp != 7 {
        if out.len > start { out.push(' '); }
        format(out, "expcnt(", exp, ")");
    }
    if lgkm != 63 {
        if out.len > start { out.push(' '); }
        format(out, "lgkmcnt(", lgkm, ")");
    }
    if out.len == start { out.push('0'); }
}

// VOP3 re-encodes VOPC (op < 0x100), VOP2 (0x100..) and VOP1 (0x180..)
// with source modifiers, besides its own three-source opcodes.
fn vop3(name: u8[>..]&, ops: u8[>..]&, op: u32, w0: u32, w1: u32, lit: u32) {
    let vdst = w0 & 0xff;
    let abs = (w0 >> 8) & 7;
    let neg = (w1 >> 29) & 7;
    let clamp = (w0 & 0x8000) != 0;
    var nsrc = 0;
    if op < 0x100 {
        name = vopc_name(op);
        nsrc = 2;
        ops.append(src(vdst, 0));
    } else if op < 0x140 {
        name = lookup(vop2_name(op - 0x100), "v_vop2", op - 0x100);
        nsrc = if has(name, "fma") || has(name, "cndmask") || has(name, "_co_ci") { 3 } else { 2 };
        format(ops, "v", vdst);
    } else if op >= 0x180 && op < 0x200 {
        name = lookup(vop1_name(op - 0x180), "v_vop1", op - 0x180);
        nsrc = 1;
        format(ops, "v", vdst);
    } else {
        name = lookup(vop3_name(op), "v_vop3", op);
        nsrc = if vop3_two_source(op) { 2 } else { 3 };
        format(ops, "v", vdst);
        match op {
            0x30f, 0x310, 0x319, 0x16d, 0x16e, 0x176, 0x177 => { format(ops, ", ", src((w0 >> 8) & 0x7f, 0)); },
            _ => {},
        }
    }
    for k in nsrc {
        ops.append(", ");
        if ((neg >> k) & 1) != 0 { ops.push('-'); }
        let bars = ((abs >> k) & 1) != 0;
        if bars { ops.push('|'); }
        ops.append(src((w1 >> (9 * k)) & 0x1ff, lit));
        if bars { ops.push('|'); }
    }
    if clamp { ops.append(" clamp"); }
}

fn pad_right(out: u8[>..]&, s: const u8[:], n: i64) {
    out.append(s);
    for k in n - s.len { out.push(' '); }
}

// One listing line: offset, raw dwords, mnemonic, operands (C#'s ToString).
fn format_line(out: u8[>..]&, i: Instruction&) {
    var at: u8[>..] = [];
    format_uint(at, i.offset as u64, 16, 4, '0');
    for k in 6 - at.len { out.push(' '); }
    format(out, at, ":  ");
    var hexw: u8[>..] = [];
    for x, k in i.words {
        if k > 0 { hexw.push(' '); }
        format_uint(hexw, x, 16, 8, '0');
    }
    pad_right(out, hexw, 35);
    out.push(' ');
    pad_right(out, i.mnemonic, 24);
    format(out, " ", i.operands);
}

fn listing(e: ShaderEntry, bindings: const ShaderBinding[:], code: const u8[:]) -> u8[>..] {
    var sb: u8[>..] = [];
    format(sb, "; shader #", e.index, "  stage ", stage_name(e.stage), "  size ", e.code_size, " bytes  pso 0x");
    format_uint(sb, e.pso_hash, 16, 16, '0');
    sb.push('\n');
    if e.has_threads { format(sb, "; numthreads(", e.threads.x, ", ", e.threads.y, ", ", e.threads.z, ")\n"); }
    for b in bindings {
        sb.append("; ");
        pad_right(sb, b.kind, 8);
        format(sb, " slot ", b.slot, "  offset ", hex(b.offset), "  dwords ", b.dwords, "\n");
    }
    sb.push('\n');
    let body = skip_prologue(code);
    let skipped = code.len - body.len;
    var insns = decode(body);
    for &insn in insns {
        insn.offset += skipped;
        format_line(sb, insn);
        sb.push('\n');
    }
    return sb;
}

fn pseudo_hlsl(e: ShaderEntry, code: const u8[:]) -> u8[>..] {
    var sb: u8[>..] = [];
    let entry = match e.stage { Pixel => "PSMain", Vertex => "VSMain", Mesh => "MSMain", _ => "CSMain" };
    if e.has_threads { format(sb, "[numthreads(", e.threads.x, ", ", e.threads.y, ", ", e.threads.z, ")]\n"); }
    format(sb, "void ", entry, "()  // shader #", e.index, ", lifted from GFX10.3 ISA\n{\n");
    let insns = decode(skip_prologue(code));
    for insn in insns {
        sb.append("    ");
        lift(sb, insn);
        sb.push('\n');
    }
    sb.append("}\n");
    return sb;
}

fn first_word(s: const u8[:]) -> const u8[:] {
    let sp = find(s, " ");
    return if sp >= 0 { s[..sp] } else { s };
}

// Operand k up to its first space (modifiers dropped), "?" if absent.
fn arg(a: const u8[:][:], k: i64) -> const u8[:] { if k < a.len { first_word(trim(a[k])) } else { "?" } }

fn one_of(m: const u8[:], names: const u8[:][:]) -> bool {
    for n in names { if m == n { return true; } }
    return false;
}

fn cmp_op(m: const u8[:]) -> const u8[:] {
    let parts = split(m, '_');
    let c = if parts.len > 2 { parts[2] } else { "" };
    if c == "lt" { return "<"; }
    if c == "le" { return "<="; }
    if c == "gt" { return ">"; }
    if c == "ge" { return ">="; }
    if c == "eq" { return "=="; }
    if c == "ne" || c == "lg" || c == "neq" { return "!="; }
    return "?";
}

fn lift(out: u8[>..]&, i: Instruction&) {
    let m: const u8[:] = i.mnemonic;
    let a = split(i.operands, ", ");
    let a0 = arg(a, 0);
    let a1 = arg(a, 1);
    let a2 = arg(a, 2);
    let a3 = arg(a, 3);
    if m == "s_endpgm" { out.append("return;"); }
    else if one_of(m, ["v_mov_b32", "s_mov_b32", "s_mov_b64"]) { format(out, a0, " = ", a1, ";"); }
    else if one_of(m, ["v_add_f32", "v_add_nc_u32", "s_add_u32", "s_add_i32", "v_add_f16"]) {
        format(out, a0, " = ", a1, " + ", a2, ";");
    }
    else if one_of(m, ["v_sub_f32", "v_sub_nc_u32", "s_sub_u32"]) { format(out, a0, " = ", a1, " - ", a2, ";"); }
    else if one_of(m, ["v_subrev_f32", "v_subrev_nc_u32"]) { format(out, a0, " = ", a2, " - ", a1, ";"); }
    else if one_of(m, ["v_mul_f32", "v_mul_legacy_f32", "v_mul_lo_u32", "s_mul_i32", "v_mul_u32_u24"]) {
        format(out, a0, " = ", a1, " * ", a2, ";");
    }
    else if one_of(m, ["v_fma_f32", "v_mad_u32_u24", "v_mad_legacy_f32"]) {
        format(out, a0, " = ", a1, " * ", a2, " + ", a3, ";");
    }
    else if one_of(m, ["v_fmac_f32", "v_fmac_legacy_f32"]) { format(out, a0, " += ", a1, " * ", a2, ";"); }
    else if one_of(m, ["v_min_f32", "v_min_i32", "v_min_u32"]) { format(out, a0, " = min(", a1, ", ", a2, ");"); }
    else if one_of(m, ["v_max_f32", "v_max_i32", "v_max_u32"]) { format(out, a0, " = max(", a1, ", ", a2, ");"); }
    else if m == "v_med3_f32" { format(out, a0, " = clamp(", a1, ", ", a2, ", ", a3, ");"); }
    else if m == "v_rcp_f32" { format(out, a0, " = 1.0 / ", a1, ";"); }
    else if m == "v_rsq_f32" { format(out, a0, " = rsqrt(", a1, ");"); }
    else if m == "v_sqrt_f32" { format(out, a0, " = sqrt(", a1, ");"); }
    else if m == "v_exp_f32" { format(out, a0, " = exp2(", a1, ");"); }
    else if m == "v_log_f32" { format(out, a0, " = log2(", a1, ");"); }
    else if m == "v_sin_f32" { format(out, a0, " = sin(", a1, " * 6.2831853);"); }
    else if m == "v_cos_f32" { format(out, a0, " = cos(", a1, " * 6.2831853);"); }
    else if m == "v_floor_f32" { format(out, a0, " = floor(", a1, ");"); }
    else if m == "v_ceil_f32" { format(out, a0, " = ceil(", a1, ");"); }
    else if m == "v_fract_f32" { format(out, a0, " = frac(", a1, ");"); }
    else if m == "v_trunc_f32" { format(out, a0, " = trunc(", a1, ");"); }
    else if one_of(m, ["v_cvt_f32_u32", "v_cvt_f32_i32"]) { format(out, a0, " = float(", a1, ");"); }
    else if m == "v_cvt_u32_f32" { format(out, a0, " = uint(", a1, ");"); }
    else if m == "v_cvt_i32_f32" { format(out, a0, " = int(", a1, ");"); }
    else if one_of(m, ["v_and_b32", "s_and_b32", "s_and_b64"]) { format(out, a0, " = ", a1, " & ", a2, ";"); }
    else if one_of(m, ["v_or_b32", "s_or_b32", "s_or_b64"]) { format(out, a0, " = ", a1, " | ", a2, ";"); }
    else if one_of(m, ["v_xor_b32", "s_xor_b32"]) { format(out, a0, " = ", a1, " ^ ", a2, ";"); }
    else if m == "v_lshlrev_b32" { format(out, a0, " = ", a2, " << ", a1, ";"); }
    else if m == "v_lshrrev_b32" { format(out, a0, " = ", a2, " >> ", a1, ";"); }
    else if m == "s_lshl_b32" { format(out, a0, " = ", a1, " << ", a2, ";"); }
    else if m == "s_lshr_b32" { format(out, a0, " = ", a1, " >> ", a2, ";"); }
    else if m == "v_cndmask_b32" { format(out, a0, " = vcc ? ", a2, " : ", a1, ";"); }
    else if m == "v_cvt_pkrtz_f16_f32" { format(out, a0, " = pack_half2(", a1, ", ", a2, ");"); }
    else if m == "exp" {
        let target, rest, ok = split_once(i.operands, ' ');
        format(out, "OUT.", target, " = (");
        for part, k in split(rest, ", ") {
            if k > 0 { out.append(", "); }
            out.append(first_word(part));
        }
        out.append(");");
    }
    else if m.starts_with("v_cmp_") { format(out, "vcc = ", a1, " ", cmp_op(m), " ", a2, ";"); }
    else if m.starts_with("image_sample") { format(out, a0, " = Tex[", a2, "].Sample(Samp[", a3, "], ", a1, ");"); }
    else if m.starts_with("image_load") { format(out, a0, " = Tex[", a2, "].Load(", a1, ");"); }
    else if m.starts_with("s_buffer_load") || m.starts_with("s_load") { format(out, a0, " = cbuffer[", a1, "][", a2, "];"); }
    else if m.starts_with("v_interp") {
        format(out, a0, " = interpolate(");
        for k in 1..a.len {
            if k > 1 { out.append(", "); }
            out.append(trim(a[k]));
        }
        out.append(");");
    }
    else { format(out, "// ", m, " ", i.operands); }
}
