// What a decompressed stream is, judged from its first bytes.

import std;
import core.bytes;
namespace carve;

enum Kind { Resource, RageObj, Xml, Rbf, Pso, Gfx, Dds, Png, Text, Bin, Audio, Video, Shader }

fn starts_new_file(k: Kind) -> bool {
    match k {
        Resource, RageObj, Pso, Rbf, Gfx, Dds, Png, Shader => true,
        _ => false,
    }
}

fn is_alpha(c: u8) -> bool { (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') }

fn u32_or0(b: const u8[:], o: i64) -> u32 { bytes::u32le(b, o) }

// The kind and, for resources and unknown binaries, a tag word.
fn kind_of(h: const u8[:]) -> Kind, u32 {
    let body = if starts_with(h, "\xef\xbb\xbf") { h[3..] } else { h };
    if starts_with(body, "<?xml") || (body.len > 1 && body[0] == '<' && is_alpha(body[1])) { return Kind.Xml, 0; }
    if starts_with(h, "RBF0") { return Kind.Rbf, 0; }
    if starts_with(h, "PS\0\t") { return Kind.Shader, 0; }
    if starts_with(h, "PSIN") { return Kind.Pso, 0; }
    if starts_with(h, "GFX") || starts_with(h, "CFX") { return Kind.Gfx, 0; }
    if starts_with(h, "DDS ") { return Kind.Dds, 0; }
    if starts_with(h, "\x89PNG") { return Kind.Png, 0; }

    if h.len >= 0x18 && h[0x10..0x14] == "0DRP" { return Kind.Resource, u32_or0(h, 0x14); }

    let p = u32_or0(h, 8);
    if h.len >= 16 && (p & 0xf0000000) == 0x50000000 && u32_or0(h, 12) == 0 { return Kind.RageObj, 0; }

    let cap = min(128, h.len);
    var printable = 0;
    for c in h[..cap] {
        if c == '\n' || c == '\r' || c == '\t' || (c >= 0x20 && c < 0x7f) { printable++; }
    }
    if h.len >= 32 && printable * 100 / cap > 95 { return Kind.Text, 0; }

    return Kind.Bin, u32_or0(h, 0);
}

// Sub-type label and file extension, as the index and exports show them.
fn describe(kind: Kind, tag: u32, sub: u8[..16]&, ext: u8[..12]&) {
    sub.clear();
    ext.clear();
    match kind {
        Xml => ext.append("xml"),
        Rbf => ext.append("rbf"),
        Shader => { sub.append("ps09"); ext.append("psocache"); },
        Pso => ext.append("pso"),
        Gfx => ext.append("gfx"),
        Dds => ext.append("dds"),
        Png => ext.append("png"),
        Resource => { format_uint(sub, tag, 16); ext.push('r'); format_uint(ext, tag, 16); },
        RageObj => ext.append("rsc"),
        Text => ext.append("txt"),
        _ => { format_uint(sub, tag, 16, 8, '0'); ext.append("bin"); },
    }
}
