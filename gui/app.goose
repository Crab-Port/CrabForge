// The main window: menu bar, mode strip, the current mode's page, status
// bar. One full-screen Nuklear window drawn each frame; each mode's page
// lives in its own file and gets the rectangle left between the bars.

import std;
import vec;
import os;
import gfx;
import ui;
import gui.theme;
import gui.icons;
import gui.game;
import gui.pages.explorer;
import gui.pages.world;
import gui.pages.peds;
import gui.pages.audio;
import gui.pages.radio;
import gui.pages.favorites;
namespace app;

let MODE_EXPLORER = 0;
let MODE_WORLD = 1;
let MODE_PEDS = 2;
let MODE_AUDIO = 3;
let MODE_RADIO = 4;
let MODE_FAVORITES = 5;

let MODE_LABELS = ["Explorer", "World", "Peds", "Audio", "Radio", "Favorites"];
let MODE_TIPS = ["Browse files (Ctrl+1)", "Walk the map and interiors in 3D (Ctrl+2)",
                 "Characters and animals assembled in 3D (Ctrl+3)", "Automatically grouped audio browser (Ctrl+4)",
                 "Radio stations, banks, and tracks (Ctrl+5)", "Saved favorites (Ctrl+6)"];

let MENU_H: f32 = 24.0;
let TOOLBAR_H: f32 = 32.0;
let STATUS_H: f32 = 24.0;

root struct State {
    mode: i64 = 0,
    dark: bool = true,
    quit: bool = false,
    busy: bool = false,
    status: u8[>..] = [],
    items_text: u8[>..] = [],
    location: u8[..1024] = [],
    search: u8[..256] = [],
    update_badge: u8[>..] = [],
}

fn mode_icon(m: i64) -> const u8[:] {
    match m {
        0 => icons::FOLDER_OPEN,
        1 => icons::GLOBE,
        2 => icons::USERS,
        3 => icons::HEADPHONES,
        4 => icons::RADIO,
        _ => icons::STAR,
    }
}

fn ctrl() -> bool { gfx::key_down("Left Ctrl") || gfx::key_down("Right Ctrl") }

fn shortcuts(s: State&) {
    if ctrl() {
        let keys = ["1", "2", "3", "4", "5", "6"];
        for k, i in keys { if gfx::key_pressed(k) { s.mode = i; } }
    }
}

fn menubar(s: State&, ctx: ui::Context) {
    ui::menubar_begin(ctx);
    let menus = ["File", "Edit", "View", "Index", "Tools", "Settings"];
    ui::layout_row_static(ctx, MENU_H - 4.0, 64, menus.len);
    if ui::menu_begin_label(ctx, "File", ui::TEXT_LEFT, float2 { 220.0, 120.0 }) {
        ui::layout_row_dynamic(ctx, 22.0, 1);
        if ui::menu_item_label(ctx, "Open Game Folder...", ui::TEXT_LEFT) { game::set_status("Open a game folder"); }
        if ui::menu_item_label(ctx, "Exit", ui::TEXT_LEFT) { s.quit = true; }
        ui::menu_end(ctx);
    }
    for m in menus[1..] {
        if ui::menu_begin_label(ctx, m, ui::TEXT_LEFT, float2 { 220.0, 200.0 }) {
            ui::layout_row_dynamic(ctx, 22.0, 1);
            if m == "View" {
                if ui::menu_item_label(ctx, if s.dark { "Light Theme" } else { "Dark Theme" }, ui::TEXT_LEFT) {
                    s.dark = !s.dark;
                }
            }
            ui::menu_end(ctx);
        }
    }
    ui::menubar_end(ctx);
}

fn mode_strip(s: State&, ctx: ui::Context, width: f32) {
    ui::layout_row_begin(ctx, ui::STATIC, TOOLBAR_H - 6.0, MODE_LABELS.len + 3);
    for label, i in MODE_LABELS {
        ui::layout_row_push(ctx, 96.0);
        let text = str(mode_icon(i), "  ", label);
        var on = s.mode == i;
        if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, MODE_TIPS[i]); }
        if ui::selectable_label(ctx, text, ui::TEXT_CENTERED, on) { s.mode = i; }
    }
    let used = 96.0 * MODE_LABELS.len as f32;
    let badge_w: f32 = if s.update_badge.len > 0 { 150.0 } else { 0.0 };
    ui::layout_row_push(ctx, max(0.0, width - used - badge_w - 80.0));
    ui::spacing(ctx, 1);
    ui::layout_row_push(ctx, badge_w);
    if badge_w > 0.0 {
        ui::button_label(ctx, str(icons::DOWNLOAD, "  ", s.update_badge));
    } else {
        ui::spacing(ctx, 1);
    }
    ui::layout_row_push(ctx, 32.0);
    if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, if s.dark { "Switch to light theme" } else { "Switch to dark theme" }); }
    if ui::button_label(ctx, if s.dark { icons::SUN } else { icons::MOON }) { s.dark = !s.dark; }
    ui::layout_row_end(ctx);
}

fn status_bar(s: State&, ctx: ui::Context, width: f32) {
    ui::layout_row_begin(ctx, ui::STATIC, STATUS_H - 6.0, 2);
    ui::layout_row_push(ctx, width * 0.7);
    ui::label(ctx, game::status, ui::TEXT_LEFT);
    ui::layout_row_push(ctx, width * 0.3 - 24.0);
    ui::label_colored(ctx, s.items_text, ui::TEXT_RIGHT, theme::pal.subtle);
    ui::layout_row_end(ctx);
}

fn placeholder(ctx: ui::Context, text: const u8[:]) {
    ui::layout_row_dynamic(ctx, 22.0, 1);
    ui::label_colored(ctx, text, ui::TEXT_CENTERED, theme::pal.subtle);
}

// Draws one frame of the main window over the whole screen.
fn frame(s: State&, ctx: ui::Context) {
    game::poll();
    shortcuts(s);
    let px = gfx::screen_size();
    let scale = ui::scale(ctx);
    let w = px.x / scale;
    let h = px.y / scale;
    let flags = ui::WINDOW_NO_SCROLLBAR | ui::WINDOW_BACKGROUND;
    if ui::begin(ctx, "CrabForge", ui::rect(0.0, 0.0, w, h), flags) {
        menubar(s, ctx);
        mode_strip(s, ctx, w);
        let body_h = h - MENU_H - TOOLBAR_H - STATUS_H - 16.0;
        ui::layout_row_dynamic(ctx, body_h, 1);
        if ui::group_begin(ctx, "page", 0) {
            let pw = w - 16.0;
            let ph = body_h - 8.0;
            match s.mode {
                0 => explorer::draw(ctx, pw, ph),
                1 => worldview::draw(ctx, pw, ph),
                2 => pedsview::draw(ctx, pw, ph),
                3 => audioview::draw(ctx, pw, ph),
                4 => radioview::draw(ctx, pw, ph),
                _ => favview::draw(ctx, pw, ph),
            }
            ui::group_end(ctx);
        }
        status_bar(s, ctx, w);
    }
    ui::end(ctx);
}
