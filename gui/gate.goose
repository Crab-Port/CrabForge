// Which window the mouse and keys are meant for. The main window is one
// background Nuklear window; dialogs, the viewer and menus are drawn over
// it later in the frame. Nuklear's own widgets know what covers them, but
// a widget of ours that tests the mouse itself does not, and would take a
// click meant for the dialog over it. So every window and popup drawn over
// another says what it covers and at which layer, and our widgets ask the
// gate before they take the mouse.
//
// A frame's covers are complete only once everything is drawn, so the
// checks read last frame's: where the windows were when this frame's input
// happened, before any of them moved.

import std;
import vec;
import ui;
namespace gate;

let MAIN = 0;
let FLOATING = 1;
let DIALOG = 2;
let MENU = 3;

struct Cover { r: ui::Rect, layer: i64 }

var covers: Cover[>..];
var last_covers: Cover[>..];
var modal_now = false;
var modal_last = false;
var layer: i64 = 0;

// Whether each mouse button (ui::BUTTON_*) was up when the previous
// frame's input ended, and when this frame's did.
var up_before: bool[6] = [true; 6];
var up_now: bool[6] = [true; 6];

// Once per frame, after the frame's input and before any window: this
// frame's covers become last frame's, and the buttons' state is noted.
fn begin_frame(ctx: ui::Context) {
    last_covers.clear();
    last_covers.append(covers);
    covers.clear();
    modal_last = modal_now;
    modal_now = false;
    layer = MAIN;
    for b in up_now.len {
        up_before[b] = up_now[b];
        up_now[b] = !ui::input_is_mouse_down(ctx, b);
    }
}

// Before a window or popup of `l`; returns the layer to give leave().
fn enter(l: i64) -> i64 {
    let previous = layer;
    layer = l;
    return previous;
}

fn leave(previous: i64) { layer = previous; }

// The window or popup just begun covers `r` (ui units) at the current layer.
fn cover(r: ui::Rect) { covers.push(Cover { r: r, layer: layer }); }

// A modal dialog is open this frame: nothing below DIALOG takes input.
fn modal() { modal_now = true; }

fn inside(r: ui::Rect, p: float2) -> bool { p.x >= r.x && p.x < r.x + r.w && p.y >= r.y && p.y < r.y + r.h }

// Whether the current layer must not take the mouse at `p`: last frame a
// modal dialog was open and this layer is below it, or something of a
// higher layer covered `p`.
fn blocked(p: float2) -> bool {
    if modal_last && layer < DIALOG { return true; }
    for c in last_covers { if c.layer > layer && inside(c.r, p) { return true; } }
    return false;
}

// Whether the current layer must not take keys: a modal dialog, or any
// window or menu of a higher layer, was open last frame.
fn keys_blocked() -> bool {
    if modal_last && layer < DIALOG { return true; }
    for c in last_covers { if c.layer > layer { return true; } }
    return false;
}

fn mouse(ctx: ui::Context) -> float2 { ui::input_mouse(ctx).pos }

fn hovering(ctx: ui::Context, r: ui::Rect) -> bool { ui::input_is_mouse_hovering_rect(ctx, r) && !blocked(mouse(ctx)) }

// A click (the button released) in `r` this frame.
fn click_in(ctx: ui::Context, button: i64, r: ui::Rect) -> bool {
    ui::input_is_mouse_click_in_rect(ctx, button, r) && !blocked(mouse(ctx))
}

// The button went down this frame, whether or not it is still down: in a
// slow frame a click's press and release come in together, and Nuklear's
// pressed (down and clicked) misses it.
fn went_down(ctx: ui::Context, button: i64) -> bool {
    ui::input_is_mouse_pressed(ctx, button) || (ui::input_is_mouse_released(ctx, button) && up_before[button])
}

// The button went down in `r` this frame.
fn click_down_in(ctx: ui::Context, button: i64, r: ui::Rect) -> bool {
    went_down(ctx, button) && ui::input_has_mouse_click_in_rect(ctx, button, r) && !blocked(mouse(ctx))
}

fn pressed(ctx: ui::Context, button: i64) -> bool { went_down(ctx, button) && !blocked(mouse(ctx)) }

// The trigger area for ui::contextual_begin: `r`, or nothing while the
// mouse is blocked, so a right-click meant for a window above opens no
// context menu below it. Nuklear reads that click without asking whether
// its window takes input; an open menu stays open either way.
fn trigger(ctx: ui::Context, r: ui::Rect) -> ui::Rect {
    if blocked(mouse(ctx)) { return ui::rect(0.0, 0.0, 0.0, 0.0); }
    return r;
}

// Inside a menu, context menu or combo box that just opened: covers the
// popup's place one layer above its window, up to MENU, and returns the
// layer to give leave() before the popup's end. Nuklear draws a popup with
// its window, so a menu of the main window is over the page but under the
// viewer, and must not block the viewer's widgets where it is hidden.
fn enter_popup(ctx: ui::Context) -> i64 {
    let previous = enter(if layer < MENU { layer + 1 } else { MENU });
    cover(ui::window_get_bounds(ctx));
    return previous;
}

// ui::combobox, its open drop-down covering its place at MENU. As
// Nuklear's nk_combo_separator, the drop-down is no taller than its items.
fn combobox(ctx: ui::Context, items: const u8[:][:], selected: i64&, item_height: i64, size: float2) -> bool {
    if items.len == 0 { return false; }
    let before: i64 = selected;
    let st = ui::style(ctx).window;
    let fit = items.len * (item_height + st.spacing.y) + st.spacing.y * 2.0 + st.combo_padding.y * 2.0;
    let shown = items[clamp(before, 0, items.len - 1)];
    if ui::combo_begin_label(ctx, shown, float2 { size.x, min(size.y, fit) }) {
        let outer = enter_popup(ctx);
        ui::layout_row_dynamic(ctx, item_height, 1);
        for it, i in items { if ui::combo_item_label(ctx, it, ui::TEXT_LEFT) { selected = i; } }
        leave(outer);
        ui::combo_end(ctx);
    }
    return selected != before;
}

// ui::combo, the same way: the index selected now.
fn combo(ctx: ui::Context, items: const u8[:][:], selected: i64, item_height: i64, size: float2) -> i64 {
    var now = selected;
    combobox(ctx, items, now, item_height, size);
    return now;
}
