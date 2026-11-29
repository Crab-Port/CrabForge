// The main window: menu bar, mode strip (with the Explorer's toolbar in
// Explorer mode), the current mode's page, status bar, and the dialog on
// top when one is open. One full-screen Nuklear window drawn each frame.

import std;
import vec;
import os;
import gfx;
import ui;
import core.update.updater;
import gui.theme;
import gui.icons;
import gui.game;
import gui.update_ui;
import gui.app_hooks;
import gui.gate;
import gui.viewer.viewer;
import gui.stores.textmap;
import gui.stores.favorites;
import gui.stores.presets;
import gui.stores.changelog;
import gui.stores.settings_stores;
import gui.stores.hashnames;
import gui.dialogs.common;
import gui.dialogs.all;
import gui.dialogs.favorite;
import gui.dialogs.presets;
import gui.dialogs.tagpack;
import gui.dialogs.index_prompt;
import gui.dialogs.folder;
import gui.explorer.widgets;
import gui.explorer.tree;
import gui.explorer.rows;
import gui.explorer.state;
import gui.explorer.actions;
import gui.pages.explorer;
import gui.pages.world;
import gui.pages.peds;
import gui.pages.audio;
import gui.pages.radio;
import gui.pages.favorites;
import gui.main_keys;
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
    started: bool = false,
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

var first_prompt_answered = false;

// What MainWindow and MainViewModel did on start: the stores, the theme,
// the last game folder or the first-launch prompt, the changelog after an update.
fn start(s: State&) {
    s.started = true;
    stores::load_favorites();
    stores::load_presets();
    stores::load_bindings();
    stores::load_visibility();
    stores::clean_legacy_files();
    s.dark = stores::load_dark_theme();
    if game::root.len == 0 {
        let last = stores::last_folder();
        if last.len > 0 && is_dir(last) { game::open_folder(last); }
        else { game::set_status("Use File > Open game folder to start."); dialogs::open_first_launch(); }
    }
    let v, ok = stores::parse_version(update::VERSION);
    if ok && stores::changelog_due(v) && !dialogs::is_open() {
        stores::mark_changelog_seen(v);
        dialogs::open(dialogs::CHANGELOG);
    }
}

fn set_dark(s: State&, dark: bool) {
    s.dark = dark;
    stores::save_dark_theme(dark);
}

// The first-launch and unindexed-folder prompts, and their answers.
fn prompts() {
    let choice, got = dialogs::take_index_prompt();
    if got {
        if choice == dialogs::PROMPT_SELECT_FOLDER_AND_SCAN { dialogs::pick_game_folder(true); }
        else if choice == dialogs::PROMPT_SELECT_FOLDER_ONLY { explorer::index_prompted = true; dialogs::pick_game_folder(false); }
        else if choice == dialogs::PROMPT_BUILD_INDEX_NOW { explorer::build_index(); }
    }
    if !dialogs::is_open() && !explorer::index_prompted && game::root.len > 0 && !game::busy && !explorer::has_index()
       && explorer::archive_count() > 0 {
        explorer::index_prompted = true;
        dialogs::open_unindexed(explorer::archive_count());
    }
}

// --- the rows the Edit menu, R and preset keys act on (SelectedActionRows):
// the current page's selection ---

fn edit_rows(s: State&) -> explorer::Row[>..] {
    var out: explorer::Row[>..] = [];
    if s.mode == MODE_FAVORITES {
        var r = explorer::Row { kind: -1, ref: -1 };
        if favview::current(r) { out.push(r); }
        return out;
    }
    if s.mode == MODE_AUDIO { audioview::action_rows(out); return out; }
    if s.mode == MODE_RADIO { radioview::bank_action_rows(out); return out; }
    return explorer::selected_rows();
}

fn edit_row(s: State&, out: explorer::Row&) -> bool {
    if s.mode == MODE_FAVORITES { return favview::current(out); }
    if s.mode == MODE_AUDIO || s.mode == MODE_RADIO {
        let rows = edit_rows(s);
        if rows.len == 0 { return false; }
        out = rows[0];
        return true;
    }
    return explorer::current_row(out);
}

// Window keys (OnWindowKeyDown), when no dialog is open.
// A modal window is open: a dialog, or the RAD Video Tools setup.
fn modal_open() -> bool { dialogs::is_open() || viewer::rad_open }

fn shortcuts(s: State&, ctx: ui::Context) {
    if modal_open() || viewer::is_open() || gate::keys_blocked() { return; }
    let typing = ui::wants_keyboard(ctx);
    let tag_mode = s.mode == MODE_EXPLORER || s.mode == MODE_AUDIO || s.mode == MODE_RADIO || s.mode == MODE_FAVORITES;
    if !typing && tag_mode {
        for p in stores::presets {
            let kb = stores::parse_keybind(p.keybind);
            if kb.ok && gfx::key_pressed(kb.sdl) && kb.ctrl == explorer::ctrl_down() && kb.alt == explorer::alt_down()
               && kb.shift == explorer::shift_down() {
                explorer::apply_preset(edit_rows(s), p);
                return;
            }
        }
    }
    if explorer::ctrl_down() {
        let keys = ["1", "2", "3", "4", "5", "6"];
        for k, i in keys { if gfx::key_pressed(k) { s.mode = i; return; } }
        if gfx::key_pressed("O") { dialogs::pick_game_folder(false); return; }
    }
    if s.mode == MODE_EXPLORER { explorer::keys(ctx, typing); }
    else if s.mode == MODE_FAVORITES { favview::keys(ctx, typing); }
    else if (s.mode == MODE_AUDIO || s.mode == MODE_RADIO) && !typing && explorer::no_mods() && gfx::key_pressed("R") {
        explorer::rename_selected(edit_rows(s));
    }
    // The C# window's navigation keys came after the preset, Ctrl and R keys.
    mainkeys::keys(ctx, s.mode);
}

// --- the menus ---

// A menu of the menu bar. Open, its drop-down covers what is under it
// (gate::enter_popup), so the page's own widgets leave its clicks alone.
var menu_layer: i64 = 0;

fn open_menu(ctx: ui::Context, label: const u8[:], size: float2) -> bool {
    if !ui::menu_begin_label(ctx, label, ui::TEXT_LEFT, size) { return false; }
    menu_layer = gate::enter_popup(ctx);
    return true;
}

fn close_menu(ctx: ui::Context) {
    gate::leave(menu_layer);
    ui::menu_end(ctx);
}

// Menu rows: each widget lays out its own row, so a height is the sum of
// these plus the menu's padding.
let ITEM_H: f32 = 26.0;
let SEPARATOR_H: f32 = 9.0;
let LABEL_H: f32 = 22.0;
let MENU_PAD: f32 = 20.0;

fn separator(ctx: ui::Context) {
    ui::layout_row_dynamic(ctx, 5.0, 1);
    let state, r = ui::widget(ctx);
    ui::stroke_line(ctx, r.x, r.y + 2.0, r.x + r.w, r.y + 2.0, 1.0, theme::pal.border);
}

fn group_label(ctx: ui::Context, text: const u8[:]) {
    ui::layout_row_dynamic(ctx, 18.0, 1);
    ui::label_colored(ctx, text, ui::TEXT_LEFT, theme::pal.subtle);
}

fn row22(ctx: ui::Context) { ui::layout_row_dynamic(ctx, 22.0, 1); }

// A menu item with its shortcut at the right.
fn item(ctx: ui::Context, text: const u8[:], shortcut: const u8[:]) -> bool {
    row22(ctx);
    let r = ui::widget_bounds(ctx);
    let clicked = ui::menu_item_label(ctx, text, ui::TEXT_LEFT);
    if shortcut.len > 0 { explorer::text_in(ctx, ui::rect(r.x, r.y, r.w - 8.0, r.h), shortcut, theme::fonts.text, theme::pal.subtle, true); }
    return clicked;
}

fn file_menu(s: State&, ctx: ui::Context) {
    if !open_menu(ctx, "File", float2 { 260.0, ITEM_H * 3.0 + SEPARATOR_H + MENU_PAD }) { return; }
    if item(ctx, "Open Game Folder...", "Ctrl+O") { dialogs::pick_game_folder(false); }
    // The system picker cannot be typed into, so a path can be given here, with the recent folders.
    if item(ctx, "Type a Folder Path...", "") { dialogs::open_folder_dialog(false); }
    separator(ctx);
    if item(ctx, "Exit", "") { s.quit = true; }
    close_menu(ctx);
}

fn edit_menu(s: State&, ctx: ui::Context) {
    let h = ITEM_H * (13 + max(stores::presets.len, 1)) + SEPARATOR_H * 3.0 + LABEL_H * 2.0 + 24.0 + MENU_PAD;
    if !open_menu(ctx, "Edit", float2 { 280.0, h }) { return; }
    let rows = edit_rows(s);
    var one = explorer::Row { kind: -1, ref: -1 };
    let has_one = edit_row(s, one);
    if item(ctx, "Open", "Enter") && has_one { explorer::open_row(one); }
    if item(ctx, "Reveal in Archive", "") && has_one { explorer::reveal(one); }
    if item(ctx, "Find in List (Jump)...", "Ctrl+G") { s.mode = MODE_EXPLORER; explorer::open_find(); explorer::focus_find = true; }
    if item(ctx, "Extract to Folder...", "Ctrl+E") { explorer::extract(rows); }
    if item(ctx, "Batch Export Converted...", "") { explorer::batch_export(rows); }
    separator(ctx);
    if item(ctx, "Rename...", "R") { explorer::rename_selected(rows); }
    group_label(ctx, "Set Color");
    ui::layout_row_static(ctx, 20.0, 22, stores::COLOR_HEXES.len);
    for hex, i in stores::COLOR_HEXES {
        if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, stores::COLOR_NAMES[i]); }
        if ui::button_color(ctx, ui::rgb_hex(hex)) { explorer::set_color(rows, hex); ui::menu_close(ctx); }
    }
    if item(ctx, "Clear Color", "") { explorer::set_color(rows, ""); }
    group_label(ctx, "Apply Preset");
    if stores::presets.len == 0 { row22(ctx); ui::label_colored(ctx, "  (No presets yet)", ui::TEXT_LEFT, theme::pal.subtle); }
    for p in stores::presets {
        if item(ctx, str("  ", p.name), p.keybind) { explorer::apply_preset(rows, p); }
    }
    if item(ctx, "  Manage Presets...", "") { dialogs::open_presets(); }
    if item(ctx, "Add / Rename Favorite...", "Ctrl+D") && has_one { explorer::favorite_row(one); }
    if item(ctx, "Remove from Favorites", "") && has_one { explorer::remove_favorite(one); }
    separator(ctx);
    if item(ctx, "Copy Name", "") { explorer::copy_rows(false); }
    if item(ctx, "Copy Path", "") { explorer::copy_rows(true); }
    separator(ctx);
    if item(ctx, "Properties", "") { explorer::properties(); }
    close_menu(ctx);
}

fn view_menu(s: State&, ctx: ui::Context) {
    if !open_menu(ctx, "View", float2 { 240.0, ITEM_H * 12.0 + LABEL_H * 3.0 + SEPARATOR_H + MENU_PAD }) { return; }
    row22(ctx);
    var dark = s.dark;
    if ui::checkbox_label(ctx, "Dark Theme", dark) { set_dark(s, dark); }
    group_label(ctx, "Columns");
    row22(ctx);
    let c = explorer::columns;
    var t = c.show_type;
    if ui::checkbox_label(ctx, "Type", t) { explorer::columns.show_type = t; explorer::save_columns(); }
    var z = c.show_size;
    if ui::checkbox_label(ctx, "Size", z) { explorer::columns.show_size = z; explorer::save_columns(); }
    var l = c.show_location;
    if ui::checkbox_label(ctx, "Location", l) { explorer::columns.show_location = l; explorer::save_columns(); }
    if item(ctx, "Reset Columns", "") { explorer::reset_columns(); }
    if item(ctx, "Custom Tags...", "") { dialogs::open(dialogs::CUSTOM_TAGS); }
    group_label(ctx, "Time of Day");
    row22(ctx);
    let times = ["dawn", "day", "sunset", "night"];
    let labels = ["Dawn", "Day", "Sunset", "Night"];
    let now = hooks::time_of_day();
    for name, i in times {
        if ui::option_label(ctx, labels[i], now == name) && now != name { hooks::set_time_of_day(name); }
    }
    var water = hooks::show_water();
    row22(ctx);
    if ui::checkbox_label(ctx, "Show Water", water) { hooks::toggle_water(); }
    separator(ctx);
    if item(ctx, "Refresh", "F5") { explorer::refresh(); }
    close_menu(ctx);
}

fn index_menu(ctx: ui::Context) {
    if !open_menu(ctx, "Index", float2 { 220.0, ITEM_H * 3.0 + MENU_PAD }) { return; }
    if item(ctx, "Load Index", "") { explorer::load_index(); }
    if item(ctx, "Build / Update Index", "") { explorer::build_index(); }
    if item(ctx, "Cancel Indexing", "") { hooks::cancel_indexing(); }
    close_menu(ctx);
}

fn tools_menu(ctx: ui::Context) {
    if !open_menu(ctx, "Tools", float2 { 270.0, ITEM_H * 6.0 + SEPARATOR_H * 2.0 + MENU_PAD }) { return; }
    if item(ctx, "Export All Textures...", "") { explorer::export_all_textures(); }
    if item(ctx, "Load Hash Names...", "") { explorer::load_hash_names(); }
    if item(ctx, "Setup RAD Video Tools (Bink)...", "") { hooks::setup_rad_video(); }
    separator(ctx);
    if item(ctx, "Export Labels & Colors...", "") { dialogs::open_tag_export(); }
    if item(ctx, "Import Labels & Colors...", "") { explorer::start_tag_import(); }
    separator(ctx);
    if item(ctx, "Clear Thumbnail Cache", "") { hooks::clear_thumbnail_cache(); }
    close_menu(ctx);
}

fn settings_menu(ctx: ui::Context) {
    if !open_menu(ctx, "Settings", float2 { 260.0, ITEM_H * 5.0 + SEPARATOR_H + MENU_PAD }) { return; }
    if item(ctx, "Keybindings...", "") { dialogs::open(dialogs::KEYBINDINGS); }
    if item(ctx, "Rename & Color Presets...", "") { dialogs::open_presets(); }
    if item(ctx, "Changelog...", "") { dialogs::open(dialogs::CHANGELOG); }
    separator(ctx);
    if item(ctx, hooks::check_menu_text(), "") { hooks::check_for_updates(); }
    if hooks::update_found() {
        if item(ctx, hooks::install_menu_text(), "") { hooks::install_update(); }
    } else {
        // Disabled: nothing to install.
        row22(ctx);
        ui::label_colored(ctx, str("  ", hooks::install_menu_text()), ui::TEXT_LEFT, theme::pal.subtle);
    }
    close_menu(ctx);
}

fn menubar(s: State&, ctx: ui::Context) {
    ui::menubar_begin(ctx);
    ui::layout_row_static(ctx, MENU_H - 4.0, 64, 6);
    file_menu(s, ctx);
    edit_menu(s, ctx);
    view_menu(s, ctx);
    index_menu(ctx);
    tools_menu(ctx);
    settings_menu(ctx);
    ui::menubar_end(ctx);
}

// --- the mode strip ---

fn mode_strip(s: State&, ctx: ui::Context, width: f32) {
    let badge = update_ui::badge();
    let explorer_mode = s.mode == MODE_EXPLORER;
    ui::layout_row_begin(ctx, ui::STATIC, TOOLBAR_H - 6.0, MODE_LABELS.len + 12);
    for label, i in MODE_LABELS {
        ui::layout_row_push(ctx, 96.0);
        var on = s.mode == i;
        if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, MODE_TIPS[i]); }
        if ui::selectable_label(ctx, str(mode_icon(i), "  ", label), ui::TEXT_CENTERED, on) { s.mode = i; }
    }
    let used = 96.0 * MODE_LABELS.len + 10.0;
    let badge_w: f32 = if badge.len > 0 { ui::text_width(theme::fonts.text, badge) + 44.0 } else { 0.0 };
    let rest = width - used - badge_w - 32.0 - 40.0;
    ui::layout_row_push(ctx, 10.0);
    ui::spacing(ctx, 1);
    if explorer_mode {
        ui::layout_row_push(ctx, 30.0);
        explorer::toolbar(ctx, rest);
    } else {
        ui::layout_row_push(ctx, max(0.0, rest));
        ui::spacing(ctx, 1);
    }
    if badge_w > 0.0 {
        ui::layout_row_push(ctx, badge_w);
        if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, update_ui::tip()); }
        var st = ui::style(ctx).button;
        st.normal = ui::style_item_color(theme::hex(theme::UPDATE_GREEN));
        st.hover = ui::style_item_color(theme::hex(theme::UPDATE_GREEN));
        st.text_normal = ui::rgb(255, 255, 255);
        st.text_hover = ui::rgb(255, 255, 255);
        if ui::button_label_styled(ctx, st, str(icons::DOWNLOAD, "  ", badge)) { hooks::install_update(); }
    }
    ui::layout_row_push(ctx, 32.0);
    if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, if s.dark { "Switch to light theme" } else { "Switch to dark theme" }); }
    if ui::button_label(ctx, if s.dark { icons::SUN } else { icons::MOON }) { set_dark(s, !s.dark); }
    ui::layout_row_end(ctx);
}

fn status_bar(s: State&, ctx: ui::Context, width: f32) {
    let items = if s.mode == MODE_EXPLORER { explorer::items_text[..] } else { "" };
    let items_w = ui::text_width(theme::fonts.text, items) + 24.0;
    ui::layout_row_begin(ctx, ui::STATIC, STATUS_H - 6.0, 2);
    ui::layout_row_push(ctx, width - items_w - 24.0);
    let r = ui::widget_bounds(ctx);
    ui::spacing(ctx, 1);
    explorer::text_in(ctx, r, game::status, theme::fonts.text, theme::pal.text, false);
    ui::layout_row_push(ctx, items_w);
    ui::label_colored(ctx, items, ui::TEXT_RIGHT, theme::pal.subtle);
    ui::layout_row_end(ctx);
}

// A button let go in the frame it went down in (a slow frame) is let go a
// frame later, so every click spans two frames: Nuklear's buttons, menu
// items and check boxes act on a press they see still down.
struct HeldRelease { button: i64, x: i64, y: i64 }
var held_releases: HeldRelease[>..];

// The frame's input, as ui::input_from_gfx gives it, but with the release
// of a click inside one frame held over to the next.
// shortcut: a copy of ui::input_from_gfx's body, internals included; follow
// that function when the ui package changes it, or drop this for a hook it gains.
fn input(ctx: ui::Context) {
    if ui::renderer.opened != gfx::open_count() { ui::make_renderer(); }
    if !ui::renderer.text_input {
        gfx::text_input(true);
        ui::renderer.text_input = true;
    }
    // What a text edit copied last frame goes to the system clipboard.
    let text, copied_some = ui::copied(ctx);
    if copied_some { gfx::set_clipboard(text); }
    ui::input_begin(ctx);
    for h in held_releases { ui::input_button(ctx, h.button, h.x, h.y, false); }
    held_releases.clear();
    var went_down: bool[6] = [false; 6];
    for e in gfx::events() {
        let x = floor(e.x) as! i64;
        let y = floor(e.y) as! i64;
        if e.kind == gfx::EVENT_MOUSE_MOTION {
            ui::input_motion(ctx, x, y);
        } else if e.kind == gfx::EVENT_MOUSE_BUTTON {
            let b = match e.button {
                1 => ui::BUTTON_LEFT,
                2 => ui::BUTTON_MIDDLE,
                3 => ui::BUTTON_RIGHT,
                4 => ui::BUTTON_X1,
                5 => ui::BUTTON_X2,
                _ => -1,
            };
            if b == ui::BUTTON_LEFT && e.clicks > 1 { input_button(ctx, ui::BUTTON_DOUBLE, x, y, e.down, went_down); }
            if b >= 0 { input_button(ctx, b, x, y, e.down, went_down); }
        } else if e.kind == gfx::EVENT_MOUSE_WHEEL {
            ui::input_scroll(ctx, float2 { e.x, e.y });
        } else if e.kind == gfx::EVENT_TEXT {
            ui::input_unicode(ctx, e.codepoint);
        } else if e.kind == gfx::EVENT_KEY {
            ui::input_gfx_key(ctx, e);
        }
    }
    ui::input_end(ctx);
    ui::set_delta_time(ctx, gfx::delta_time() as f32);
}

fn input_button(ctx: ui::Context, b: i64, x: i64, y: i64, down: bool, went_down: bool[6]&) {
    if down { went_down[b] = true; }
    else if went_down[b] { held_releases.push(HeldRelease { button: b, x: x, y: y }); return; }
    ui::input_button(ctx, b, x, y, down);
}

// Draws one frame: the main window over the whole screen, then the viewer
// and the dialog over it.
fn frame(s: State&, ctx: ui::Context) {
    gate::begin_frame(ctx);
    game::poll();
    if !s.started { start(s); }
    shortcuts(s, ctx);
    explorer::sync(s.mode == MODE_EXPLORER);
    explorer::poll_actions();
    if explorer::want_mode >= 0 { s.mode = explorer::want_mode; explorer::want_mode = -1; }
    let px = gfx::screen_size();
    let scale = ui::scale(ctx);
    let w = px.x / scale;
    let h = px.y / scale;
    // While a modal window is open the main window takes no input at all,
    // so Nuklear's own widgets in it stay still too.
    let flags = ui::WINDOW_NO_SCROLLBAR | ui::WINDOW_BACKGROUND | (if modal_open() { ui::WINDOW_NO_INPUT } else { 0 });
    if ui::begin(ctx, "CrabForge", ui::rect(0.0, 0.0, w, h), flags) {
        menubar(s, ctx);
        mode_strip(s, ctx, w);
        let body_h = h - MENU_H - TOOLBAR_H - STATUS_H - 16.0;
        ui::layout_row_dynamic(ctx, body_h, 1);
        if ui::group_begin(ctx, "page", ui::WINDOW_NO_SCROLLBAR) {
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
        prompts();
        explorer::flush_status();
    }
    ui::end(ctx);
    dialogs::poll_folder_picker();
    // The viewer overlay, over the main window; it also runs its thumbnail,
    // export and video polling, so it is called on every frame.
    viewer::draw(ctx);
    // The dialog last, over the viewer too: it may be the viewer's.
    dialogs::draw(ctx, w, h);
}
