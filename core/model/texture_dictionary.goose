// Standalone texture dictionaries (.ytd-like resources): a hash array and a
// texture pointer array at the page start.

import std;
import core.bytes;
import core.carve.resource;
import dictionary;
import core.ttpf.format;
import core.model.embedded_textures;
namespace model;

fn probe_off(p: u64, len: i64) -> i64 {
    let o = (p & 0x0fffffff) as i64;
    return if p >> 28 == 5 && o < len { o } else { -1 };
}

fn graphic(s: const u8[:]) -> bool { for c in s { if c < 0x21 || c > 0x7e { return false; } } return true; }

fn all_zero(s: const u8[:]) -> bool { for c in s { if c != 0 { return false; } } return true; }

// C# TextureDictionary.Probe: a name for the dictionary and its texture
// count, or false when the page does not look like one.
fn probe_texture_dictionary(sys: const u8[:]) -> u8[>..], i64, bool {
    var name: u8[>..] = [];
    if sys.len < 0x40 { return name, 0, false; }
    let hash_ptr = bytes::u64le(sys, 0x20);
    let tex_ptr = bytes::u64le(sys, 0x30);
    let hash_count = bytes::u16le(sys, 0x28) as i64;
    let count = bytes::u16le(sys, 0x38) as i64;
    let cap = bytes::u16le(sys, 0x3a) as i64;
    let arr = probe_off(tex_ptr, sys.len);
    if probe_off(hash_ptr, sys.len) < 0 || arr < 0 { return name, 0, false; }
    if count < 1 || count > 2048 || count != hash_count || count > cap || arr + 8 > sys.len { return name, 0, false; }
    let tp = probe_off(bytes::u64le(sys, arr), sys.len);
    if tp < 0 || tp + 0x44 > sys.len { return name, 0, false; }
    if bytes::u64le(sys, tp + 0x18) >> 28 != 6 { return name, 0, false; }
    let w = bytes::u16le(sys, tp + 0x38);
    let h = bytes::u16le(sys, tp + 0x3a);
    if w < 4 || w > 8192 || h < 4 || h > 8192 || ttpf::from_dxgi(sys[tp + 0x3f]) == ttpf::TtpfFormat.Unknown { return name, 0, false; }

    format(name, "txd_", count, "tex");
    let no = probe_off(bytes::u64le(sys, tp + 0x30), sys.len);
    if no >= 0 {
        var s = sys[no..];
        if s.len >= 8 && all_zero(s[..8]) { s = s[8..]; }
        let end = position(s, 0);
        if end >= 2 && end < 96 && graphic(s[..end]) {
            name.clear();
            name.append(s[..end]);
        }
    }
    return name, count, true;
}

// C# TextureDictionary.Read: the dictionary's textures, which sit at the page start.
fn read_texture_dictionary(r: carve::Res, out: dictionary<i64, EmbeddedTexture>&) { read_embedded(r, 0, out); }

struct TexHash { tex_off: i64, hash: u64 }

// C# TextureDictionary.Hashes: each texture struct with its hash.
fn texture_dictionary_hashes(r: carve::Res, out: TexHash[>..]&) {
    let h = r.sys_off(r.u64at(0x20));
    let arr = r.sys_off(r.u64at(0x30));
    if h < 0 || arr < 0 { return; }
    let n = r.u16at(0x38) as i64;
    for i in n {
        let tp = r.sys_off(r.u64at(arr + 8 * i));
        if tp >= 0 { out.push(TexHash { tex_off: tp, hash: r.u64at(h + 8 * i) }); }
    }
}
