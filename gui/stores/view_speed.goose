// The 3D views' movement speed (viewspeed.txt): one factor on the original
// speed, shared by every view. The C# edition had no such setting, so the
// file is CrabForge's own and its files are left alone.

import std;
import math;
import core.netfmt;
import gui.stores.textmap;
namespace stores;

let VIEW_SPEED_FILE = "viewspeed.txt";

// The saved factor; 1 when there is none or it is no positive number.
fn load_view_speed() -> f64 {
    var t: u8[>..] = [];
    if !load_file(VIEW_SPEED_FILE, t) { return 1.0; }
    let v, ok = parse_flt(trim(t));
    return if ok && is_finite(v) && v > 0.0 { v } else { 1.0 };
}

// Written as .NET writes "0.####", so 0.1 stays 0.1 though an f32 widened.
fn save_view_speed(v: f64) {
    var out: u8[>..] = [];
    netfmt::optional(out, v, 4);
    save_file(VIEW_SPEED_FILE, out);
}
