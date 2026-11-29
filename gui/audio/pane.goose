// The audio preview pane (MainWindow.axaml's AudioPreviewPane, audio
// mode): title bar, waveform, seek bar, transport, Auto-Start/Auto-Play,
// volume, the archive's tracks and an info line.

import std;
import ui;
import gui.gate;
import gui.theme;
import gui.icons;
import gui.audio.text;
import gui.audio.rows;
import gui.audio.waveform;
import gui.audio.player;
namespace audioplay;

let PANE_BAR_H: f32 = 30.0;
let INFO_H: f32 = 22.0;

// What the pane's buttons asked for this frame, for the owner to act on:
// the favorite dialog and the WAV save prompt are not the pane's own.
var want_favorite = false;
var want_export = false;

// MainWindow._audioPaneActive: W/S and the arrows step the pane's tracks.
// A click in the pane or Right/D sets it; a click in one of the page's
// lists, Left/A, closing the pane or a video in it clears it
// (gui/main_keys.goose). A click in the tree or the Audio groups leaves it
// alone, as in the C#.
var pane_active = false;
// The keyboard focus is in the pane (the C# e.Source inside it): set with
// pane_active, lost to a click anywhere else.
var pane_focus = false;
// The track to scroll into view on the next draw, or -1.
var track_scroll_to: i64 = -1;

fn pane_has_keys() -> bool { pane_active && open }
fn pane_has_focus() -> bool { pane_focus && open }

// SetAudioPaneActive(true, focusControl: true): the focus into the track
// list, the first track selected when none is, the selected one in view.
fn activate_pane() {
    pane_active = open;
    pane_focus = open;
    guard pane_active else { return; }
    if !has_track() && tracks.len > 0 { select_track(0); }
    track_scroll_to = selected;
}

fn draw_pane(ctx: ui::Context, w: f32, h: f32) {
    want_favorite = false;
    want_export = false;
    let gap: f32 = 4.0;
    // AudioPreviewPane's PointerPressed (tunnel): any press in the pane gives
    // it the keys; a press anywhere else takes the focus out of it.
    let area = ui::window_get_content_region(ctx);
    if pressed_in(ctx, area) {
        pane_active = true;
        pane_focus = true;
    } else if gate::went_down(ctx, ui::BUTTON_LEFT) || gate::went_down(ctx, ui::BUTTON_RIGHT) {
        pane_focus = false;
    }
    title_bar(ctx, w);
    // AudioPreviewFocusBar, over the title strip.
    if pane_active { focus_bar(ctx, area); }

    let ratio, ended = waveform(ctx, bins_of_selected(), progress_ratio(), 64.0);
    if ratio >= 0.0 && duration > 0.0 {
        if ended { seek(ratio * duration); } else { preview_scrub(ratio * duration); }
    }

    var t: u8[>..] = [];
    time_text(t, position);
    t.append(" / ");
    time_text(t, duration);
    // The C#'s 78 px column held Cascadia Mono; this mono runs wider, so the column grows to fit.
    let time_w = max(78.0, ui::text_width(mono(ctx), t) + 6.0);
    ui::layout_row_begin(ctx, ui::STATIC, 22.0, 3);
    ui::layout_row_push(ctx, 28.0);
    fitted_label(ctx, icons::FILE_AUDIO, theme::pal.subtle, false);
    ui::layout_row_push(ctx, max(10.0, w - 28.0 - time_w - 3.0 * gap));
    let r2, ended2 = seek_bar(ctx, progress_ratio(), duration > 0.0, theme::pal.border);
    if r2 >= 0.0 && duration > 0.0 {
        if ended2 { seek(r2 * duration); } else { preview_scrub(r2 * duration); }
    }
    ui::layout_row_push(ctx, time_w);
    fitted_label_in(ctx, mono(ctx), t, theme::pal.subtle, true);
    ui::layout_row_end(ctx);

    ui::layout_row_static(ctx, 24.0, 80, 3);
    if ui::button_label(ctx, str(icons::PLAY, "  Play")) { play(); }
    let pausable = playing;
    if !pausable { theme::disable_begin(ctx); }
    if ui::button_label(ctx, str(icons::PAUSE, "  Pause")) { pause(); }
    if !pausable { theme::disable_end(ctx); }
    let stoppable = can_stop();
    if !stoppable { theme::disable_begin(ctx); }
    if ui::button_label(ctx, str(icons::SQUARE, "  Stop")) { stop_from_user(); }
    if !stoppable { theme::disable_end(ctx); }

    ui::layout_row_static(ctx, 22.0, 100, 2);
    if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, "Automatically start playing when selecting an audio archive"); }
    ui::checkbox_label(ctx, "Auto-Start", auto_start);
    if ui::widget_is_hovered(ctx) {
        ui::tooltip(ctx, "Automatically play the next track in this audio archive when the current track finishes");
    }
    ui::checkbox_label(ctx, "Auto-Play", auto_play);

    ui::layout_row_begin(ctx, ui::STATIC, 22.0, 3);
    ui::layout_row_push(ctx, 28.0);
    let silent = muted || volume_percent < 0.5;
    if icon_button(ctx, if silent { icons::VOLUME_X } else { icons::VOLUME_2 }, theme::pal.text, "Mute / Unmute") {
        toggle_mute();
    }
    ui::layout_row_push(ctx, max(10.0, w - 28.0 - 78.0 - 3.0 * gap));
    var v = volume_percent;
    if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, "Volume"); }
    if ui::slider_float(ctx, 0.0, v, 100.0, 1.0) { set_volume_percent(v); }
    ui::layout_row_push(ctx, 78.0);
    var vt: u8[>..] = [];
    volume_text(vt);
    fitted_label_in(ctx, mono(ctx), vt, theme::pal.subtle, true);
    ui::layout_row_end(ctx);

    let used = PANE_BAR_H + 64.0 + 22.0 + 24.0 + 22.0 + 22.0 + 6.0 * gap;
    let list_h = max(40.0, h - used - INFO_H - 2.0 * gap);
    track_list(ctx, list_h);
    info_bar(ctx);
}

fn bins_of_selected() -> const Bin[:] {
    if !has_track() { return bins[0..0]; }
    let t = tracks[selected];
    return bins[t.bin_at..t.bin_at + t.bin_count];
}

fn title_bar(ctx: ui::Context, w: f32) {
    ui::layout_space_begin(ctx, ui::STATIC, PANE_BAR_H, 4);
    let b = ui::layout_space_bounds(ctx);
    strip(ctx, b);
    let bw: f32 = 28.0;
    ui::layout_space_push(ctx, ui::rect(0.0, 0.0, max(10.0, b.w - 3.0 * bw - 8.0), PANE_BAR_H));
    fitted_label_in(ctx, bold(ctx), title, theme::pal.text, false);
    ui::layout_space_push(ctx, ui::rect(b.w - 3.0 * bw, 1.0, bw, PANE_BAR_H - 2.0));
    var tip: u8[>..] = [];
    if is_favorite { format(tip, "Favorite: ", favorite_label, " (click to edit)"); } else { tip.append("Add to Favorites"); }
    if icon_button(ctx, icons::STAR, color_of(AMBER, if is_favorite { 255 } else { 150 }), tip) { want_favorite = true; }
    ui::layout_space_push(ctx, ui::rect(b.w - 2.0 * bw, 1.0, bw, PANE_BAR_H - 2.0));
    if icon_button(ctx, icons::DOWNLOAD, theme::pal.text, "Export selected track as WAV") { want_export = has_track(); }
    ui::layout_space_push(ctx, ui::rect(b.w - bw, 1.0, bw, PANE_BAR_H - 2.0));
    if icon_button(ctx, icons::X, theme::pal.text, "Close preview") { close(); }
    ui::layout_space_end(ctx);
}

fn track_list(ctx: ui::Context, h: f32) {
    ui::layout_row_dynamic(ctx, h, 1);
    if track_scroll_to >= 0 {
        scroll_into_view(ctx, "audio-track-list", h, track_scroll_to);
        track_scroll_to = -1;
    }
    let view, open_view = ui::list_view_begin(ctx, "audio-track-list", 0, ROW_H as i64, tracks.len);
    if open_view {
        for i in view.begin..view.end {
            let state, r = row(ctx);
            let t = tracks[i];
            paint_row(ctx, state, r, i == selected, 0, false);
            cell(ctx, r, r.x, 30.0, icons::FILE_AUDIO, theme::pal.file_glyph, false);
            var s: u8[>..] = [];
            track_display(s, t);
            cell_in(ctx, mono(ctx), r, r.x + 20.0, r.w - 20.0, s, theme::pal.text, false);
            let k = hit(ctx, state, r);
            if k.clicked { select_track(i); }
            if k.double { play(); }
        }
        ui::list_view_end(ctx);
    }
}

var spinner: f32 = 0.0;

fn info_bar(ctx: ui::Context) {
    ui::layout_row_dynamic(ctx, INFO_H, 1);
    let state, r = ui::widget(ctx);
    guard state != ui::WIDGET_INVALID else { return; }
    strip(ctx, r);
    cell_in(ctx, small(ctx), r, r.x + 2.0, r.w - (if loading { 70.0 } else { 0.0 }), info, theme::pal.subtle, false);
    if loading {
        // IsIndeterminate: a short block sliding along a 60 px track.
        spinner = (spinner + 0.02) % 1.0;
        let tx = r.x + r.w - 66.0;
        let ty = r.y + r.h * 0.5 - 2.0;
        ui::fill_rect(ctx, ui::rect(tx, ty, 60.0, 4.0), 2.0, theme::pal.border);
        ui::fill_rect(ctx, ui::rect(tx + spinner * 40.0, ty, 20.0, 4.0), 2.0, theme::pal.accent);
    }
}
