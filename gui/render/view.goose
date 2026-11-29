// The viewport as a widget: takes the next place in the current ui row,
// takes mouse and keys over it as ModelViewport's pointer and key handlers
// did, draws its view into its target and shows that as an image.

import std;
import vec;
import math;
import gfx;
import ui;
import gui.render.camera;
import gui.render.mesh_data;
import gui.render.gpu;
import gui.render.speed;
import gui.render.pointer;
import gui.gate;
import core.model.mesh;
namespace render;


fn ctrl_held() -> bool { gfx::key_down("Left Ctrl") || gfx::key_down("Right Ctrl") }
fn alt_held() -> bool { gfx::key_down("Left Alt") || gfx::key_down("Right Alt") }

fn held_keys() -> Keys {
    if alt_held() || (ctrl_held() && (gfx::key_down("S") || gfx::key_down("E"))) { return Keys { slow: ctrl_held(), .. }; }
    return Keys {
        forward: gfx::key_down("W") || gfx::key_down("Z") || gfx::key_down("Up"),
        back: gfx::key_down("S") || gfx::key_down("Down"),
        right: gfx::key_down("D") || gfx::key_down("Right"),
        left: gfx::key_down("A") || gfx::key_down("Q") || gfx::key_down("Left"),
        up: gfx::key_down("E") || gfx::key_down("Space"),
        down: gfx::key_down("C"),
        fast: gfx::key_down("Left Shift") || gfx::key_down("Right Shift"),
        slow: ctrl_held(),
    };
}

fn pointer_now(scale: f32) -> Pointer {
    let px = gfx::mouse_pos();
    let p = float2 { px.x / scale, px.y / scale };
    var double_click = false;
    for e in gfx::events() {
        if e.kind == gfx::EVENT_MOUSE_BUTTON && e.down && e.clicks == 2 { double_click = true; }
    }
    return Pointer {
        p: p,
        in_window: gfx::mouse_in_window(),
        pressed: [gfx::mouse_pressed(gfx::MOUSE_LEFT), gfx::mouse_pressed(gfx::MOUSE_RIGHT), gfx::mouse_pressed(gfx::MOUSE_MIDDLE)],
        down: gfx::mouse_down(gfx::MOUSE_LEFT) || gfx::mouse_down(gfx::MOUSE_RIGHT) || gfx::mouse_down(gfx::MOUSE_MIDDLE),
        double_click: double_click,
        wheel: gfx::mouse_wheel(),
        blocked: gate::blocked(p),
    };
}

// Mouse and keys for the view whose image is at r (ui units).
fn take_input(ctx: ui::Context, v: View&, r: ui::Rect, scale: f32, dt: f32) {
    pointer_input(v.pointer, v.cam, r, pointer_now(scale));
    if v.pointer.focused && !ui::wants_keyboard(ctx) && !gate::keys_blocked() && gfx::focused() {
        apply_movement(v.cam, held_keys(), dt, speed_scale());
    }
}

// The view `id` in the next place of the current row: polled uploads,
// input, its frame, and its image. Returns where it is, for overlays.
fn view_widget(ctx: ui::Context, id: i64) -> ui::Rect {
    let start = gfx::time();
    poll();
    let state, r = ui::widget(ctx);
    if state == ui::WIDGET_INVALID || r.w < 1.0 || r.h < 1.0 { return r; }
    let v .= views[id];
    let dt = clamp(start - v.last_frame, 0.0, 0.1) as f32;
    v.last_frame = start;
    let scale = ui::scale(ctx);
    take_input(ctx, v, r, scale, dt);
    // Truncated, as the original's (int)(Bounds.Width * scale).
    let w = max(1, (r.w * scale) as! i64);
    let h = max(1, (r.h * scale) as! i64);
    render_view(id, w, h);
    ui::draw_image(ctx, r, ui::texture_image(v.resolve), ui::rgb(255, 255, 255));
    update_stats(v, gfx::time(), (gfx::time() - start) * 1000.0);
    return r;
}

// A model the viewer decoded on the main thread: shown in view `id`, the
// camera fitted to it.
fn show_mesh_set(id: i64, s: const model::MeshSet&) {
    let m = mesh_set_message(s, id);
    upload(m);
}

// Starts a new generation in view `id`: messages sent for older ones are
// ignored when they arrive. What the view shows stays until replaced.
fn begin_generation(id: i64) -> i64 {
    views[id].generation += 1;
    return views[id].generation;
}
