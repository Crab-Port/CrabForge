// The 3D viewer's saved camera (Models/CameraStore.cs): camera.json, the
// orbit relative to the model's size so it fits any model.

import std;
import json;
import math;
import os;
import gui.settings;
namespace render;

struct SavedCamera { yaw: f32, pitch: f32, zoom_factor: f32, pan_x: f32, pan_y: f32, pan_z: f32 }

let CAMERA_FILE = "camera.json";

var camera_loaded = false;
var camera_cached = false;
var camera_saved = SavedCamera { .. };

fn parse_camera(text: const u8[:]) -> SavedCamera, bool {
    var c = SavedCamera { .. };
    var r = json::reader(text);
    json::each_member(r) { key =>
        let v = json::read_number(r) as f32;
        if key == "Yaw" { c.yaw = v; }
        else if key == "Pitch" { c.pitch = v; }
        else if key == "ZoomFactor" { c.zoom_factor = v; }
        else if key == "PanX" { c.pan_x = v; }
        else if key == "PanY" { c.pan_y = v; }
        else if key == "PanZ" { c.pan_z = v; }
    };
    let ok = json::finish(r) && is_finite(c.yaw) && is_finite(c.pitch) && is_finite(c.zoom_factor)
        && c.zoom_factor > 0.01 && is_finite(c.pan_x) && is_finite(c.pan_y) && is_finite(c.pan_z);
    return c, ok;
}

fn format_camera(out: u8[>..]&, c: SavedCamera) {
    let names = ["Yaw", "Pitch", "ZoomFactor", "PanX", "PanY", "PanZ"];
    let values: f32[6] = [c.yaw, c.pitch, c.zoom_factor, c.pan_x, c.pan_y, c.pan_z];
    out.append("{\n");
    for name, i in names {
        out.append("  ");
        json::format_key(out, name);
        out.push(' ');
        json::format_number(out, values[i]);
        out.append(if i + 1 < names.len { ",\n" } else { "\n" });
    }
    out.push('}');
}

fn load_camera() -> SavedCamera, bool {
    if camera_loaded { return camera_saved, camera_cached; }
    camera_loaded = true;
    var text: u8[>..] = [];
    if settings::load(CAMERA_FILE, text) {
        camera_saved, camera_cached = parse_camera(text);
    }
    return camera_saved, camera_cached;
}

fn save_camera(c: SavedCamera) {
    camera_loaded = true;
    camera_cached = true;
    camera_saved = c;
    var text: u8[>..] = [];
    format_camera(text, c);
    settings::save(CAMERA_FILE, text);
}

fn clear_camera() {
    camera_loaded = true;
    camera_cached = false;
    delete_file(settings::write_path(CAMERA_FILE));
}
