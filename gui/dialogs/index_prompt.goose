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
var ip_rad_checked = false;
var ip_bink_error: u8[..128];
var ip_answered = false;
var ip_choice: i64 = 0;
// Set by the Locate button: the app opens the file picker and reports back.
var ip_locate_requested = false;

fn open_first_launch() {
    ip_first_launch = true;
    ip_answered = false;
    ip_rad_video = stores::find_rad_video();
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

// How many lines Nuklear wraps `text` to in `width`, with room for word breaks.
fn text_lines(text: const u8[:], width: f32) -> f32 { 1.0 + (ui::text_width(theme::fonts.text, text) / (width * 0.9)) as! i64 }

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

fn draw_index_prompt(ctx: ui::Context, w: f32, h: f32) {
    let dw: f32 = 520.0;
    let bink = ip_rad_video.len == 0;
    var body: u8[>..] = [];
    if ip_first_launch {
        body.append("No game folder is selected yet. Choose the folder containing your .rpf archives to get started. Building the asset index right after is strongly recommended: because .rpf tables of contents are encrypted, archives appear empty until scanned. Indexing unlocks all Categories (Audio, Video, Vehicles, Characters, Models, Maps), instant search, and World/Peds.");
    } else {
        body.append("Found ");
        index::format_n0(body, ip_archives);
        body.append(" .rpf archive(s), but no asset index exists for this folder yet. Because .rpf tables of contents are encrypted, scanning once is strongly recommended so you can easily browse Categories (Audio, Video, Vehicles, Weapons, Characters, Models, Maps), use global search, and open World/Peds.");
    }
    let body_h = text_lines(body, dw - 40.0) * 17.0;
    let dh = 176.0 + body_h + (if bink { 124.0 } else { 0.0 }) + (if ip_rad_checked && !bink { 24.0 } else { 0.0 });
    let title = if ip_first_launch { "Welcome to CrabForge" } else { "Build Asset Index?" };
    if !begin(ctx, title, w, h, dw, dh) { end_closed(ctx); return; }
    // The Lucide glyph is in the text font only, so it sits in a column of its own.
    ui::layout_row_begin(ctx, ui::STATIC, 26.0, 2);
    ui::layout_row_push(ctx, 22.0);
    ui::label_colored(ctx, if ip_first_launch { icons::FOLDER } else { icons::SEARCH }, ui::TEXT_LEFT, theme::pal.accent);
    ui::layout_row_push(ctx, dw - 60.0);
    ui::style_push_font(ctx, theme::fonts.title);
    ui::label(ctx, if ip_first_launch { "Select Game Folder & Build Asset Index" } else { "Strongly Recommended: Build Asset Index" }, ui::TEXT_LEFT);
    ui::style_pop_font(ctx);
    ui::layout_row_end(ctx);
    ui::layout_row_dynamic(ctx, body_h, 1);
    wrapped(ctx, body, theme::pal.subtle);
    ui::layout_row_dynamic(ctx, 36.0, 1);
    let hint = if ip_first_launch { "You only need to scan once. Progress is cached automatically and can be cancelled or resumed anytime." }
               else { "This only needs to run once. Finished archives are cached automatically and you can cancel or resume anytime." };
    wrapped(ctx, hint, theme::pal.text);
    if bink {
        ui::layout_row_dynamic(ctx, 120.0, 1);
        if ui::group_begin(ctx, "bink_card", ui::WINDOW_BORDER | ui::WINDOW_NO_SCROLLBAR) {
            ui::layout_row_dynamic(ctx, 20.0, 1);
            let warn = if ip_bink_error.len > 0 { ui::rgb_hex("#EF4444") } else { ui::rgb_hex("#F59E0B") };
            ui::layout_row_begin(ctx, ui::STATIC, 20.0, 2);
            ui::layout_row_push(ctx, 18.0);
            ui::label_colored(ctx, icons::TRIANGLE_ALERT, ui::TEXT_LEFT, warn);
            ui::layout_row_push(ctx, dw - 80.0);
            ui::style_push_font(ctx, theme::fonts.bold);
            ui::label_colored(ctx, if ip_bink_error.len > 0 { ip_bink_error[..] } else { "RAD Video Tools (Bink 2) not found" }, ui::TEXT_LEFT, warn);
            ui::style_pop_font(ctx);
            ui::layout_row_end(ctx);
            ui::layout_row_dynamic(ctx, 20.0, 1);
            ui::style_push_font(ctx, theme::fonts.small);
            subtle(ctx, "Required for .bk2 / .bik video preview (cannot be bundled for licensing reasons).");
            ui::style_pop_font(ctx);
            ui::layout_row_begin(ctx, ui::STATIC, 26.0, 3);
            ui::layout_row_push(ctx, button_w("Download RAD Video Tools"));
            if ui::button_label(ctx, "Download RAD Video Tools") && !open_url(stores::RAD_VIDEO_DOWNLOAD_URL) {
                ip_bink_error.clear();
                ip_bink_error.append("Could not open browser.");
            }
            ui::layout_row_push(ctx, button_w("Locate radvideo64.exe..."));
            if ui::button_label(ctx, "Locate radvideo64.exe...") { ip_locate_requested = true; }
            ui::layout_row_push(ctx, button_w("Rescan"));
            if ui::button_label(ctx, "Rescan") { ip_rad_video = stores::find_rad_video(); ip_rad_checked = true; }
            ui::layout_row_end(ctx);
            ui::group_end(ctx);
        }
    } else if ip_rad_checked {
        let ok = ui::rgb_hex("#22C55E");
        ui::layout_row_begin(ctx, ui::STATIC, 20.0, 2);
        ui::layout_row_push(ctx, 18.0);
        ui::label_colored(ctx, icons::CHECK, ui::TEXT_LEFT, ok);
        ui::layout_row_push(ctx, dw - 80.0);
        ui::label_colored(ctx, str("Found: ", ip_rad_video), ui::TEXT_LEFT, ok);
        ui::layout_row_end(ctx);
    }
    ui::layout_row_dynamic(ctx, 8.0, 1);
    ui::spacing(ctx, 1);
    if ip_first_launch {
        let labels = ["Later", "Select Folder Only", "Select Folder & Scan"];
        let b = right_buttons(ctx, dw, "", labels);
        if b == 2 || enter() { prompt_answer(ctx, PROMPT_SELECT_FOLDER_AND_SCAN); }
        else if b == 1 { prompt_answer(ctx, PROMPT_SELECT_FOLDER_ONLY); }
        else if b == 0 || escape() { prompt_answer(ctx, PROMPT_LATER); }
    } else {
        let labels = ["Later", "Build Index Now"];
        let b = right_buttons(ctx, dw, "", labels);
        if b == 1 || enter() { prompt_answer(ctx, PROMPT_BUILD_INDEX_NOW); }
        else if b == 0 || escape() { prompt_answer(ctx, PROMPT_LATER); }
    }
    end(ctx);
}
