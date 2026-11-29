// Clicks over the main window's list: one inside a dialog and one inside
// the viewer select nothing behind them, and the same click with neither
// open selects the row under it. Runs the whole GUI headless on a
// synthetic index (no files behind it), so it is AOT only.

import std;
import vec;
import os;
import gfx;
import ui;
import core.index.asset_category;
import core.index.game_index;
import gui.theme;
import gui.game;
import gui.app;
import gui.dialogs.common;
import gui.explorer.tree;
import gui.explorer.state;
import gui.viewer.viewer;
import tests.check;
namespace gui_click_test;

let W = 1400;
let H = 860;
// Inside the dialog and the viewer, and over a row of the list behind them.
let CX: f32 = 700.0;
let CY: f32 = 400.0;

fn frame(s: app::State&, ctx: ui::Context) {
    gfx::frame();
    ui::input_from_gfx(ctx);
    app::frame(s, ctx);
    gfx::begin_screen(float4 { 0.1, 0.1, 0.1, 1.0 });
    gfx::end_pass();
    ui::render(ctx);
}

fn frames(s: app::State&, ctx: ui::Context, n: i64) { for i in n { frame(s, ctx); } }

// A left click at (x, y): the mouse moves there, goes down, comes up.
fn click_at(s: app::State&, ctx: ui::Context, x: f32, y: f32) {
    gfx::inject_mouse(x, y, 0, false);
    frame(s, ctx);
    gfx::inject_mouse(x, y, gfx::MOUSE_LEFT, true);
    frame(s, ctx);
    gfx::inject_mouse(x, y, gfx::MOUSE_LEFT, false);
    frames(s, ctx, 2);
}

fn click(s: app::State&, ctx: ui::Context) { click_at(s, ctx, CX, CY); }

// Ctrl and a key, pressed and let go.
fn ctrl_key(s: app::State&, ctx: ui::Context, key: const u8[:]) {
    gfx::inject_key("Left Ctrl", true);
    gfx::inject_key(key, true);
    frame(s, ctx);
    gfx::inject_key(key, false);
    gfx::inject_key("Left Ctrl", false);
    frames(s, ctx, 2);
}

// The viewer window's close button: its window keeps a 28 unit margin on
// the screen, and the button ends its title bar.
let CLOSE_X: f32 = 1356.0;
let CLOSE_Y: f32 = 40.0;

// The Favorites mode button of the mode strip, a Nuklear widget of the main window.
let FAV_X: f32 = 550.0;
let FAV_Y: f32 = 42.0;

// Forty props in one archive: enough rows to fill the list under the dialog.
fn synthetic_index(root: const u8[:]) {
    index::clear_index(game::ix);
    let at, len = index::add_text(game::ix, "x64/props.rpf");
    game::ix.archives.push(index::Archive { path_at: at, path_len: len, length: 0, stamp: 0, first_entry: 0, entry_count: 40 });
    for i in 40 {
        var e = default<index::Entry>();
        e.archive = 0;
        e.offset = (0x400 + i * 0x1000) as u64;
        e.size = 1024;
        e.category = index::Category.Props;
        e.tag.append("dr");
        let n_at, n_len = index::add_text(game::ix, str("prop_box_", i));
        e.name_at = n_at;
        e.name_len = n_len;
        game::ix.entries.push(e);
    }
    game::root.clear();
    game::root.append(root);
    game::generation++;
}

fn props_node() -> i64 {
    for n, i in explorer::nodes { if n.kind == explorer::NK_CATEGORY && explorer::node_name(n) == "Props" { return i; } }
    return -1;
}

fn run() {
    let root = check::tmp("crabforge_click_game");
    make_dir(root);
    guard gfx::open_headless(W, H) else { check::that(false, str("gfx opens headless: ", gfx::error())); return; }
    defer gfx::close();
    theme::fonts = theme::load_fonts(1.0);
    let ctx = ui::create_context(theme::fonts.text);
    defer ui::destroy(ctx);
    theme::apply(ctx, true);
    var s = app::State { started: true, .. };
    synthetic_index(root);
    frames(s, ctx, 3);
    let props = props_node();
    check::that(props >= 0, "the synthetic index has a Props category");
    guard props >= 0 else { return; }
    explorer::navigate(props, true);
    frames(s, ctx, 2);
    check::eq(explorer::rows.len, 40, "the list shows the forty props");

    // A click inside a dialog lands on the dialog, not on the row under it.
    dialogs::open(dialogs::CHANGELOG);
    frames(s, ctx, 3);
    click(s, ctx);
    check::eq(explorer::cur_row, -1, "a click inside a dialog selects no row behind it");
    check::that(dialogs::is_open(), "and leaves the dialog open");
    click_at(s, ctx, FAV_X, FAV_Y);
    check::eq(s.mode, app::MODE_EXPLORER, "while a dialog is open the main window's own Nuklear widgets take no click");
    ctrl_key(s, ctx, "6");
    check::eq(s.mode, app::MODE_EXPLORER, "nor do its keyboard shortcuts fire");
    dialogs::close(ctx);
    frames(s, ctx, 2);
    click(s, ctx);
    check::that(explorer::cur_row >= 0, "with no dialog, the same click selects the row under it");
    click_at(s, ctx, FAV_X, FAV_Y);
    check::eq(s.mode, app::MODE_FAVORITES, "and the mode button takes its click");
    ctrl_key(s, ctx, "1");
    check::eq(s.mode, app::MODE_EXPLORER, "and the shortcuts fire");

    // A click inside the viewer lands on the viewer.
    explorer::clear_selection();
    viewer::open(explorer::rows[0].ref);
    frames(s, ctx, 3);
    click(s, ctx);
    check::eq(explorer::cur_row, -1, "a click inside the viewer selects no row behind it");
    check::that(viewer::is_open(), "and leaves the viewer open");

    // The viewer's own Nuklear widgets wait while a dialog is over it: its
    // close button (the right end of its title bar) does nothing then.
    viewer::edit_favorite();
    frames(s, ctx, 3);
    check::that(dialogs::is_open(), "the viewer opens its favorite dialog");
    click_at(s, ctx, CLOSE_X, CLOSE_Y);
    check::that(viewer::is_open(), "while its dialog is open the viewer's close button does nothing");
    dialogs::close(ctx);
    frames(s, ctx, 2);
    click_at(s, ctx, CLOSE_X, CLOSE_Y);
    check::that(!viewer::is_open(), "with the dialog closed the same click closes the viewer");
    frames(s, ctx, 2);
    click(s, ctx);
    check::that(explorer::cur_row >= 0, "with the viewer closed, the same click selects the row under it");
    viewer::shutdown();
}

fn ::test_gui_click() { gui_click_test::run(); }
