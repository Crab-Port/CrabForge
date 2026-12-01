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
import gui.dialogs.common;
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
// Its content height as last laid out (SizeToContent), and whether it is
// still to be placed, or centred again once its height is known.
var rad_fit: f32 = 0.0;
var rad_placing = false;
var rad_centring = false;

let RAD_WIN = "rad-setup";

// Tools > RAD Video Tools (Bink 2)...
fn open_rad_setup() {
    rad_open = true;
    rad_placing = true;
    rad_centring = true;
    rad_found = rad_path();
    rad_message.clear();
    rad_dismissed = stores::rad_video_prompt_dismissed();
}

fn close_rad_setup(ctx: ui::Context) {
    stores::set_rad_video_prompt_dismissed(rad_dismissed);
    rad_open = false;
    ui::window_close(ctx, RAD_WIN);
}

// The card's first line: what was found, or what went wrong.
fn rad_status() -> u8[>..], ui::Color {
    if rad_message.len > 0 { return str(rad_message), theme::hex(if rad_message_bad { 0xef4444 } else { 0xf59e0b }); }
    if rad_found.len > 0 { return str("[OK] Found: ", rad_found), theme::hex(0x22c55e); }
    return str("[!] radvideo64.exe was not found on your system."), theme::hex(0xf59e0b);
}

// RadVideoSetupDialog.axaml: Width 520, Border Padding 20,18 round a
// StackPanel (Spacing 12): the title and its line (Spacing 2), the card
// (RfCard, CornerRadius 6, Padding 12, Spacing 8) with the status, the
// licensing note (LineHeight 18) and the download address (RfChrome,
// CornerRadius 4, Padding 8,6), the three buttons (Spacing 8), and the
// startup check box with Later (Margin 0,4,0,0).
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
    let px = gfx_screen_ui(ctx);
    let place = dialogs::centred(ctx, px.x, px.y, float2 { dw, if rad_fit > 0.0 { rad_fit } else { 315.0 } });
    // A modal dialog, as RadVideoSetupDialog.ShowDialog was: it covers its
    // place at the gate's DIALOG layer and holds every other window still.
    let outer = gate::enter(gate::DIALOG);
    defer gate::leave(outer);
    gate::modal();
    ui::window_show(ctx, RAD_WIN, ui::SHOWN);
    if rad_placing { ui::window_set_bounds(ctx, RAD_WIN, place); rad_placing = false; }
    if !dialogs::begin_window(ctx, RAD_WIN, "RAD Video Tools (Bink 2)", place, ui::WINDOW_CLOSABLE) {
        dialogs::end_window(ctx);
        close_rad_setup(ctx);
        return;
    }
    dialogs::laid_h = 0.0;
    var s = dialogs::stack(ctx, 20.0, 18.0, dw, 12.0);
    let title = theme::fonts.title;
    let f = theme::fonts.text;
    let sub = "Required for previewing .bk2 / .bik game videos inside CrabForge.";
    let th = dialogs::text_h(title);
    let sh = dialogs::wrapped_h(f, sub, s.w, dialogs::LINE_H);
    dialogs::row(ctx, s, th + 2.0 + sh);
    dialogs::at(ctx, s, 0.0, 0.0, s.w, th);
    dialogs::text(ctx, "RAD Video Tools (Bink 2)", title, theme::pal.text);
    dialogs::at(ctx, s, 0.0, th + 2.0, s.w, sh);
    dialogs::wrapped(ctx, sub, f, theme::pal.subtle, dialogs::LINE_H);
    dialogs::row_end(ctx);
    // The card.
    let status, color = rad_status();
    var lines: u8[>..] = [];
    lines.append(status);
    if !platform::is_windows() && rad_found.len > 0 && !rad_runner_ok() {
        lines.append("\n[!] wine was not found on PATH; radvideo64.exe runs under Wine here.");
    }
    let info = "CrabForge cannot bundle RAD Video Tools (Bink 2) for licensing reasons. Download and install the free RAD Video Tools from RAD Game Tools, then click Rescan or locate radvideo64.exe manually.";
    let bold = theme::fonts.semibold13;
    let mono = theme::fonts.mono;
    let iw = s.w - 26.0;
    let lh = dialogs::wrapped_h(bold, lines, iw, dialogs::LINE_H);
    let ih = dialogs::wrapped_h(f, info, iw, 18.0);
    let uh = ui::info(mono).height + 14.0;
    let ch = 26.0 + lh + 8.0 + ih + 8.0 + uh;
    dialogs::row(ctx, s, ch);
    dialogs::at(ctx, s, 0.0, 0.0, s.w, ch);
    dialogs::card(ctx, theme::pal.card, 6.0);
    dialogs::at(ctx, s, 13.0, 13.0, iw, lh);
    dialogs::wrapped(ctx, lines, bold, color, dialogs::LINE_H);
    dialogs::at(ctx, s, 13.0, 13.0 + lh + 8.0, iw, ih);
    dialogs::wrapped(ctx, info, f, theme::pal.subtle, 18.0);
    let uy = 13.0 + lh + 8.0 + ih + 8.0;
    dialogs::at(ctx, s, 13.0, uy, iw, uh);
    dialogs::card(ctx, theme::pal.chrome, 4.0);
    dialogs::at(ctx, s, 22.0, uy + 7.0, iw - 18.0, ui::info(mono).height);
    dialogs::text(ctx, stores::RAD_VIDEO_DOWNLOAD_URL, mono, theme::pal.accent);
    dialogs::row_end(ctx);
    // The buttons, at the left.
    let bh = theme::DIALOG.h;
    dialogs::row(ctx, s, bh);
    let dl = "Download RAD Video Tools";
    let loc = "Locate radvideo64.exe...";
    var x: f32 = 0.0;
    dialogs::at(ctx, s, x, 0.0, dialogs::dialog_w(dl), bh);
    if dialogs::accent_button(ctx, dl) && !dialogs::open_url(stores::RAD_VIDEO_DOWNLOAD_URL) {
        rad_message.clear();
        rad_message.append("[!] Could not open browser.");
        rad_message_bad = true;
    }
    x += dialogs::dialog_w(dl) + 8.0;
    dialogs::at(ctx, s, x, 0.0, dialogs::dialog_w(loc), bh);
    if theme::dialog_button(ctx, loc, true) && !rad_picking { rad_picking = dialog::open_file("", "radvideo64.exe", "exe"); }
    x += dialogs::dialog_w(loc) + 8.0;
    dialogs::at(ctx, s, x, 0.0, dialogs::dialog_w("Rescan"), bh);
    if theme::dialog_button(ctx, "Rescan", true) {
        rad_found = rad_path();
        rad_message.clear();
    }
    dialogs::row_end(ctx);
    // The startup check box, and Later (Done once found) at the right.
    let later = if rad_found.len > 0 { "Done" } else { "Later" };
    let check = "Don't show this on startup";
    dialogs::row(ctx, s, bh, 4.0);
    dialogs::at(ctx, s, 0.0, 0.0, theme::checkbox_w(check), bh);
    theme::checkbox(ctx, check, rad_dismissed, "");
    dialogs::at(ctx, s, s.w - dialogs::dialog_w(later), 0.0, dialogs::dialog_w(later), bh);
    let done = theme::dialog_button(ctx, later, true);
    dialogs::row_end(ctx);
    dialogs::stack_end(s, 18.0);
    let b = ui::window_get_bounds(ctx);
    dialogs::end_window(ctx);
    dialogs::fit_window(ctx, RAD_WIN, b, dialogs::laid_h, rad_centring, px);
    rad_fit = dialogs::laid_h;
    rad_centring = false;
    if done || gfx_escape() { close_rad_setup(ctx); }
}

fn gfx_screen_ui(ctx: ui::Context) -> float2 {
    let px = gfx::screen_size();
    let s = ui::scale(ctx);
    return float2 { px.x / s, px.y / s };
}

fn gfx_escape() -> bool { gfx::key_pressed("Escape") }
