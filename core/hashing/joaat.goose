// Jenkins one-at-a-time hash, as RAGE names its assets.
//
// The C# hashed a .NET string, one UTF-16 code unit at a time, lowering
// only A-Z. Text arrives here as UTF-8, so it is walked as UTF-16 units to
// give the same hash for any string the C# could have been handed.

import std;
namespace hashing;

fn joaat(text: const u8[:]) -> u32 {
    var h: u32 = 0;
    each_utf8(text) { cp =>
        if cp > 0xFFFF {
            let v = cp - 0x10000;
            h = joaat_step(h, (0xD800 + (v >> 10)) as u32);
            h = joaat_step(h, (0xDC00 + (v & 0x3FF)) as u32);
        } else {
            h = joaat_step(h, cp as u32);
        }
    };
    h += h << 3;
    h ^= h >> 11;
    h += h << 15;
    return h;
}

fn joaat_step(h0: u32, unit: u32) -> u32 {
    var h = h0;
    h += if unit >= 'A' && unit <= 'Z' { unit + 32 } else { unit };
    h += h << 10;
    h ^= h >> 6;
    return h;
}
