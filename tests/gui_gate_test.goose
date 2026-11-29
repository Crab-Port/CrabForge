// The input gate: covers count from the next frame, only for lower
// layers and only where they cover; a modal dialog holds every layer
// below it; the gate's mouse checks follow blocked(), and a press counts
// when its release comes in the same frame. Runs in-process: a ui context
// takes input without gfx.

import std;
import vec;
import ui;
import gui.gate;
import tests.check;
namespace gui_gate_test;

fn p(x: f32, y: f32) -> float2 { float2 { x, y } }

fn covers_and_layers() {
    let ctx = ui::create(13.0);
    defer ui::destroy(ctx);
    gate::begin_frame(ctx);
    check::that(!gate::blocked(p(50.0, 50.0)) && !gate::keys_blocked(), "nothing covered, nothing blocked");

    let outer = gate::enter(gate::FLOATING);
    check::eq(outer, gate::MAIN, "enter returns the layer it leaves");
    gate::cover(ui::rect(10.0, 10.0, 100.0, 80.0));
    gate::leave(outer);
    check::that(!gate::blocked(p(50.0, 50.0)), "a cover counts from the next frame, not the one that draws it");

    gate::begin_frame(ctx);
    check::that(gate::blocked(p(50.0, 50.0)), "last frame's floating window blocks the main layer under it");
    check::that(!gate::blocked(p(200.0, 50.0)), "outside the cover the main layer is free");
    check::that(gate::blocked(p(10.0, 10.0)) && !gate::blocked(p(110.0, 50.0)) && !gate::blocked(p(50.0, 90.0)),
                "covers include their top-left edge and stop before their right and bottom ones");
    check::that(gate::keys_blocked(), "keys of the main layer wait while a window is over it");
    let f = gate::enter(gate::FLOATING);
    check::that(!gate::blocked(p(50.0, 50.0)) && !gate::keys_blocked(), "a window does not block its own layer");
    gate::leave(f);
    let d = gate::enter(gate::DIALOG);
    check::that(!gate::blocked(p(50.0, 50.0)), "nor a higher layer");
    gate::leave(d);

    gate::begin_frame(ctx);
    check::that(!gate::blocked(p(50.0, 50.0)) && !gate::keys_blocked(), "a cover lasts one frame unless drawn again");

    // A menu over a dialog blocks the dialog's widgets under it.
    gate::begin_frame(ctx);
    let m = gate::enter(gate::MENU);
    gate::cover(ui::rect(300.0, 300.0, 50.0, 50.0));
    gate::leave(m);
    gate::begin_frame(ctx);
    let d2 = gate::enter(gate::DIALOG);
    check::that(gate::blocked(p(320.0, 320.0)) && !gate::blocked(p(400.0, 400.0)), "a menu's cover blocks the dialog under it");
    gate::leave(d2);
}

// A popup covers one layer above its window: a main-window menu blocks the
// page under it but not the viewer, which Nuklear draws over that menu.
fn popup_layers() {
    let ctx = ui::create(13.0);
    defer ui::destroy(ctx);
    gate::begin_frame(ctx);
    ui::input_begin(ctx);
    ui::input_end(ctx);
    if ui::begin(ctx, "gate-test", ui::rect(0.0, 0.0, 400.0, 300.0), ui::WINDOW_NO_SCROLLBAR) {
        let outer = gate::enter_popup(ctx);
        check::eq(gate::layer, gate::FLOATING, "a popup of a main-layer window covers at the next layer up");
        gate::leave(outer);
    }
    ui::end(ctx);
    gate::begin_frame(ctx);
    check::that(gate::blocked(p(100.0, 100.0)), "the main window's own widgets are blocked under its popup");
    let f = gate::enter(gate::FLOATING);
    check::that(!gate::blocked(p(100.0, 100.0)), "a floating window over that popup is not");
    gate::leave(f);

    ui::input_begin(ctx);
    ui::input_end(ctx);
    if ui::begin(ctx, "gate-test", ui::rect(0.0, 0.0, 400.0, 300.0), ui::WINDOW_NO_SCROLLBAR) {
        let d = gate::enter(gate::DIALOG);
        let inner = gate::enter_popup(ctx);
        check::eq(gate::layer, gate::MENU, "a popup of a dialog covers at MENU");
        let top = gate::enter_popup(ctx);
        check::eq(gate::layer, gate::MENU, "and nothing goes past MENU");
        gate::leave(top);
        gate::leave(inner);
        gate::leave(d);
    }
    ui::end(ctx);
    gate::begin_frame(ctx);
    gate::begin_frame(ctx);
}

fn modal_dialog() {
    let ctx = ui::create(13.0);
    defer ui::destroy(ctx);
    gate::begin_frame(ctx);
    let d = gate::enter(gate::DIALOG);
    gate::modal();
    gate::cover(ui::rect(400.0, 200.0, 300.0, 200.0));
    gate::leave(d);
    check::that(!gate::blocked(p(10.0, 10.0)), "modal counts from the next frame too");

    gate::begin_frame(ctx);
    check::that(gate::blocked(p(10.0, 10.0)) && gate::blocked(p(500.0, 300.0)), "a modal dialog holds the main layer, outside it and in it");
    check::that(gate::keys_blocked(), "and its keys");
    let f = gate::enter(gate::FLOATING);
    check::that(gate::blocked(p(10.0, 10.0)), "and the floating viewer");
    gate::leave(f);
    let d2 = gate::enter(gate::DIALOG);
    check::that(!gate::blocked(p(500.0, 300.0)) && !gate::keys_blocked(), "the dialog itself takes the mouse and keys");
    gate::leave(d2);

    gate::begin_frame(ctx);
    check::that(!gate::blocked(p(10.0, 10.0)), "closed, the dialog holds nothing");
    check::eq(gate::layer, gate::MAIN, "begin_frame starts at the main layer");
}

// One frame of input to `ctx`: the mouse at (x, y), the left button down or up.
fn input(ctx: ui::Context, x: i64, y: i64, down: bool) {
    ui::input_begin(ctx);
    ui::input_motion(ctx, x, y);
    ui::input_button(ctx, ui::BUTTON_LEFT, x, y, down);
    ui::input_end(ctx);
}

fn mouse_checks() {
    let ctx = ui::create(13.0);
    defer ui::destroy(ctx);
    let row = ui::rect(0.0, 100.0, 400.0, 22.0);

    gate::begin_frame(ctx);
    input(ctx, 50, 110, false);
    check::that(gate::hovering(ctx, row), "hovering a free row");
    input(ctx, 50, 110, true);
    check::that(gate::pressed(ctx, ui::BUTTON_LEFT) && gate::click_down_in(ctx, ui::BUTTON_LEFT, row), "pressing a free row");
    input(ctx, 50, 110, false);
    check::that(gate::click_in(ctx, ui::BUTTON_LEFT, row), "clicking a free row");

    // A dialog drawn over the row last frame: the same input does nothing.
    let d = gate::enter(gate::DIALOG);
    gate::modal();
    gate::cover(ui::rect(0.0, 0.0, 300.0, 300.0));
    gate::leave(d);
    gate::begin_frame(ctx);
    input(ctx, 50, 110, false);
    check::that(!gate::hovering(ctx, row), "a row under a dialog is not hovered");
    input(ctx, 50, 110, true);
    check::that(!gate::pressed(ctx, ui::BUTTON_LEFT) && !gate::click_down_in(ctx, ui::BUTTON_LEFT, row), "nor pressed");
    input(ctx, 50, 110, false);
    check::that(!gate::click_in(ctx, ui::BUTTON_LEFT, row), "nor clicked");
    let d2 = gate::enter(gate::DIALOG);
    check::that(gate::click_in(ctx, ui::BUTTON_LEFT, row), "the dialog's own widgets take the click");
    gate::leave(d2);
    gate::begin_frame(ctx);
}

// One frame of input to `ctx`: the left button pressed and let go at (x, y).
fn quick_input(ctx: ui::Context, x: i64, y: i64) {
    ui::input_begin(ctx);
    ui::input_motion(ctx, x, y);
    ui::input_button(ctx, ui::BUTTON_LEFT, x, y, true);
    ui::input_button(ctx, ui::BUTTON_LEFT, x, y, false);
    ui::input_end(ctx);
}

// A press and its release in one frame, as a slow frame gets them, is a
// press; the release that ends a held press is not. As in the app, each
// frame's input comes before begin_frame.
fn same_frame_clicks() {
    let ctx = ui::create(13.0);
    defer ui::destroy(ctx);
    let row = ui::rect(0.0, 100.0, 400.0, 22.0);
    input(ctx, 50, 110, false);
    gate::begin_frame(ctx);
    quick_input(ctx, 50, 110);
    gate::begin_frame(ctx);
    check::that(gate::pressed(ctx, ui::BUTTON_LEFT) && gate::click_down_in(ctx, ui::BUTTON_LEFT, row),
                "a press and its release in one frame is a press");
    check::that(gate::click_in(ctx, ui::BUTTON_LEFT, row), "and a click");
    check::that(!gate::click_down_in(ctx, ui::BUTTON_LEFT, ui::rect(0.0, 200.0, 400.0, 22.0)), "where it happened only");

    input(ctx, 50, 110, true);
    gate::begin_frame(ctx);
    check::that(gate::pressed(ctx, ui::BUTTON_LEFT), "a press held into the next frame is a press");
    input(ctx, 50, 110, true);
    gate::begin_frame(ctx);
    check::that(!gate::pressed(ctx, ui::BUTTON_LEFT), "but not while it is held");
    input(ctx, 50, 110, false);
    gate::begin_frame(ctx);
    check::that(!gate::pressed(ctx, ui::BUTTON_LEFT) && !gate::click_down_in(ctx, ui::BUTTON_LEFT, row),
                "nor when it is let go");
    check::that(gate::click_in(ctx, ui::BUTTON_LEFT, row), "which is the click");

    let d = gate::enter(gate::DIALOG);
    gate::modal();
    gate::leave(d);
    quick_input(ctx, 50, 110);
    gate::begin_frame(ctx);
    check::that(!gate::pressed(ctx, ui::BUTTON_LEFT), "under a modal dialog a quick click is no press either");
    gate::begin_frame(ctx);
}

fn ::test_gui_gate() {
    gui_gate_test::covers_and_layers();
    gui_gate_test::popup_layers();
    gui_gate_test::modal_dialog();
    gui_gate_test::mouse_checks();
    gui_gate_test::same_frame_clicks();
}
