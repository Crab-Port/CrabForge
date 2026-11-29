// The external tools a video needs (ToolPaths: radvideo64.exe, ffmpeg) and
// RadVideoSetupDialog. On systems other than Windows radvideo64.exe runs
// under Wine, so Wine's own install folders are searched too.

import std;
import os;
import vec;
import gfx;
import ui;
import gui.gate;
import core.platform;
import gui.theme;
import gui.dialog;
import gui.dialogs.index_prompt;
import gui.stores.settings_stores;
namespace viewer;

fn on_path(name: const u8[:], out: u8[>..]&) -> bool {
    var path_var: u8[>..] = [];
    guard env("PATH", path_var) else { return false; }
    let sep: u8 = if platform::is_windows() { ';' } else { ':' };
    var found = false;
    var p: u8[>..] = [];
    each_split(path_var, sep) {
        let d = trim(it);
        if !found && d.len > 0 {
            p.clear();
            format(p, d, if platform::is_windows() { "\\" } else { "/" }, name);
            if file_exists(p) { out.append(p); found = true; }
        }
    };
    return found;
}

// FindRadVideo, then (off Windows) the default Wine prefix's Program Files.
fn rad_path() -> u8[>..] {
    var found = stores::find_rad_video();
    if found.len > 0 || platform::is_windows() { return found; }
    var home: u8[>..] = [];
    env("HOME", home);
    var prefix: u8[>..] = [];
    if !env("WINEPREFIX", prefix) || prefix.len == 0 { prefix.clear(); format(prefix, home, "/.wine"); }
    for dir in ["/drive_c/Program Files (x86)/RADVideo/radvideo64.exe", "/drive_c/Program Files/RADVideo/radvideo64.exe"] {
        var p: u8[>..] = [];
        format(p, prefix, dir);
        if file_exists(p) { found.append(p); return found; }
    }
    return found;
}

// Whether radvideo64.exe can be started here: natively, or through wine.
fn rad_runner_ok() -> bool {
    if platform::is_windows() { return true; }
    var p: u8[>..] = [];
    return on_path("wine", p);
}

// FindFfmpeg: beside the program, then PATH.
fn ffmpeg_path() -> u8[>..] {
    var out: u8[>..] = [];
    let exe = if platform::is_windows() { "ffmpeg.exe" } else { "ffmpeg" };
    var self_path: u8[>..] = [];
    if platform::exe_path(self_path) {
        var cut = 0;
        for c, i in self_path { if c == '/' || c == '\\' { cut = i + 1; } }
        var p: u8[>..] = [];
        format(p, self_path[..cut], exe);
        if file_exists(p) { out.append(p); return out; }
    }
    on_path(exe, out);
    return out;
}

var rad_open = false;
var rad_found: u8[>..];
var rad_message: u8[..160];
var rad_message_bad = false;
var rad_dismissed = false;
var rad_picking = false;

let RAD_WIN = "rad-setup";

// Tools > RAD Video Tools (Bink 2)...
fn open_rad_setup() {
    rad_open = true;
    rad_found = rad_path();
    rad_message.clear();
    rad_dismissed = stores::rad_video_prompt_dismissed();
}

fn close_rad_setup(ctx: ui::Context) {
    stores::set_rad_video_prompt_dismissed(rad_dismissed);
    rad_open = false;
    ui::window_close(ctx, RAD_WIN);
}

fn colored_line(ctx: ui::Context, text: const u8[:], hex: const u8[:]) {
    ui::layout_row_dynamic(ctx, 20.0, 1);
    ui::label_colored(ctx, text, ui::TEXT_LEFT, ui::rgb_hex(hex));
}

fn draw_rad_setup(ctx: ui::Context) {
    if rad_picking {
        var picked: u8[>..] = [];
        let r = dialog::poll(picked);
        if r != 0 { rad_picking = false; }
        if r > 0 {
            stores::set_rad_video_path(picked);
            rad_found.clear();
            rad_found.append(picked);
            rad_message.clear();
        }
    }
    guard rad_open else { return; }
    let dw: f32 = 520.0;
    let dh: f32 = 316.0;
    let px = gfx_screen_ui(ctx);
    let x = max(0.0, (px.x - dw) * 0.5);
    let y = max(0.0, (px.y - dh) / 3.0);
    let flags = ui::WINDOW_TITLE | ui::WINDOW_BORDER | ui::WINDOW_MOVABLE | ui::WINDOW_CLOSABLE | ui::WINDOW_NO_SCROLLBAR;
    // A modal dialog, as RadVideoSetupDialog.ShowDialog was: it covers its
    // place at the gate's DIALOG layer and holds every other window still.
    let outer = gate::enter(gate::DIALOG);
    defer gate::leave(outer);
    gate::modal();
    ui::window_show(ctx, RAD_WIN, ui::SHOWN);
    if !ui::begin_titled(ctx, RAD_WIN, "RAD Video Tools (Bink 2)", ui::rect(x, y, dw, dh), flags) {
        ui::end(ctx);
        close_rad_setup(ctx);
        return;
    }
    ui::window_set_focus(ctx, RAD_WIN);
    gate::cover(ui::window_get_bounds(ctx));
    ui::layout_row_dynamic(ctx, 26.0, 1);
    ui::style_push_font(ctx, theme::fonts.title);
    ui::label(ctx, "RAD Video Tools (Bink 2)", ui::TEXT_LEFT);
    ui::style_pop_font(ctx);
    ui::layout_row_dynamic(ctx, 18.0, 1);
    ui::label_colored(ctx, "Required for previewing .bk2 / .bik game videos inside CrabForge.", ui::TEXT_LEFT, theme::pal.subtle);
    ui::layout_row_dynamic(ctx, 136.0, 1);
    if ui::group_begin(ctx, "rad-card", ui::WINDOW_BORDER | ui::WINDOW_NO_SCROLLBAR) {
        if rad_message.len > 0 {
            colored_line(ctx, rad_message, if rad_message_bad { "#EF4444" } else { "#F59E0B" });
        } else if rad_found.len > 0 {
            colored_line(ctx, str("[OK] Found: ", rad_found), "#22C55E");
        } else {
            colored_line(ctx, "[!] radvideo64.exe was not found on your system.", "#F59E0B");
        }
        if !platform::is_windows() && rad_found.len > 0 && !rad_runner_ok() {
            colored_line(ctx, "[!] wine was not found on PATH; radvideo64.exe runs under Wine here.", "#F59E0B");
        }
        ui::layout_row_dynamic(ctx, 56.0, 1);
        ui::label_colored_wrap(ctx, "CrabForge cannot bundle RAD Video Tools (Bink 2) for licensing reasons. Download and install the free RAD Video Tools from RAD Game Tools, then click Rescan or locate radvideo64.exe manually.", theme::pal.subtle);
        ui::layout_row_dynamic(ctx, 22.0, 1);
        ui::style_push_font(ctx, theme::fonts.mono);
        ui::label_colored(ctx, stores::RAD_VIDEO_DOWNLOAD_URL, ui::TEXT_LEFT, theme::pal.accent);
        ui::style_pop_font(ctx);
        ui::group_end(ctx);
    }
    ui::layout_row_begin(ctx, ui::STATIC, 28.0, 3);
    ui::layout_row_push(ctx, 190.0);
    if ui::button_label(ctx, "Download RAD Video Tools") && !dialogs::open_url(stores::RAD_VIDEO_DOWNLOAD_URL) {
        rad_message.clear();
        rad_message.append("[!] Could not open browser.");
        rad_message_bad = true;
    }
    ui::layout_row_push(ctx, 170.0);
    if ui::button_label(ctx, "Locate radvideo64.exe...") && !rad_picking {
        rad_picking = dialog::open_file("", "radvideo64.exe", "exe");
    }
    ui::layout_row_push(ctx, 100.0);
    if ui::button_label(ctx, "Rescan") {
        rad_found = rad_path();
        rad_message.clear();
    }
    ui::layout_row_end(ctx);
    ui::layout_row_begin(ctx, ui::STATIC, 28.0, 3);
    ui::layout_row_push(ctx, 220.0);
    ui::checkbox_label(ctx, "Don't show this on startup", rad_dismissed);
    ui::layout_row_push(ctx, dw - 220.0 - 110.0);
    ui::spacer(ctx);
    ui::layout_row_push(ctx, 80.0);
    let done = ui::button_label(ctx, if rad_found.len > 0 { "Done" } else { "Later" });
    ui::layout_row_end(ctx);
    ui::end(ctx);
    if done || gfx_escape() { close_rad_setup(ctx); }
}

fn gfx_screen_ui(ctx: ui::Context) -> float2 {
    let px = gfx::screen_size();
    let s = ui::scale(ctx);
    return float2 { px.x / s, px.y / s };
}

fn gfx_escape() -> bool { gfx::key_pressed("Escape") }
