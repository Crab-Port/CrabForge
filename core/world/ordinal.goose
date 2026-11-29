// A C-like enum's position among its variants, the byte the C# cast it to.

import std;
namespace world;

fn ord<E>(v: E) -> u8 {
    var n: u8 = 0;
    var found: u8 = 255;
    const for <N, V> in variants<E> {
        match v { V => { found = n; }, _ => {} }
        n += 1;
    }
    return found;
}

// False for a byte past the last variant.
fn from_ord<E>(b: u8) -> E, bool {
    var n: u8 = 0;
    const for <N, V> in variants<E> {
        if b == n { return V, true; }
        n += 1;
    }
    return default<E>(), false;
}
