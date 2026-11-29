// How a 3D view takes the mouse (ModelViewport's pointer handlers), apart
// from gfx so the tests can drive it.

import std;
import vec;
import ui;
import gui.render.camera;
namespace render;

// What the view keeps between frames: a drag in progress, where it was
// last, and whether the view has the keyboard.
struct PointerState {
    dragging: bool = false,
    panning: bool = false,
    last: float2 = float2 { 0.0, 0.0 },
    focused: bool = false,
}

// One frame's mouse: where the pointer is (ui units), which buttons went
// down (left, right, middle), whether one is held, whether a double click
// came, the wheel's notches, and whether a window, dialog or menu drawn
// above the view owns that point.
struct Pointer {
    p: float2,
    in_window: bool,
    pressed: bool[3],
    down: bool,
    double_click: bool,
    wheel: f32,
    blocked: bool,
}

fn inside(r: ui::Rect, p: float2) -> bool { p.x >= r.x && p.y >= r.y && p.x < r.x + r.w && p.y < r.y + r.h }

// A press over the view (at r) starts a drag and gives it the keyboard; a
// press elsewhere, or on something above it, takes the keyboard away. The
// wheel zooms and a double click resets over the view only. A drag that
// began in the view goes on wherever the pointer goes.
fn pointer_input(s: PointerState&, cam: Camera&, r: ui::Rect, m: Pointer) {
    let over = inside(r, m.p) && m.in_window && !m.blocked;
    for pressed, b in m.pressed {
        if !pressed { continue; }
        s.focused = over;
        if over {
            s.dragging = true;
            s.panning = b != 0;
            s.last = m.p;
        }
    }
    if over {
        if m.double_click { reset_view(cam); }
        if m.wheel != 0.0 { zoom(cam, m.wheel); }
    }
    if s.dragging {
        if !m.down {
            s.dragging = false;
        } else {
            drag(cam, m.p.x - s.last.x, m.p.y - s.last.y, s.panning);
            s.last = m.p;
        }
    }
}
