// The 64-byte RPF9 archive header. Fields whose meaning is unknown keep
// neutral names; the three constants have held for every archive seen and
// `constants_match` flags one that differs.

import std;
import core.bytes;
namespace rpf9;

let HEADER_SIZE = 64;
let MAGIC = "9FPR";
let EXPECTED_CONST_18: u32 = 293376;
let EXPECTED_CONST_1C: u32 = 336;
let EXPECTED_CONST_30: u32 = 16;

struct Header {
    toc_end: u32,
    toc_field_b: u32,
    names_size: u32,
    toc_hash: u64,
    const18: u32,
    const1c: u32,
    unk_a: u16,
    unk_b: u16,
    count: u32,
    key_id: u32,
    flags: u32,
    const30: u32,
}

fn shape(h: Header) -> u8 { (h.flags & 0xff) as! u8 }
fn tail_size(h: Header) -> u32 { h.toc_end - h.toc_field_b }

fn toc_hash_hex(h: Header) -> u8[>..] {
    var s: u8[>..] = [];
    format_uint(s, h.toc_hash, 16, 16, '0');
    return s;
}

fn constants_match(h: Header) -> bool {
    h.const18 == EXPECTED_CONST_18 && h.const1c == EXPECTED_CONST_1C && h.const30 == EXPECTED_CONST_30
}

// False for a buffer shorter than the header or one without the magic.
fn read_header(d: const u8[:]) -> Header, bool {
    if d.len < HEADER_SIZE || d[..4] != MAGIC { return default<Header>(), false; }
    return Header {
        toc_end: bytes::u32le(d, 0x04),
        toc_field_b: bytes::u32le(d, 0x08),
        names_size: bytes::u32le(d, 0x0c),
        toc_hash: bytes::u64be(d, 0x10),
        const18: bytes::u32le(d, 0x18),
        const1c: bytes::u32le(d, 0x1c),
        unk_a: bytes::u16le(d, 0x20),
        unk_b: bytes::u16le(d, 0x22),
        count: bytes::u32le(d, 0x24),
        key_id: bytes::u32le(d, 0x28),
        flags: bytes::u32le(d, 0x2c),
        const30: bytes::u32le(d, 0x30),
    }, true;
}
