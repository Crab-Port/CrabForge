// One texture entry of a TTPF store's ETPF index.

import std;
import core.ttpf.format;
import core.ttpf.gfx10_layout;
namespace ttpf;

struct TtpfTexture {
    hash: u64,
    width: u32,
    height: u32,
    dxgi_format: u32,
    virt: u64,
    d0: u32,
    d1: u32,
    loc: u64,
    size: u64 = 0,
    has_cube_base: bool = false,
    cube_base: u64 = 0,
    // Set by fit_mips_to when the store's spacing proves the header wrong; 0 = none.
    fitted_mips: u32 = 0,
}

fn tile_mode(t: const TtpfTexture&) -> u32 { (t.d1 >> 24) & 0xf }

fn is_cube(t: const TtpfTexture&) -> bool { let m = tile_mode(t); m >= 9 && m <= 12 }

fn declared_mips(t: const TtpfTexture&) -> u32 {
    if is_cube(t) { max(t.d0 >> 28, 1) } else { (t.d0 >> 28) + 1 }
}

fn mips(t: const TtpfTexture&) -> u32 {
    if t.fitted_mips != 0 { t.fitted_mips } else { declared_mips(t) }
}

fn full_mip_chain(t: const TtpfTexture&) -> u32 { (64 - clz(max(t.width, t.height))) as u32 }

fn slices(t: const TtpfTexture&) -> u32 { ((t.d1 >> 10) & 0x3ff) + 1 }

fn format_of(t: const TtpfTexture&) -> TtpfFormat { from_dxgi(t.dxgi_format) }

fn format_name(t: const TtpfTexture&) -> u8[>..] { dxgi_name(t.dxgi_format) }

fn hash_hex(t: const TtpfTexture&) -> u8[>..] {
    var s: u8[>..] = [];
    format_uint(s, t.hash, 16, 16, '0');
    return s;
}

fn swizzle(t: const TtpfTexture&) -> Swizzle, bool {
    let m = tile_mode(t);
    if m == 0 { return Swizzle.D64K, true; }
    if (m >= 1 && m <= 3) || is_cube(t) { return Swizzle.S4K, true; }
    return Swizzle.S4K, false;
}

// The texture's layout, or false for an unknown format or tile mode. Built
// fresh on each call: it is cheap, and cannot go stale after fit_mips_to.
fn layout(t: const TtpfTexture&) -> Gfx10Layout, bool {
    let fmt = format_of(t);
    let sw, sw_ok = swizzle(t);
    if fmt == TtpfFormat.Unknown || !sw_ok { return default<Gfx10Layout>(), false; }
    let bd = block_dim(fmt);
    var l, ok = create(sw, div_ceil(t.width, bd), div_ceil(t.height, bd), mips(t), bytes_per_elem(fmt));
    if !ok { return l, false; }
    if is_cube(t) {
        let cube_ok = with_cube_copies(l, slices(t), tile_mode(t) - 8, t.has_cube_base, t.cube_base);
        return l, cube_ok;
    }
    with_slices(l, slices(t));
    return l, true;
}

fn decodable(t: const TtpfTexture&) -> bool { let l, ok = layout(t); ok }

fn layout_total(t: const TtpfTexture&) -> u64 { let l, ok = layout(t); if ok { l.total } else { 0 } }

// Headers sometimes declare the wrong mip count; when exactly one count
// makes the layout fill `span` (the distance to the next texture), use it.
fn fit_mips_to(t: TtpfTexture&, span: u64) -> bool {
    if tile_mode(t) > 3 { return false; }
    let current, has_current = layout(t);
    if !has_current || current.total == span { return false; }
    let sw, sw_ok = swizzle(t);
    if !sw_ok { return false; }
    let fmt = format_of(t);
    let bd = block_dim(fmt);
    var fit: u32 = 0;
    for m: u32 in 1..full_mip_chain(t) + 1 {
        var l, ok = create(sw, div_ceil(t.width, bd), div_ceil(t.height, bd), m, bytes_per_elem(fmt));
        if !ok { continue; }
        with_slices(l, slices(t));
        if l.total != span { continue; }
        if fit != 0 { return false; }
        fit = m;
    }
    if fit == 0 || fit == mips(t) { return false; }
    t.fitted_mips = fit;
    t.size = layout_total(t);
    return true;
}
