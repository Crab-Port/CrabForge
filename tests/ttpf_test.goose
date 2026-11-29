import std;
import os;
import core.zlib;
import core.deflate;
import core.ttpf.format;
import core.ttpf.gfx10_layout;
import core.ttpf.texture;
import core.ttpf.bcpack;
import core.ttpf.bcn;
import core.ttpf.store;
import core.ttpf.decoder;
import core.imaging.png;
import core.imaging.alpha_analysis;
import tests.check;

fn layout_of(sw: ttpf::Swizzle, w: u32, h: u32, mips: u32, bpe: u32) -> ttpf::Gfx10Layout {
    let l, ok = ttpf::create(sw, w, h, mips, bpe);
    check::that(ok, str("layout ", w, "x", h, " mips ", mips, " bpe ", bpe, " created"));
    return l;
}

// Gfx10LayoutTests.cs
fn test_layout_sizes() {
    check::eq(layout_of(ttpf::Swizzle.S4K, 16, 16, 6, 8).total, 4096, "S4K 16x16x6 bpe8 total");

    let l = layout_of(ttpf::Swizzle.S4K, 32, 32, 7, 8);
    check::eq(l.total, 12288, "S4K 32x32x7 total");
    check::eq(l.mips[0].offset, 4096, "S4K 32x32x7 mip0 offset");
    check::that(l.mips[1].is_tail, "S4K 32x32x7 mip1 in tail");
    check::eq(l.mips[1].tail_x, 16, "S4K 32x32x7 mip1 tail x");
    check::eq(l.mips[1].tail_y, 0, "S4K 32x32x7 mip1 tail y");

    check::eq(layout_of(ttpf::Swizzle.S4K, 32, 16, 6, 16).total, 16384, "S4K 32x16x6 bpe16 total");
}

fn test_layout_arrays_and_cubes() {
    var l = layout_of(ttpf::Swizzle.D64K, 64, 64, 9, 16);
    ttpf::with_slices(l, 8);
    check::eq(l.total, 1 << 20, "D64K array total");
    let a, b = ttpf::mip_span(l, 0);
    check::eq(a, 8 * 65536, "D64K array mip0 start");
    check::eq(b, 9 * 65536, "D64K array mip0 end");
    check::eq(ttpf::addr(l, 0, 3, 0, 0), 11 * 65536, "D64K array slice 3 origin");

    var c = layout_of(ttpf::Swizzle.S4K, 32, 32, 6, 16);
    check::that(ttpf::with_cube_copies(c, 6, 3, false, 0), "cube 3 copies accepted");
    check::eq(c.base, 18 * 4096, "cube 3 copies base");
    check::eq(c.total, (18 + 36) * 4096, "cube 3 copies total");

    var c2 = layout_of(ttpf::Swizzle.S4K, 128, 128, 7, 8);
    check::that(ttpf::with_cube_copies(c2, 6, 4, false, 0), "cube 4 copies accepted");
    check::eq(c2.base, 104 * 4096, "cube 4 copies base");
    check::eq(c2.total, (104 + 258) * 4096, "cube 4 copies total");

    var c3 = layout_of(ttpf::Swizzle.S4K, 32, 32, 6, 16);
    check::that(ttpf::with_cube_copies(c3, 6, 3, true, 12345), "cube with measured base");
    check::eq(c3.base, 12345, "cube measured base kept");
    var c4 = layout_of(ttpf::Swizzle.S4K, 32, 32, 6, 16);
    check::that(!ttpf::with_cube_copies(c4, 6, 0, false, 0), "cube with no copies refused");
}

fn test_layout_s4k_swizzle() {
    let r32 = layout_of(ttpf::Swizzle.S4K, 64, 64, 1, 4);
    check::eq(r32.block_width, 32, "r32 block width");
    check::eq(r32.block_height, 32, "r32 block height");
    check::eq(ttpf::addr(r32, 0, 0, 0, 1), 16, "r32 (0,1)");
    check::eq(ttpf::addr(r32, 0, 0, 4, 0), 128, "r32 (4,0)");
    check::eq(ttpf::addr(r32, 0, 0, 0, 8), 256, "r32 (0,8)");
    check::eq(ttpf::addr(r32, 0, 0, 32, 0), 4096, "r32 (32,0)");
    check::eq(ttpf::addr(r32, 0, 0, 0, 32), 8192, "r32 (0,32)");

    let r16 = layout_of(ttpf::Swizzle.S4K, 64, 32, 1, 2);
    check::eq(r16.block_width, 64, "r16 block width");
    check::eq(r16.block_height, 32, "r16 block height");
    check::eq(ttpf::addr(r16, 0, 0, 0, 1), 16, "r16 (0,1)");
    check::eq(ttpf::addr(r16, 0, 0, 8, 0), 128, "r16 (8,0)");
    check::eq(ttpf::addr(r16, 0, 0, 0, 8), 256, "r16 (0,8)");
    check::eq(ttpf::addr(r16, 0, 0, 32, 0), 2048, "r16 (32,0)");

    let r8 = layout_of(ttpf::Swizzle.S4K, 64, 64, 1, 1);
    check::eq(r8.block_width, 64, "r8 block width");
    check::eq(r8.block_height, 64, "r8 block height");
    check::eq(ttpf::addr(r8, 0, 0, 0, 1), 16, "r8 (0,1)");
    check::eq(ttpf::addr(r8, 0, 0, 15, 15), 255, "r8 (15,15)");
    check::eq(ttpf::addr(r8, 0, 0, 0, 16), 256, "r8 (0,16)");
    check::eq(ttpf::addr(r8, 0, 0, 16, 0), 512, "r8 (16,0)");

    let mips = layout_of(ttpf::Swizzle.S4K, 32, 32, 2, 4);
    check::eq(mips.total, 8192, "S4K 32x32x2 total");
    check::that(mips.mips[1].is_tail, "S4K 32x32x2 mip1 in tail");

    let none, ok = ttpf::create(ttpf::Swizzle.S4K, 4, 4, 1, 3);
    check::that(!ok, "no swizzle equation for 3-byte elements");
}

// TextureFormatTests.cs
fn test_formats() {
    fn maps(dxgi: u32, want: ttpf::TtpfFormat, bpe: u32) {
        let f = ttpf::from_dxgi(dxgi);
        check::that(f == want, str("dxgi ", dxgi, " format"));
        check::eq(ttpf::bytes_per_elem(want), bpe, str("dxgi ", dxgi, " bytes per element"));
    }
    maps(54, ttpf::TtpfFormat.R16F, 2);
    maps(10, ttpf::TtpfFormat.Rgba16F, 8);
    maps(11, ttpf::TtpfFormat.Rgba16, 8);
    maps(65, ttpf::TtpfFormat.R8, 1);
    maps(95, ttpf::TtpfFormat.Bc6U, 16);
    maps(96, ttpf::TtpfFormat.Bc6S, 16);
    maps(72, ttpf::TtpfFormat.Bc1, 8);
    maps(99, ttpf::TtpfFormat.Bc7, 16);
    maps(91, ttpf::TtpfFormat.Bgra8, 4);
    maps(1, ttpf::TtpfFormat.Unknown, 0);
    check::eq(ttpf::block_dim(ttpf::TtpfFormat.Bc5), 4, "BC5 block dim");
    check::eq(ttpf::block_dim(ttpf::TtpfFormat.Rg8), 1, "RG8 block dim");
    check::that(ttpf::dxgi_name(98) == "BC7_UNORM", "dxgi name 98");
    check::that(ttpf::dxgi_name(3) == "DXGI_3", "dxgi name for an unnamed format");

    fn block_of(sw: ttpf::Swizzle, bpe: u32, bw: u32, bh: u32, bytes: u64) {
        let l = layout_of(sw, bw, bh, 1, bpe);
        check::eq(l.block_bytes, bytes, str("bpe ", bpe, " block bytes"));
        check::eq(l.block_width, bw, str("bpe ", bpe, " block width"));
        check::eq(l.block_height, bh, str("bpe ", bpe, " block height"));
    }
    block_of(ttpf::Swizzle.D64K, 4, 128, 128, 65536);
    block_of(ttpf::Swizzle.D64K, 2, 256, 128, 65536);
    block_of(ttpf::Swizzle.D64K, 1, 256, 256, 65536);
    block_of(ttpf::Swizzle.S4K, 4, 32, 32, 4096);
    block_of(ttpf::Swizzle.S4K, 2, 64, 32, 4096);
    block_of(ttpf::Swizzle.S4K, 1, 64, 64, 4096);
}

fn test_half_and_linear() {
    var rgba: u8[>..] = [];
    let half: u8[8] = [0x00, 0x00, 0x00, 0x3c, 0x00, 0x38, 0x00, 0x00];
    ttpf::to_rgba(ttpf::TtpfFormat.R16F, half, 4, 1, rgba);
    check::eq(rgba[0], 0, "R16F 0.0");
    check::eq(rgba[4], 255, "R16F 1.0");
    check::eq(rgba[8], 188, "R16F 0.5 in sRGB");
    check::eq(rgba[11], 255, "R16F alpha");

    rgba.clear();
    let wide: u8[8] = [0x11, 0xaa, 0x22, 0xbb, 0x33, 0xcc, 0x44, 0xdd];
    ttpf::to_rgba(ttpf::TtpfFormat.Rgba16, wide, 1, 1, rgba);
    check::that(bytes_eq(rgba, [0xaa, 0xbb, 0xcc, 0xdd]), "RGBA16 keeps high bytes");

    // Peak 2.0 is over 1, so everything is scaled by 1/2.
    rgba.clear();
    let hdr: u8[8] = [0x00, 0x40, 0x00, 0x3c, 0x00, 0x38, 0x00, 0x3c];
    ttpf::to_rgba(ttpf::TtpfFormat.Rgba16F, hdr, 1, 1, rgba);
    check::that(bytes_eq(rgba, [255, 188, 137, 255]), "RGBA16F exposure");

    rgba.clear();
    let bgra: u8[8] = [1, 2, 3, 4, 5, 6, 7, 8];
    ttpf::to_rgba(ttpf::TtpfFormat.Bgra8, bgra, 2, 1, rgba);
    check::that(bytes_eq(rgba, [3, 2, 1, 4, 7, 6, 5, 8]), "BGRA8 swizzled");

    rgba.clear();
    ttpf::to_rgba(ttpf::TtpfFormat.R8, bgra[0..1], 2, 1, rgba);
    check::that(bytes_eq(rgba, [1, 1, 1, 255, 255, 255, 255, 255]), "R8 grey, short data left white");

    rgba.clear();
    ttpf::to_rgba(ttpf::TtpfFormat.Rg8, bgra[0..2], 1, 1, rgba);
    check::that(bytes_eq(rgba, [1, 2, 0, 255]), "RG8");
}

fn bytes_eq(got: const u8[:], want: const u8[:]) -> bool { got == want }

fn block_pixel(px: u8[64], i: i64) -> u8[4] { [px[i * 4], px[i * 4 + 1], px[i * 4 + 2], px[i * 4 + 3]] }

fn test_bc1_to_bc5() {
    var px: u8[64] = [0; 64];
    // c0 red > c1 blue: four colours; pixels 0-3 take indices 0, 1, 2, 3.
    let four: u8[8] = [0x00, 0xf8, 0x1f, 0x00, 0xe4, 0xe4, 0xe4, 0xe4];
    ttpf::decode_bc1_block(four, px);
    check::that(bytes_eq(block_pixel(px, 0), [255, 0, 0, 255]), "BC1 index 0");
    check::that(bytes_eq(block_pixel(px, 1), [0, 0, 255, 255]), "BC1 index 1");
    check::that(bytes_eq(block_pixel(px, 2), [170, 0, 85, 255]), "BC1 index 2 is 2/3 c0");
    check::that(bytes_eq(block_pixel(px, 3), [85, 0, 170, 255]), "BC1 index 3 is 1/3 c0");

    // c0 <= c1: three colours and punch-through black.
    let three: u8[8] = [0x1f, 0x00, 0x00, 0xf8, 0xe4, 0xe4, 0xe4, 0xe4];
    ttpf::decode_bc1_block(three, px);
    check::that(bytes_eq(block_pixel(px, 2), [127, 0, 127, 255]), "BC1 three-colour midpoint");
    check::that(bytes_eq(block_pixel(px, 3), [0, 0, 0, 0]), "BC1 punch-through");

    // BC2: explicit 4-bit alpha, and its colours never punch through.
    let bc2: u8[16] = [0x10, 0x32, 0x54, 0x76, 0x98, 0xba, 0xdc, 0xfe,
                       0x1f, 0x00, 0x00, 0xf8, 0xe4, 0xe4, 0xe4, 0xe4];
    ttpf::decode_bc2_block(bc2, px);
    check::that(bytes_eq(block_pixel(px, 3), [170, 0, 85, 51]), "BC2 four colours and alpha 3 * 17");
    check::eq(px[15 * 4 + 3], 255, "BC2 alpha 15 * 17");

    // Alpha / component blocks: pixel i takes index i % 8.
    var idx: u64 = 0;
    for i in 16 { idx |= ((i % 8) as u64) << (3 * i); }
    var eight: u8[8] = [255, 0, 0, 0, 0, 0, 0, 0];
    var six: u8[8] = [0, 255, 0, 0, 0, 0, 0, 0];
    for k in 6 {
        eight[2 + k] = (idx >> (8 * k)) as! u8;
        six[2 + k] = (idx >> (8 * k)) as! u8;
    }
    var bc3: u8[16] = [0; 16];
    bc3[0..8].copy_from(eight);
    bc3[8..16].copy_from(four);
    ttpf::decode_bc3_block(bc3, px);
    check::eq(px[2 * 4 + 3], 219, "BC3 alpha 6/7 rounds up");
    check::eq(px[3 * 4 + 3], 182, "BC3 alpha 5/7");
    check::that(bytes_eq(block_pixel(px, 3), [85, 0, 170, 182]), "BC3 colour beside alpha");

    ttpf::decode_bc4_block(six, px);
    check::that(bytes_eq(block_pixel(px, 2), [51, 0, 0, 255]), "BC4 six-value 1/5");
    check::that(bytes_eq(block_pixel(px, 3), [102, 0, 0, 255]), "BC4 six-value 2/5");
    check::that(bytes_eq(block_pixel(px, 6), [0, 0, 0, 255]), "BC4 six-value zero");
    check::that(bytes_eq(block_pixel(px, 7), [255, 0, 0, 255]), "BC4 six-value full");

    var bc5: u8[16] = [0; 16];
    bc5[0..8].copy_from(six);
    bc5[8..16].copy_from(eight);
    ttpf::decode_bc5_block(bc5, px);
    check::that(bytes_eq(block_pixel(px, 2), [51, 219, 0, 255]), "BC5 red and green");

    // A 3x3 image takes the top-left of its one block; missing data is a zero block.
    var rgba: u8[>..] = [];
    ttpf::to_rgba(ttpf::TtpfFormat.Bc1, four, 3, 3, rgba);
    check::eq(rgba.len, 36, "BC1 3x3 size");
    check::that(bytes_eq(rgba[8..12], [170, 0, 85, 255]), "BC1 3x3 pixel (2,0)");
    rgba.clear();
    ttpf::to_rgba(ttpf::TtpfFormat.Bc1, four[0..0], 4, 4, rgba);
    check::that(bytes_eq(rgba[0..4], [0, 0, 0, 255]), "BC1 padded with a zero block");
}

// Writes n bits of v at *pos into a 128-bit little-endian block.
fn put_bits(b: u8[16]&, pos: i64&, v: u64, n: i64) {
    for k in n {
        let at = pos + k;
        b[at / 8] |= (((v >> k) & 1) << (at % 8)) as u8;
    }
    pos += n;
}

fn test_bc7() {
    var px: u8[64] = [0; 64];
    // Mode 6: endpoint 0 all 0 (p-bit 0), endpoint 1 all 0x7f (p-bit 1 -> 255);
    // pixel i has index i (pixel 0 is the anchor, 3 bits).
    var b: u8[16] = [0; 16];
    var pos = 0;
    put_bits(b, pos, 1 << 6, 7);
    for ch in 4 { put_bits(b, pos, 0, 7); put_bits(b, pos, 0x7f, 7); }
    put_bits(b, pos, 0, 1);
    put_bits(b, pos, 1, 1);
    put_bits(b, pos, 0, 3);
    for i in 1..16 { put_bits(b, pos, i as u64, 4); }
    check::eq(pos, 128, "BC7 mode 6 block fills 128 bits");
    ttpf::decode_bc7_block(b, px);
    check::that(bytes_eq(block_pixel(px, 0), [0, 0, 0, 0]), "BC7 mode 6 index 0");
    check::that(bytes_eq(block_pixel(px, 1), [16, 16, 16, 16]), "BC7 mode 6 index 1 (weight 4)");
    check::that(bytes_eq(block_pixel(px, 8), [135, 135, 135, 135]), "BC7 mode 6 index 8 (weight 34)");
    check::that(bytes_eq(block_pixel(px, 15), [255, 255, 255, 255]), "BC7 mode 6 index 15");

    // Mode 5 with rotation 1: alpha and red trade places.
    var r: u8[16] = [0; 16];
    pos = 0;
    put_bits(r, pos, 1 << 5, 6);
    put_bits(r, pos, 1, 2);
    put_bits(r, pos, 0x7f, 7);
    put_bits(r, pos, 0x7f, 7);
    pos += 28;
    put_bits(r, pos, 0x10, 8);
    put_bits(r, pos, 0x10, 8);
    ttpf::decode_bc7_block(r, px);
    check::that(bytes_eq(block_pixel(px, 5), [0x10, 0, 0, 255]), "BC7 mode 5 rotation swaps red and alpha");

    let reserved: u8[16] = [0; 16];
    ttpf::decode_bc7_block(reserved, px);
    check::that(bytes_eq(block_pixel(px, 9), [255, 0, 255, 255]), "BC7 reserved mode is magenta");
}

fn test_bc6h() {
    var px: f32[48] = [0.0; 48];
    // Mode 11 (5-bit mode 3): one subset, 10-bit endpoints, indices all 0.
    var b: u8[16] = [0; 16];
    var pos = 0;
    put_bits(b, pos, 3, 5);
    put_bits(b, pos, 0x3ff, 10);     // r0: the top code unquantizes to 0xffff
    put_bits(b, pos, 0, 10);         // g0
    put_bits(b, pos, 512, 10);       // b0
    ttpf::decode_bc6_block(b, false, px);
    check::eq(px[0], 65504.0, "BC6H unsigned max red");
    check::eq(px[1], 0.0, "BC6H unsigned zero green");
    check::eq(px[2], 1.5146484375, "BC6H unsigned mid blue");
    check::eq(px[45], 65504.0, "BC6H pixel 15 red");

    // Signed: 0x3ff sign-extends to -1.
    ttpf::decode_bc6_block(b, true, px);
    check::eq(px[0], -0.000005543231964111328, "BC6H signed -1");

    var bad: u8[16] = [0; 16];
    bad[0] = 19;
    ttpf::decode_bc6_block(bad, false, px);
    check::that(px[3] == 1.0 && px[4] == 0.0 && px[5] == 1.0, "BC6H invalid mode is magenta");

    // Through to_rgba: peak 65504 sets the exposure, so red is white.
    var rgba: u8[>..] = [];
    ttpf::to_rgba(ttpf::TtpfFormat.Bc6U, b, 4, 4, rgba);
    check::that(bytes_eq(rgba[0..4], [255, 0, 0, 255]), "BC6H tone-mapped");
}

fn test_bcpack() {
    check::eq(ttpf::back_distance(2), 1, "BCPack back distance even");
    check::eq(ttpf::back_distance(3), 254, "BCPack back distance odd");
    check::eq(ttpf::signed(4), 2, "BCPack signed even");
    check::eq(ttpf::signed(3), -2, "BCPack signed odd");
    let codes: u8[4] = [1, 2, 3, 0];
    check::eq(ttpf::quadrant_mask(3, codes), (1 << 20 | 2 << 22 | 3 << 28), "BCPack quadrant 3 mask");

    // Two blocks: the second predicts from the first (distance 1) and steps every field by -1.
    var lanes: u16[24] = [0; 24];
    lanes[1] = 2;
    let first: u16[6] = [62, 126, 0, 0, 0, 62];
    for k in 6 { lanes[(2 + k) * 2] = first[k]; lanes[(2 + k) * 2 + 1] = 1; }
    for q in 4 { lanes[(8 + q) * 2 + 1] = 1; }
    var out: u8[>..] = [];
    ttpf::assemble_bc1(lanes, 2, ttpf::BC1_WINDOW, ttpf::QUADRANT_BITS, out);
    check::that(bytes_eq(out, [0xe0, 0xff, 0x1f, 0x00, 0xaa, 0xaa, 0xaa, 0xaa,
                        0xdf, 0xf7, 0xfe, 0xff, 0xff, 0xff, 0xff, 0xff]), "BCPack BC1 assembly");

    // A distance reaching before block 0 reads the window.
    var w: u16[12] = [0; 12];
    w[0] = 1;
    out.clear();
    ttpf::assemble_bc1(w, 1, ttpf::BC1_WINDOW, ttpf::QUADRANT_BITS, out);
    check::that(bytes_eq(out[0..4], [0xa6, 0x3b, 0xc7, 0x43]), "BCPack BC1 window prediction");

    var lane_out: u16[>..] = [];
    check::that(!ttpf::decode_bc1_lanes("", 4, lane_out), "BCPack empty stream refused");
    lane_out.clear();
    check::that(!ttpf::decode_bc1_lanes("not a bcpack stream at all", 4, lane_out), "BCPack garbage refused");
    out.clear();
    check::that(!ttpf::decode_bc1("xyz", 0, out), "BCPack zero blocks refused");
}

fn fixture(name: const u8[:]) -> u8[>..] { str(resource_dir(), "tests/data/", name) }

fn find_texture(s: const ttpf::TtpfStore&, hash: u64) -> i64 {
    for t, i in s.textures { if t.hash == hash { return i; } }
    return -1;
}

fn test_store() {
    var s = ttpf::TtpfStore { .. };
    let err = ttpf::open(fixture("ttpf_store.bin"), s);
    check::that(err.len == 0, str("store opens: ", err));
    check::eq(s.chunks.len, 4, "store chunks stop at the zero entry");
    check::eq(s.virt_size, 0x18000, "store virtual size");
    check::eq(s.chunks[1].virt_offset, 0x2000, "chunk 1 virtual offset");
    check::eq(s.chunks[2].flags, 0x88, "chunk 2 flags");
    check::eq(s.textures.len, 5, "store textures");

    let a .= s.textures[find_texture(s, 0x1111222233334444)];
    check::eq(a.width, 32, "texture A width");
    check::that(ttpf::format_name(a) == "R8G8B8A8_UNORM", "texture A format");
    check::that(ttpf::hash_hex(a) == "1111222233334444", "texture A hash");
    check::eq(a.size, 4096, "texture A size");
    var tex = ttpf::DecodedTexture { .. };
    let a_err = ttpf::decode(s, a, 0, tex);
    check::that(a_err.len == 0, str("texture A decodes: ", a_err));
    var picture_ok = tex.width == 32 && tex.height == 32 && tex.rgba.len == 32 * 32 * 4;
    for y in 32 {
        for x in 32 {
            let o = (y * 32 + x) * 4;
            let want: u8[4] = [(x * 8) as u8, (y * 8) as u8, (x ^ y) as u8, (255 - x) as u8];
            if picture_ok && tex.rgba[o..o + 4] != want { picture_ok = false; }
        }
    }
    check::that(picture_ok, "texture A untiles to its picture");

    // B is BC1 in the zlib chunk: block (bx, by) is flat colour c0.
    let b .= s.textures[find_texture(s, 0x5555666677778888)];
    let b_err = ttpf::decode(s, b, 0, tex);
    check::that(b_err.len == 0, str("texture B decodes: ", b_err));
    var blocks_ok = tex.rgba.len == 16 * 16 * 4;
    for by in 4 {
        for bx in 4 {
            let c0 = 0x8000 | ((bx * 9 + by * 3) << 5) | ((bx + by * 7) & 31);
            let g = (c0 >> 5) & 63;
            let bl = c0 & 31;
            let want: u8[4] = [132, ((g << 2) | (g >> 4)) as u8, ((bl << 3) | (bl >> 2)) as u8, 255];   // red 16 of 31
            let o = ((by * 4 + 3) * 16 + bx * 4 + 2) * 4;
            if blocks_ok && tex.rgba[o..o + 4] != want { blocks_ok = false; }
        }
    }
    check::that(blocks_ok, "texture B decodes its BC1 blocks");

    var chain = ttpf::MipChain { .. };
    check::that(ttpf::read_blocks(s, b, 0, chain).len == 0, "texture B block chain reads");
    check::eq(ttpf::level_count(chain), 1, "texture B chain levels");
    check::eq(ttpf::level(chain, 0).len, 4 * 4 * 8, "texture B chain level 0 bytes");

    let c .= s.textures[find_texture(s, 0x0123456789abcdef)];
    check::that(ttpf::decode(s, c, 0, tex) == "4096 bytes in BCPack chunks, no mip outside them (Xbox hardware codec).",
                "texture C in a BCPack chunk");
    check::eq(ttpf::bcpack_bytes(s, c.virt, 4096), 4096, "texture C BCPack bytes");

    let d .= s.textures[find_texture(s, 0xaaaabbbbccccdddd)];
    check::eq(ttpf::declared_mips(d), 1, "texture D declares 1 mip");
    check::eq(ttpf::mips(d), 2, "texture D fitted to 2 mips");
    check::eq(d.size, 20480, "texture D size after fitting");
    check::eq(ttpf::full_mip_chain(d), 7, "texture D full mip chain");

    var bad = ttpf::TtpfStore { .. };
    check::that(ttpf::open(fixture("ttpf_badzlib.bin"), bad).len == 0, "corrupt-chunk store opens");
    let bad_b .= bad.textures[find_texture(bad, 0x5555666677778888)];
    let bad_err = ttpf::decode(bad, bad_b, 0, tex);
    check::that(starts_with(bad_err, "invalid zlib data"), str("corrupt zlib chunk reported: ", bad_err));

    var other = ttpf::TtpfStore { .. };
    check::that(ttpf::open(fixture("zlib_plain.bin"), other) == "Not an RDS5 (TTPF) store.", "not a store");
    check::that(ttpf::open(fixture("ttpf_short.bin"), other) == "Attempted to read past the end of the stream.",
                "short store");
    check::that(starts_with(ttpf::open(fixture("ttpf_missing.bin"), other), "Could not find file"), "missing store");
    check::that(ttpf::grouped(1234567) == "1,234,567", "N0 grouping");
}

fn test_deflate() {
    fn round_trip(data: const u8[:], name: const u8[:]) -> i64 {
        var z: u8[>..] = [];
        zlib::compress(data, z);
        var back: u8[>..] = [];
        let used, st = zlib::inflate(z, back);
        check::eq(st, zlib::OK, str("deflate ", name, " status"));
        check::eq(used, z.len, str("deflate ", name, " consumed"));
        check::that(back == data, str("deflate ", name, " round trip"));
        return z.len;
    }
    round_trip("", "empty");
    round_trip("a", "one byte");
    var runs: u8[>..] = [];
    for i in 5000 { runs.push('x'); }
    check::that(round_trip(runs, "long run") < 100, "deflate long run shrinks");
    var noise: u8[>..] = [];
    var r = rng { 12345 };
    for i in 70000 { noise.push(r.rand_int(256) as u8); }
    round_trip(noise, "noise");
    var far: u8[>..] = [];
    far.append(noise[0..1000]);
    far.append(noise[2000..34000]);
    far.append(noise[0..1000]);       // a repeat just inside the 32 KB window
    far.append(noise[0..3000]);
    round_trip(far, "window edge");
    let text = embed_file("data/zlib_plain.bin");
    check::that(round_trip(text, "text") < text.len / 2, "deflate text halves");
}

fn test_png() {
    var rgba: u8[>..] = [];
    for y in 3 { for x in 5 { rgba.append([(x * 50) as u8, (y * 100) as u8, 7, 255]); } }
    var png: u8[>..] = [];
    check::that(imaging::png_write_to(png, rgba, 5, 3), "PNG written");
    check::that(bytes_eq(png[0..8], [0x89, 'P', 'N', 'G', 0x0d, 0x0a, 0x1a, 0x0a]), "PNG signature");
    check::that(png[12..16] == "IHDR" && bytes_eq(png[16..24], [0, 0, 0, 5, 0, 0, 0, 3]), "PNG IHDR size");
    check::that(bytes_eq(png[24..29], [8, 6, 0, 0, 0]), "PNG IHDR RGBA8");
    check::that(bytes_eq(png[png.len - 12..png.len], [0, 0, 0, 0, 'I', 'E', 'N', 'D', 0xae, 0x42, 0x60, 0x82]), "PNG IEND and CRC");
    let idat_len = (png[33] as i64) << 24 | (png[34] as i64) << 16 | (png[35] as i64) << 8 | png[36];
    check::that(png[37..41] == "IDAT", "PNG IDAT follows IHDR");
    var raw: u8[>..] = [];
    let used, st = zlib::inflate(png[41..41 + idat_len], raw);
    check::eq(st, zlib::OK, "PNG IDAT inflates");
    check::that(raw.len == 3 * 21 && raw[0] == 0 && raw[22..42] == rgba[20..40], "PNG rows filtered with None");
    check::that(!imaging::png_write_to(png, rgba[0..10], 5, 3), "PNG refuses short pixels");
}

fn test_alpha() {
    var magenta: u8[>..] = [];
    for i in 100 { magenta.append([255, 0, 255, 255]); }
    check::that(imaging::is_magenta_placeholder(magenta), "magenta placeholder");
    var grey: u8[>..] = [];
    for i in 100 { grey.append([128, 128, 128, 255]); }
    check::that(!imaging::is_magenta_placeholder(grey), "grey is no placeholder");
    check::that(!imaging::is_magenta_placeholder(""), "empty is no placeholder");

    var cut: u8[>..] = [];
    for i in 64 { cut.append([0, 0, 0, if i % 8 < 4 { 0 } else { 255 }]); }
    check::that(imaging::is_cutout(cut), "half clear, half solid is a cutout");
    check::that(!imaging::is_cutout(grey), "solid is no cutout");
    var soft: u8[>..] = [];
    for i in 64 { soft.append([0, 0, 0, 128]); }
    check::that(!imaging::is_cutout(soft), "half-transparent is no cutout");
}

fn test_ttpf() {
    test_layout_sizes();
    test_layout_arrays_and_cubes();
    test_layout_s4k_swizzle();
    test_formats();
    test_half_and_linear();
    test_bc1_to_bc5();
    test_bc7();
    test_bc6h();
    test_bcpack();
    test_store();
    test_deflate();
    test_png();
    test_alpha();
}
