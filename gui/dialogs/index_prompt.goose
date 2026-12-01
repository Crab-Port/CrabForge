// IndexPromptDialog: on first launch, pick the game folder (and index
// it); for a folder without an index, offer to build it. Either shows the
// RAD Video Tools card when radvideo64 is not found.

import std;
import ui;
import gui.theme;
import gui.icons;
import core.index.game_index;
import core.platform;
import gui.stores.settings_stores;
import gui.dialogs.common;
namespace dialogs;

let PROMPT_LATER = 0;
let PROMPT_SELECT_FOLDER_ONLY = 1;
let PROMPT_SELECT_FOLDER_AND_SCAN = 2;
let PROMPT_BUILD_INDEX_NOW = 3;

var ip_first_launch = true;
var ip_archives: i64 = 0;
var ip_rad_video: u8[>..];
// The RAD Video Tools card: shown when radvideo64 was not found as the dialog opened.
var ip_bink_card = false;
var ip_bink_error: u8[..128];
var ip_answered = false;
var ip_choice: i64 = 0;
// Set by the Locate button: the app opens the file picker and reports back.
var ip_locate_requested = false;

fn open_first_launch() {
    ip_first_launch = true;
    ip_answered = false;
    ip_rad_video = stores::find_rad_video();
    ip_bink_card = ip_rad_video.len == 0;
    ip_bink_error.clear();
    open(INDEX_PROMPT);
}

fn open_unindexed(archives: i64) {
    open_first_launch();
    ip_first_launch = false;
    ip_archives = archives;
}

fn take_index_prompt() -> i64, bool {
    if !ip_answered { return PROMPT_LATER, false; }
    ip_answered = false;
    return ip_choice, true;
}

fn rad_video_located(path: const u8[:]) {
    stores::set_rad_video_path(path);
    ip_rad_video.clear();
    ip_rad_video.append(path);
}

fn prompt_answer(ctx: ui::Context, choice: i64) {
    ip_choice = choice;
    ip_answered = true;
    close(ctx);
}

fn open_url(url: const u8[:]) -> bool {
    let opener = if platform::is_windows() { "explorer" } else { "xdg-open" };
    let args = [opener, url];
    return platform::spawn(args) != 0;
}

// The RAD Video Tools card's first line: found, missing, or an error.
fn bink_status() -> u8[>..], ui::Color {
    if ip_bink_error.len > 0 { return str(ip_bink_error), theme::hex(RED); }
    if ip_rad_video.len > 0 { return str("[OK] Found: ", ip_rad_video), theme::hex(0x22c55e); }
    return str("[!] RAD Video Tools (Bink 2) not found"), theme::hex(0xf59e0b);
}

// IndexPromptDialog.axaml: Width 520, Border Padding 20,18 round a
// StackPanel (Spacing 12): the icon and heading (Spacing 10), the body
// (LineHeight 20), the hint card (RfChrome, CornerRadius 4, Padding 12,9,
// LineHeight 18), the RAD Video Tools card when radvideo64 was not found
// at the start (RfCard, Padding 12,10), and the buttons (Margin 0,6,0,0).
fn draw_index_prompt(ctx: ui::Context, w: f32, h: f32) {
    let dw: f32 = 520.0;
    let title = if ip_first_launch { "Welcome to CrabForge" } else { "Build Asset Index?" };
    if !begin(ctx, title, w, h, dw, 420.0) { end_closed(ctx); return; }
    var body: u8[>..] = [];
    if ip_first_launch {
        body.append("No game folder is selected yet. Choose the folder containing your .rpf archives to get started.\n\nBuilding the asset index right after is strongly recommended: because .rpf tables of contents are encrypted, archives appear empty until scanned. Indexing unlocks all Categories (Audio, Video, Vehicles, Characters, Models, Maps), instant search, and World/Peds.");
    } else {
        body.append("Found ");
        index::format_n0(body, ip_archives);
        body.append(" .rpf archive(s), but no asset index exists for this folder yet.\n\nBecause .rpf tables of contents are encrypted, scanning once is strongly recommended so you can easily browse Categories (Audio, Video, Vehicles, Weapons, Characters, Models, Maps), use global search, and open World/Peds.");
    }
    let hint = if ip_first_launch { "You only need to scan once: progress is cached automatically and can be cancelled or resumed anytime." }
               else { "This only needs to run once: finished archives are cached automatically and you can cancel/resume anytime." };
    var s = stack(ctx, 20.0, 18.0, dw, 12.0);
    let head = theme::fonts.semibold15;
    let icon_f = theme::fonts.text;
    let head_h = max(text_h(head), text_h(icon_f));
    row(ctx, s, head_h);
    at(ctx, s, 0.0, 0.0, theme::ICON_BOX, head_h);
    let is, ir = ui::widget(ctx);
    if is != ui::WIDGET_INVALID { theme::icon_at(ctx, ir.x, ir, if ip_first_launch { icons::FOLDER } else { icons::SEARCH }, theme::hex(0x3b82f6)); }
    at(ctx, s, theme::ICON_BOX + 10.0, 0.0, s.w - theme::ICON_BOX - 10.0, head_h);
    let hs, hr = ui::widget(ctx);
    if hs != ui::WIDGET_INVALID { theme::text_at(ctx, hr.x, hr, if ip_first_launch { "Select Game Folder & Build Asset Index" } else { "Strongly Recommended: Build Asset Index" }, head, theme::pal.text); }
    row_end(ctx);
    let f = theme::fonts.text;
    wrapped_row(ctx, s, body, f, theme::pal.subtle, 20.0);
    let hint_h = wrapped_h(f, hint, s.w - 26.0, 18.0);
    row(ctx, s, hint_h + 20.0);
    at(ctx, s, 0.0, 0.0, s.w, hint_h + 20.0);
    card(ctx, theme::pal.chrome, 4.0);
    at(ctx, s, 13.0, 10.0, s.w - 26.0, hint_h);
    wrapped(ctx, hint, f, theme::pal.text, 18.0);
    row_end(ctx);
    if ip_bink_card {
        let status, color = bink_status();
        let bold = theme::fonts.bold;
        let small = theme::fonts.small;
        let info = "Required for .bk2 / .bik video preview (cannot be bundled for licensing reasons).";
        let iw = s.w - 26.0;
        let sh = wrapped_h(bold, status, iw, LINE_H);
        let ih = wrapped_h(small, info, iw, LINE_H);
        let ch = 22.0 + sh + 6.0 + ih + 6.0 + 4.0 + theme::COMPACT.h;
        row(ctx, s, ch);
        at(ctx, s, 0.0, 0.0, s.w, ch);
        card(ctx, theme::pal.card, 4.0);
        at(ctx, s, 13.0, 11.0, iw, sh);
        wrapped(ctx, status, bold, color, LINE_H);
        at(ctx, s, 13.0, 11.0 + sh + 6.0, iw, ih);
        wrapped(ctx, info, small, theme::pal.subtle, LINE_H);
        var x: f32 = 13.0;
        let by = 11.0 + sh + 6.0 + ih + 6.0 + 4.0;
        let names = ["Download RAD Video Tools", "Locate radvideo64.exe...", "Rescan"];
        for name, i in names {
            let bw = theme::button_w(theme::COMPACT, "", name);
            at(ctx, s, x, by, bw, theme::COMPACT.h);
            if theme::compact(ctx, "", name, "", true) {
                if i == 0 && !open_url(stores::RAD_VIDEO_DOWNLOAD_URL) {
                    ip_bink_error.clear();
                    ip_bink_error.append("[!] Could not open browser.");
                }
                if i == 1 { ip_locate_requested = true; }
                if i == 2 { ip_bink_error.clear(); ip_rad_video = stores::find_rad_video(); }
            }
            x += bw + 6.0;
        }
        row_end(ctx);
    }
    var b: i64 = -1;
    if ip_first_launch {
        let labels = ["Later", "Select Folder Only", "Select Folder & Scan"];
        b = button_row(ctx, s, 6.0, "", labels, true);
    } else {
        let labels = ["Later", "Build Index Now"];
        b = button_row(ctx, s, 6.0, "", labels, true);
    }
    stack_end(s, 18.0);
    let last = if ip_first_launch { 2 } else { 1 };
    if b == last || enter() { prompt_answer(ctx, if ip_first_launch { PROMPT_SELECT_FOLDER_AND_SCAN } else { PROMPT_BUILD_INDEX_NOW }); }
    else if ip_first_launch && b == 1 { prompt_answer(ctx, PROMPT_SELECT_FOLDER_ONLY); }
    else if b == 0 || escape() { prompt_answer(ctx, PROMPT_LATER); }
    end(ctx);
}
