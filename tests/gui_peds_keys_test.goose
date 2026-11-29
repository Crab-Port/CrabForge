// The Peds page's keys, through the whole GUI headless on a synthetic game
// of three characters: the bound previous and next keys step the list, one
// step a key-down (a held key's repeats too), clamped, following the
// user's bindings, not while a modifier is held; and they do not fly the
// Peds camera, which Z still does. AOT only: selecting starts a worker.

import std;
import vec;
import os;
import gfx;
import ui;
import core.index.game_index;
import core.index.indexer;
import gui.theme;
import gui.game;
import gui.app;
import gui.pages.peds;
import gui.render.gpu;
import gui.stores.settings_stores;
import tests.check;
import tests.fixtures;
namespace gui_peds_keys_test;

let W = 1400;
let H = 860;

fn frame(s: app::State&, ctx: ui::Context) {
    gfx::frame();
    app::input(ctx);
    app::frame(s, ctx);
    gfx::begin_screen(float4 { 0.1, 0.1, 0.1, 1.0 });
    gfx::end_pass();
    ui::render(ctx);
}

fn frames(s: app::State&, ctx: ui::Context, n: i64) { for i in n { frame(s, ctx); } }

// `downs` key-down events of `key` one frame apart (the later ones what a
// held key repeats), then its release.
fn press(s: app::State&, ctx: ui::Context, key: const u8[:], downs: i64) {
    for i in downs {
        gfx::inject_key(key, true);
        frame(s, ctx);
    }
    gfx::inject_key(key, false);
    frame(s, ctx);
}

fn synthetic_game(game_dir: const u8[:], index_dir: const u8[:]) {
    assert(make_dir(game_dir));
    var file: u8[>..] = [];
    fixtures::rpf_begin(file);
    let names = ["cs_alpha_head_mr1_000_u", "cs_alpha_shirtcasual_mr1_000_full", "cs_beta_head_mr1_000_u",
                 "cs_beta_shirtcasual_mr1_000_full", "cs_gamma_head_mr1_000_u", "cs_gamma_shirtcasual_mr1_000_full"];
    for n in names {
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        fixtures::named_drawable(sys, gfx, n, true);
        fixtures::rpf_add(file, sys, gfx);
    }
    assert(write_file(str(game_dir, "/peds.rpf"), file));
    var ix = index::Index { .. };
    index::index_game(ix, game_dir, index_dir) { msg => };
}

fn at(k: i64) -> i64 { if k >= 0 && k < pedsview::items.len { pedsview::items[k] } else { -2 } }

fn run() {
    let root = check::tmp("crabforge_peds_keys");
    fixtures::remove_tree(root);
    assert(make_dir(root));
    let game_dir = str(root, "/game");
    let index_dir = str(root, "/index");
    synthetic_game(game_dir, index_dir);
    guard gfx::open_headless(W, H) else { check::that(false, str("gfx opens headless: ", gfx::error())); return; }
    defer gfx::close();
    theme::fonts = theme::load_fonts(1.0);
    let ctx = ui::create_context(theme::fonts.text);
    defer ui::destroy(ctx);
    theme::apply(ctx, true);
    game::index_dir.clear();
    game::index_dir.append(index_dir);
    game::open_folder(game_dir);
    stores::reset_bindings();
    var s = app::State { started: true, mode: 2, .. };
    frames(s, ctx, 3);
    check::eq(pedsview::items.len, 3, "three characters listed");
    render::views[render::VIEW_PEDS].pointer.focused = true;
    let still = render::views[render::VIEW_PEDS].cam.pan;

    press(s, ctx, "S", 1);
    check::eq(pedsview::selected, at(0), "with nothing selected, Next selects the first");
    press(s, ctx, "D", 1);
    check::eq(pedsview::selected, at(1), "NextSubItem steps too");
    press(s, ctx, "S", 3);
    check::eq(pedsview::selected, at(2), "a held S steps on with its repeats, and stops at the last");
    press(s, ctx, "W", 2);
    check::eq(pedsview::selected, at(0), "two downs of W step back twice");
    press(s, ctx, "A", 1);
    check::eq(pedsview::selected, at(0), "and stop at the first");
    check::that(render::views[render::VIEW_PEDS].cam.pan == still, "the stepping keys do not fly the Peds camera");

    gfx::inject_key("Left Ctrl", true);
    frame(s, ctx);
    press(s, ctx, "S", 1);
    gfx::inject_key("Left Ctrl", false);
    frame(s, ctx);
    check::eq(pedsview::selected, at(0), "not with a modifier held");

    stores::bindings[stores::BIND_NEXT_FILE].clear();
    stores::bindings[stores::BIND_NEXT_FILE].append("N");
    press(s, ctx, "N", 1);
    check::eq(pedsview::selected, at(1), "a key bound to Next steps");
    stores::reset_bindings();

    gfx::inject_key("Z", true);
    frames(s, ctx, 5);
    gfx::inject_key("Z", false);
    frame(s, ctx);
    check::that(render::views[render::VIEW_PEDS].cam.pan != still, "Z still flies the camera");
    render::views[render::VIEW_PEDS].pointer.focused = false;
}

fn ::test_gui_peds_keys() { gui_peds_keys_test::run(); }
