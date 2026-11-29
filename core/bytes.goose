// Little- and big-endian reads that never abort.
//
// Game files are untrusted: an offset read out of a file can point
// anywhere. In C# an out-of-range read threw and a catch further up turned
// it into "not this format"; in Goose an out-of-range index aborts the
// program. These readers return 0 for any read that does not fit, so a
// parser stays alive on hostile input and checks `fits` where a zero would
// be ambiguous.

import std;
import binary;
namespace bytes;

fn fits(d: const u8[:], at: i64, size: i64) -> bool { binary::range_ok(d, at, size) }

fn u8at(d: const u8[:], at: i64) -> u8 { let v, ok = binary::read_u8(d, at); v }
fn u16le(d: const u8[:], at: i64) -> u16 { let v, ok = binary::read_u16le(d, at); v }
fn u32le(d: const u8[:], at: i64) -> u32 { let v, ok = binary::read_u32le(d, at); v }
fn u64le(d: const u8[:], at: i64) -> u64 { let v, ok = binary::read_u64le(d, at); v }
fn i16le(d: const u8[:], at: i64) -> i16 { let v, ok = binary::read_i16le(d, at); v }
fn i32le(d: const u8[:], at: i64) -> i32 { let v, ok = binary::read_i32le(d, at); v }
fn i64le(d: const u8[:], at: i64) -> i64 { let v, ok = binary::read_i64le(d, at); v }
fn f32le(d: const u8[:], at: i64) -> f32 { let v, ok = binary::read_f32le(d, at); v }
fn u16be(d: const u8[:], at: i64) -> u16 { let v, ok = binary::read_u16be(d, at); v }
fn u32be(d: const u8[:], at: i64) -> u32 { let v, ok = binary::read_u32be(d, at); v }
fn u64be(d: const u8[:], at: i64) -> u64 { let v, ok = binary::read_u64be(d, at); v }

// IEEE half to single, as System.Half does (subnormals, inf and NaN kept).
fn half(bits: u16) -> f32 {
    let sign = ((bits as u32) & 0x8000) << 16;
    let exp = (bits >> 10) & 0x1f;
    let man = (bits as u32) & 0x3ff;
    var out: u32 = 0;
    if exp == 0 {
        if man == 0 {
            out = sign;
        } else {
            var e: u32 = 113;               // 127 - 15 + 1
            var m = man;
            while m & 0x400 == 0 { m <<= 1; e -= 1; }
            out = sign | e << 23 | (m & 0x3ff) << 13;
        }
    } else if exp == 31 {
        out = sign | 0x7f800000 | man << 13;
    } else {
        out = sign | (exp as u32 + 112) << 23 | man << 13;
    }
    return binary::f32_of_bits(out);
}

fn f16le(d: const u8[:], at: i64) -> f32 { half(u16le(d, at)) }

// Bytes up to the first NUL (or the end), as a view: C strings inside resources.
fn cstr_at(d: const u8[:], at: i64) -> const u8[:] {
    if at < 0 || at >= d.len { return d[0..0]; }
    var e = at;
    while e < d.len && d[e] != 0 { e++; }
    return d[at..e];
}

fn starts_with_at(d: const u8[:], at: i64, magic: const u8[:]) -> bool {
    fits(d, at, magic.len) && d[at..at + magic.len] == magic
}
