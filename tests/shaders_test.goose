import std;
import core.shaders.ps09;
import core.shaders.rdna2;
import core.video.bk2;
import tests.check;

fn le_words(out: u8[>..]&, ws: const u32[:]) {
    for x in ws {
        for k in 4 { out.push(((x >> (8 * k)) & 0xff) as! u8); }
    }
}

fn put32(b: u8[:], at: i64, v: u32) {
    for k in 4 { b[at + k] = ((v >> (8 * k)) & 0xff) as! u8; }
}

fn put64(b: u8[:], at: i64, v: u64) {
    for k in 8 { b[at + k] = ((v >> (8 * k)) & 0xff) as! u8; }
}

// Lines as C#'s AppendLine wrote them.
fn lines(ls: const u8[:][:]) -> u8[>..] {
    var out: u8[>..] = [];
    for l in ls { format(out, l, "\n"); }
    return out;
}

// Rdna2DisassemblerTests.Decodes_real_encodings
fn decodes(ws: const u32[:], mnemonic: const u8[:], operands: const u8[:]) {
    var code: u8[>..] = [];
    le_words(code, ws);
    let insns = shaders::decode(code);
    check::eq(insns.len, 1, str("single insn for ", mnemonic));
    if insns.len != 1 { return; }
    check::that(insns[0].mnemonic == mnemonic, str("mnemonic ", mnemonic, ": got ", insns[0].mnemonic));
    check::that(insns[0].operands == operands, str("operands ", mnemonic, ": got '", insns[0].operands, "'"));
    check::eq(insns[0].words.len, ws.len, str("words ", mnemonic));
}

fn test_decode() {
    decodes([0xbe8b0309], "s_mov_b32", "s11, s9");
    decodes([0xf4100604, 0xfa000f80], "s_load_dwordx16", "s[24:39], s[8:9], 0xf80");
    decodes([0xbf8cc07f], "s_waitcnt", "lgkmcnt(0)");
    decodes([0xf0001f08, 0x400e0c01], "image_load", "v[12:15], v1, s[56:63] dmask:0xf dim:2D");
    decodes([0x8060c160], "s_add_u32", "s96, s96, -1");
    decodes([0x26100460], "v_min_u32", "v8, s96, v2");
    decodes([0xd5480002, 0x02410101], "v_bfe_u32", "v2, v1, 0, 16");
    decodes([0xd7000028, 0x00006880], "v_lshrrev_b64", "v40, 0, s52");
    decodes([0xf8001811, 0x80808007], "exp", "mrt1 v7, off, off, off done vm");

    // Rdna2DisassemblerTests.Literal_extends_instruction_length
    var code: u8[>..] = [];
    le_words(code, [0x7e0002ff, 0x3f800000, 0xbf810000]);
    let insns = shaders::decode(code);
    check::eq(insns.len, 2, "literal: two insns");
    if insns.len == 2 {
        check::that(insns[0].mnemonic == "v_mov_b32", "literal: v_mov_b32");
        check::that(insns[0].operands == "v0, 0x3f800000", "literal: operands");
        check::that(insns[1].mnemonic == "s_endpgm", "literal: s_endpgm");
    }

    // Negative immediates print as C# printed a negative int with :x.
    decodes([0xbf82fffe], "s_branch", "0xfffffffc");
    decodes([0xbf828000], "s_branch", "0xfffe0004");
    decodes([0xf4000000, 0xfa100000], "s_load_dword", "s0, s[0:1], 0xfff00000");
    decodes([0xdc318ff0, 0x007d0201], "global_load_dword", "v0, v[1:2], off offset:-16");
    decodes([0x02000000], "v_cndmask_b32", "v0, s0, v0, vcc_lo");
    decodes([0xfc000000], ".word", "0xfc000000");
    decodes([0xd4010100, 0x20000300], "v_cmp_lt_f32", "s0, -|v0|, s1");
    decodes([0xd4000000 | 0x3ff << 16, 0], "v_vop3_1023", "v0, s0, s0, s0");

    // A cut-off instruction takes what is left instead of reading past the end.
    var cut: u8[>..] = [];
    le_words(cut, [0xd5480002]);
    cut.append([0x01, 0x01]);
    let ci = shaders::decode(cut);
    check::eq(ci.len, 1, "cut: one insn");
    if ci.len == 1 { check::eq(ci[0].words.len, 1, "cut: one whole word"); }
    check::eq(shaders::decode(cut[..3]).len, 0, "cut: under a word decodes nothing");
}

fn test_classify() {
    // Rdna2DisassemblerTests.Classifies_pixel_shader_from_mrt_export
    var code: u8[>..] = [];
    le_words(code, [0xf8001811, 0x80808007, 0xbf810000]);
    let stage, count = shaders::classify(code);
    check::that(stage == shaders::ShaderStage.Pixel, "classify: pixel");
    check::eq(count, 2, "classify: count");

    var vs: u8[>..] = [];
    le_words(vs, [0xf80008cf, 0x03020100, 0xbf810000]);
    let vstage, vcount = shaders::classify(vs);
    check::that(vstage == shaders::ShaderStage.Vertex, "classify: pos export is vertex");
    check::eq(vcount, 2, "classify: vertex count");

    var cs: u8[>..] = [];
    le_words(cs, [0xbe8b0309, 0xbf810000]);
    let cstage, ccount = shaders::classify(cs);
    check::that(cstage == shaders::ShaderStage.Compute, "classify: no export is compute");
    check::eq(ccount, 2, "classify: compute count");
}

fn sample_code(out: u8[>..]&) {
    // A driver prologue (skipped up to 0x24), then a tiny pixel shader.
    le_words(out, [0, 0, 0, 0, 0, 0, 0xd5800000, 0x03fe0100, 0]);
    le_words(out, [0x7e0002ff, 0x3f800000,     // v_mov_b32 v0, literal 1.0
                   0x06020300,                 // v_add_f32 v1, v0, v1
                   0xbf8cc07f,                 // s_waitcnt lgkmcnt(0)
                   0xf8001811, 0x80808007,     // exp mrt1 v7 done vm
                   0xbf810000]);               // s_endpgm
}

// One compute PSO (numthreads 8x8x1, one CBV binding) for shader 0 and one
// graphics PSO naming shader 1; both shaders are copies of sample_code.
fn sample_cache(out: u8[>..]&) {
    let off_c1 = 0x80 + 0x70;
    let off_c2 = off_c1 + 0x18;
    let off_c3 = off_c2 + 2 * 8;
    let off_meta = off_c3 + 2 * 8;
    let meta_size = 0x40;
    var code: u8[>..] = [];
    sample_code(code);
    push_n(out, 0 as u8, off_meta + meta_size);
    out.append(code);
    out.append(code);
    let b: u8[:] = out;
    b[0] = 'P'; b[1] = 'S'; b[2] = 0; b[3] = '\t';
    for c, k in "  cache-7 " { b[4 + k] = c; }
    for c, k in "AMD 23.1" { b[0x24 + k] = c; }
    put32(b, 0x50, 1);
    put32(b, 0x54, 1);
    put32(b, 0x58, 2);
    put32(b, 0x5c, 2);
    put32(b, 0x60, meta_size as u32);
    put64(b, 0x80, 0x1111222233334444);
    for slot in 7 {
        put32(b, 0x80 + 0x38 + slot * 8, if slot == 0 { 1 } else { 0xffffffff });
        put32(b, 0x80 + 0x3c + slot * 8, 0xffffffff);
    }
    put64(b, off_c1, 0xabcdef0012345678);
    put32(b, off_c1 + 8, 0);                   // threads from metadata 0
    put32(b, off_c1 + 16, 0);                  // shader 0
    put32(b, off_c1 + 20, 1);                  // bindings from metadata 1
    put32(b, off_c2, 0);
    put32(b, off_c2 + 4, 0x20);
    put32(b, off_c2 + 8, 0x20);
    put32(b, off_c2 + 12, 0x20);
    put32(b, off_meta + 12, 8 | 8 << 16);
    put32(b, off_meta + 16, 1);
    put32(b, off_meta + 0x20, 0x41);
    put32(b, off_meta + 0x24, 0x0302);
    put32(b, off_meta + 0x28, 0x40);
    put32(b, off_meta + 0x2c, 3);
    put32(b, off_meta + 0x30, 16);
    put32(b, off_c3, 0);
    put32(b, off_c3 + 4, code.len as u32);
    put32(b, off_c3 + 8, code.len as u32);
    put32(b, off_c3 + 12, code.len as u32);
}

fn test_ps09() {
    // Rdna2DisassemblerTests.Shader_cache_magic_is_classified, the PS09 half;
    // the carver and categorizer halves belong to their own ports.
    check::that(shaders::has_magic("PS\0\t0000000000000000"), "ps09 magic");
    check::that(!shaders::has_magic("PS\0"), "ps09 magic too short");

    var raw: u8[>..] = [];
    sample_cache(raw);
    var cache = shaders::Ps09Cache { raw: raw, .. };
    check::that(cache.parse_ps09(raw), "ps09 parses");
    check::that(cache.id == "cache-7", str("ps09 id: '", cache.id, "'"));
    check::that(cache.driver == "AMD 23.1", "ps09 driver");
    check::eq(cache.graphics_psos, 1, "ps09 graphics psos");
    check::eq(cache.compute_psos, 1, "ps09 compute psos");
    check::eq(cache.code_base, 0x80 + 0x70 + 0x18 + 16 + 16 + 0x40, "ps09 code base");
    check::eq(cache.shaders.len, 2, "ps09 shader count");
    if cache.shaders.len != 2 { return; }

    let cs = cache.shaders[0];
    check::that(cs.stage == shaders::ShaderStage.Compute, "ps09 shader 0 is compute (from its PSO)");
    check::eq(cs.instruction_count, 5, "ps09 shader 0 insns");
    check::eq(cs.pso_hash, 0xabcdef0012345678, "ps09 shader 0 hash");
    check::that(cs.has_threads && cs.threads.x == 8 && cs.threads.y == 8 && cs.threads.z == 1, "ps09 numthreads");
    let bs = cache.shader_bindings(cs);
    check::eq(bs.len, 1, "ps09 one binding");
    if bs.len == 1 {
        check::that(bs[0].kind == "CBV", "ps09 binding kind");
        check::eq(bs[0].offset, 0x40, "ps09 binding offset");
        check::eq(bs[0].slot, 3, "ps09 binding slot");
        check::eq(bs[0].dwords, 16, "ps09 binding dwords");
    }
    let shown = shaders::display(cs);
    check::that(shown == "#00000 CS      64 B      5 insn", str("ps09 display: '", shown, "'"));

    let ps = cache.shaders[1];
    check::that(ps.stage == shaders::ShaderStage.Pixel, "ps09 shader 1 is pixel (classified)");
    check::eq(ps.pso_hash, 0x1111222233334444, "ps09 shader 1 hash");
    check::that(!ps.has_threads, "ps09 shader 1 no threads");
    check::eq(cache.shader_bindings(ps).len, 0, "ps09 shader 1 no bindings");
    check::eq(cache.code(ps).len, 64, "ps09 shader 1 code");

    let listing = shaders::listing(cs, bs, cache.code(cs));
    let want_listing = lines([
        "; shader #0  stage Compute  size 64 bytes  pso 0xabcdef0012345678",
        "; numthreads(8, 8, 1)",
        "; CBV      slot 3  offset 0x40  dwords 16",
        "",
        "  0024:  7e0002ff 3f800000                   v_mov_b32                v0, 0x3f800000",
        "  002c:  06020300                            v_add_f32                v1, v0, v1",
        "  0030:  bf8cc07f                            s_waitcnt                lgkmcnt(0)",
        "  0034:  f8001811 80808007                   exp                      mrt1 v7, off, off, off done vm",
        "  003c:  bf810000                            s_endpgm                 ",
    ]);
    check::that(listing == want_listing, str("ps09 listing:\n", listing));

    let hlsl = shaders::pseudo_hlsl(ps, cache.code(ps));
    let want_hlsl = lines([
        "void PSMain()  // shader #1, lifted from GFX10.3 ISA",
        "{",
        "    v0 = 0x3f800000;",
        "    v1 = v0 + v1;",
        "    // s_waitcnt lgkmcnt(0)",
        "    OUT.mrt1 = (v7, off, off, off);",
        "    return;",
        "}",
    ]);
    check::that(hlsl == want_hlsl, str("ps09 hlsl:\n", hlsl));
    let cs_hlsl = shaders::pseudo_hlsl(cs, cache.code(cs));
    check::that(cs_hlsl.starts_with("[numthreads(8, 8, 1)]\nvoid CSMain()"), "ps09 hlsl numthreads");

    // Hostile tables: counts past the end, a negative metadata offset, a cut header.
    var big: u8[>..] = [];
    big.append(raw);
    put32(big, 0x5c, 0x7fffffff);
    var neg: u8[>..] = [];
    neg.append(raw);
    put32(neg, 0x80 + 0x70 + 0x18, 0x80000000);
    var hostile = shaders::Ps09Cache { raw: raw, .. };
    check::that(!hostile.parse_ps09(big), "ps09 counts past the end rejected");
    check::eq(hostile.shaders.len, 0, "ps09 rejected cache is empty");
    check::that(!hostile.parse_ps09(neg), "ps09 negative metadata offset rejected");
    check::eq(hostile.shaders.len, 0, "ps09 cache failed mid-parse is empty");
    check::that(!hostile.parse_ps09(raw[..0x7f]), "ps09 short header rejected");
}

fn test_bk2() {
    var b: u8[>..] = [];
    push_n(b, 0 as u8, 72);
    let h: u8[:] = b;
    h[0] = 'K'; h[1] = 'B'; h[2] = '2'; h[3] = 'j';
    put32(h, 4, 4096 - 8);
    put32(h, 8, 300);
    put32(h, 16, 300);
    put32(h, 20, 1920);
    put32(h, 24, 1080);
    put32(h, 28, 30000);
    put32(h, 32, 1001);
    put32(h, 40, 2);
    put32(h, 48 + 16, 7);
    put32(h, 48 + 20, 9);

    let info, ok = video::parse_bk2(b, 10000);
    check::that(ok, "bk2 parses");
    check::eq(info.width, 1920, "bk2 width");
    check::eq(info.height, 1080, "bk2 height");
    check::eq(info.frames, 300, "bk2 frames");
    check::eq(info.total_size, 4096, "bk2 total size");
    check::that(video::seconds(info) > 10.0 && video::seconds(info) < 10.02, "bk2 seconds");
    let short_info, fits = video::parse_bk2(b, 4095);
    check::that(!fits, "bk2 larger than what is left rejected");
    let ids = video::read_audio_track_ids(b);
    check::that(ids.len == 2 && ids[0] == 7 && ids[1] == 9, "bk2 audio track ids");

    h[3] = 'f';
    let old_ids = video::read_audio_track_ids(b);
    check::that(old_ids.len == 2 && old_ids[0] == 0 && old_ids[1] == 7, "bk2 pre-g track table at 44");
    put32(h, 16, 299);
    let mismatch, mok = video::parse_bk2(b, 10000);
    check::that(!mok, "bk2 frame count mismatch rejected");
    let none, nok = video::parse_bk2(b[..43], 10000);
    check::that(!nok, "bk2 short header rejected");
}

// Garbage must decode to something without aborting, and no operand text
// may outgrow Instruction's fixed capacity.
fn test_robustness() {
    // VOP3 at its longest: three negated, absolute named sources and clamp.
    let srcs: u32 = 239 | 239 << 9 | 239 << 18 | 7 << 29;
    var worst: u8[>..] = [];
    let fma: u32 = 0xd4000000 | 0x14b << 16 | 0x8000 | 0x700 | 0xff;
    le_words(worst, [fma, srcs]);
    let wi = shaders::decode(worst);
    check::that(wi.len == 1 && wi[0].operands == str("v255", ", -|src_pops_exiting_wave_id|".repeat_3(), " clamp"),
                "longest vop3 operands");

    var r = rng { 0x5eed };
    var longest = 0;
    var rendered = true;
    let entry = default<shaders::ShaderEntry>();
    for round in 2000 {
        var code: u8[>..] = [];
        for k in 24 { le_words(code, [r.rand_u64() as! u32]); }
        code.append([0x7f, 0x01]);             // a ragged tail
        let insns = shaders::decode(code);
        for insn in insns { longest = max(longest, insn.operands.len); }
        let text = shaders::listing(entry, [], code);
        let hlsl = shaders::pseudo_hlsl(entry, code);
        rendered = rendered && text.len > 0 && hlsl.len > 0;
    }
    check::that(rendered, "random code renders");
    check::that(longest < 120, str("random operands stay short: ", longest));

    var raw: u8[>..] = [];
    sample_cache(raw);
    var cache = shaders::Ps09Cache { raw: raw, .. };
    for round in 500 {
        let at = r.rand_range(raw.len);
        raw[at] = r.rand_u64() as! u8;
        cache.parse_ps09(raw);
    }
    check::that(true, "corrupted caches parse or fail without aborting");
}

fn repeat_3(s: const u8[:]) -> u8[>..] { str(s, s, s) }

fn test_shaders() {
    test_decode();
    test_classify();
    test_ps09();
    test_bk2();
    test_robustness();
}
