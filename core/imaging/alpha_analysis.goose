// Cheap looks at decoded RGBA8 pixels.

import std;
namespace imaging;

// The engine's missing-texture stand-in: mostly magenta, judged on up to ~4096 samples.
fn is_magenta_placeholder(rgba: const u8[:]) -> bool {
    let n = rgba.len / 4;
    if n == 0 { return false; }
    let step = max(1, n / 4096);
    var hits = 0;
    var samples = 0;
    var i = 0;
    while i < n {
        let o = i * 4;
        samples++;
        if rgba[o] > 200 && rgba[o + 1] < 60 && rgba[o + 2] > 200 { hits++; }
        i += step;
    }
    return hits * 4 >= samples;
}

// Alpha that is nearly all fully clear or fully solid, with some clear:
// a cutout mask rather than smooth transparency. Samples every fourth pixel.
fn is_cutout(rgba: const u8[:]) -> bool {
    var total = 0;
    var clear = 0;
    var solid = 0;
    var i = 3;
    while i < rgba.len {
        let a = rgba[i];
        total++;
        if a < 16 { clear++; } else if a > 239 { solid++; }
        i += 16;
    }
    if total == 0 { return false; }
    let clear_frac: f32 = (clear as f32) / total;
    let binary_frac: f32 = ((clear + solid) as f32) / total;
    return clear_frac > 0.02 && binary_frac > 0.85;
}
