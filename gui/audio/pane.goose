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
import gui.audio.widgets;
import gui.audio.waveform;
import gui.audio.player;
namespace audioplay;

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

// AudioPreviewPane over its whole group, at the C#'s pixels: the 2 px focus
// bar, the title strip (Padding 8,6 around 28 px tool buttons), then in
// Margin 8,8,8,6 with spacing 6 the 64 px waveform, the seek row, the
// transport, the check boxes and the volume row, the track list under a
// 1 px edge, and the info strip along the bottom.
fn draw_pane(ctx: ui::Context, w: f32, h: f32) {
    want_favorite = false;
    want_export = false;
    let area = ui::window_get_content_region(ctx);
    // AudioPreviewPane's PointerPressed (tunnel): any press in the pane gives
    // it the keys; a press anywhere else takes the focus out of it.
    if pressed_in(ctx, area) {
        pane_active = true;
        pane_focus = true;
    } else if gate::went_down(ctx, ui::BUTTON_LEFT) || gate::went_down(ctx, ui::BUTTON_RIGHT) {
        pane_focus = false;
    }
    flat_begin(ctx);
    let o = space_begin(ctx, area.h);
    // AudioPreviewFocusBar.
    if pane_active { focus_bar(ctx, o); }
    title_bar(ctx, o, ui::rect(o.x, o.y + 2.0, o.w, 41.0));

    let x = o.x + 8.0;
    let cw = o.w - 16.0;
    put(ctx, o, ui::rect(x, o.y + 51.0, cw, 64.0));
    let ratio, ended = waveform_here(ctx, bins_of_selected(), progress_ratio());
    if ratio >= 0.0 && duration > 0.0 {
        if ended { seek(ratio * duration); } else { preview_scrub(ratio * duration); }
    }

    // Grid 28,*,78: the file glyph, the seek bar (Margin 6,0), the time. The
    // time column grows when this mono runs wider than the C#'s.
    let seek_row = ui::rect(x, o.y + 121.0, cw, 24.0);
    icon_at(ctx, x, 28.0, seek_row, icons::FILE_AUDIO, theme::pal.subtle);
    var t: u8[>..] = [];
    time_text(t, position);
    t.append(" / ");
    time_text(t, duration);
    let mf = mono(ctx);
    let tw = ceil(ui::text_width(mf, t));
    put(ctx, o, ui::rect(x + 34.0, seek_row.y, cw - 28.0 - max(78.0, tw) - 12.0, 24.0));
    let r2, ended2 = seek_bar(ctx, progress_ratio(), duration > 0.0, theme::pal.border);
    if r2 >= 0.0 && duration > 0.0 {
        if ended2 { seek(r2 * duration); } else { preview_scrub(r2 * duration); }
    }
    text_at(ctx, mf, x + cw - tw, centred_top(seek_row.y, seek_row.h, mf), t, theme::pal.subtle);

    // Play, Pause, Stop: compact, spacing 4.
    var bx = x;
    let by = o.y + 153.0;
    let pw = glyph_button_width(ctx, "Play");
    if glyph_button(ctx, o, ui::rect(bx, by, pw, 26.0), theme::pal.surface, icons::PLAY, "Play", true) { play(); }
    bx += pw + 4.0;
    let uw = glyph_button_width(ctx, "Pause");
    if glyph_button(ctx, o, ui::rect(bx, by, uw, 26.0), theme::pal.surface, icons::PAUSE, "Pause", playing) { pause(); }
    bx += uw + 4.0;
    if glyph_button(ctx, o, ui::rect(bx, by, glyph_button_width(ctx, "Stop"), 26.0), theme::pal.surface, icons::SQUARE, "Stop", can_stop()) {
        stop_from_user();
    }

    // The check boxes, spacing 12.
    let cy = o.y + 185.0;
    checkbox_at(ctx, o, x, cy, theme::pal.surface, "Auto-Start", auto_start, "Automatically start playing when selecting an audio archive");
    checkbox_at(ctx, o, x + checkbox_width(ctx, "Auto-Start") + 12.0, cy, theme::pal.surface, "Auto-Play", auto_play,
                "Automatically play the next track in this audio archive when the current track finishes");

    // Grid 28,*,78: the mute button (Padding 4), the slider (Margin 6,0), the level.
    let vol = ui::rect(x, o.y + 215.0, cw, 50.0);
    let silent = muted || volume_percent < 0.5;
    let mw = 4.0 + ICON_W + 4.0;
    if tool_button(ctx, o, ui::rect(x + round_even((28.0 - mw) * 0.5), vol.y + 11.0, mw, 28.0), theme::pal.surface,
                   if silent { icons::VOLUME_X } else { icons::VOLUME_2 }, theme::pal.text, "Mute / Unmute") {
        toggle_mute();
    }
    var v = volume_percent;
    if slider_at(ctx, o, ui::rect(x + 34.0, vol.y, cw - 28.0 - 78.0 - 12.0, vol.h), theme::pal.surface, 0.0, v, 100.0, "Volume") { set_volume_percent(v); }
    var vt: u8[>..] = [];
    volume_text(vt);
    text_at(ctx, mf, x + cw - ui::text_width(mf, vt), centred_top(vol.y, vol.h, mf), vt, theme::pal.subtle);

    // The track list under its top edge, the info strip at the bottom.
    let info_y = o.y + o.h - 23.0;
    hline(ctx, o.x, o.y + 271.0, o.w);
    track_list(ctx, o, ui::rect(o.x, o.y + 272.0, o.w, max(0.0, info_y - o.y - 272.0)));
    info_bar(ctx, ui::rect(o.x, info_y, o.w, 23.0));
    ui::layout_space_end(ctx);
    flat_end(ctx);
}

fn bins_of_selected() -> const Bin[:] {
    if !has_track() { return bins[0..0]; }
    let t = tracks[selected];
    return bins[t.bin_at..t.bin_at + t.bin_count];
}

// The title strip: the SemiBold title, and the star, WAV export and close
// tool buttons on the right with spacing 2.
fn title_bar(ctx: ui::Context, o: ui::Rect, r: ui::Rect) {
    strip(ctx, r);
    let by = r.y + 6.0;
    let close_x = r.x + r.w - 8.0 - TOOL_W;
    let export_x = close_x - 2.0 - TOOL_W;
    let star_x = export_x - 2.0 - TOOL_W;
    let font = bold(ctx);
    var s: u8[>..] = [];
    fit(s, font, title, star_x - 8.0 - (r.x + 8.0));
    text_at(ctx, font, r.x + 8.0, centred_top(by, 28.0, font), s, theme::pal.text);
    var tip: u8[>..] = [];
    if is_favorite { format(tip, "Favorite: ", favorite_label, " (click to edit)"); } else { tip.append("Add to Favorites"); }
    if tool_button(ctx, o, ui::rect(star_x, by, TOOL_W, 28.0), theme::pal.chrome, icons::STAR, color_of(AMBER, if is_favorite { 255 } else { 150 }), tip) {
        want_favorite = true;
    }
    if tool_button(ctx, o, ui::rect(export_x, by, TOOL_W, 28.0), theme::pal.chrome, icons::DOWNLOAD, theme::pal.text, "Export selected track as WAV") {
        want_export = has_track();
    }
    if tool_button(ctx, o, ui::rect(close_x, by, TOOL_W, 28.0), theme::pal.chrome, icons::X, theme::pal.text, "Close preview") { close(); }
}

// AudioPreviewTrackList: each track's glyph and its mono line (StackPanel
// spacing 8, Margin 4,2, in a ListBoxItem padded 4,2).
fn track_list(ctx: ui::Context, o: ui::Rect, r: ui::Rect) {
    if track_scroll_to >= 0 {
        scroll_into_view(ctx, "audio-track-list", r.h, track_scroll_to);
        track_scroll_to = -1;
    }
    put(ctx, o, r);
    let view, open_view = list_begin_rows(ctx, "audio-track-list", r, tracks.len, TRACK_ROW_H);
    if open_view {
        for i in view.begin..view.end {
            ui::layout_row_dynamic(ctx, TRACK_ROW_H, 1);
            let state, rr = ui::widget(ctx);
            if state == ui::WIDGET_INVALID { continue; }
            let t = tracks[i];
            paint_row(ctx, state, rr, i == selected, 0, false);
            icon_at(ctx, rr.x + 8.0, ICON_W, rr, icons::FILE_AUDIO, theme::pal.file_glyph);
            var s: u8[>..] = [];
            track_display(s, t);
            let mf = mono(ctx);
            text_at(ctx, mf, rr.x + 8.0 + ICON_W + 8.0, centred_top(rr.y, rr.h, mf), s, theme::pal.text);
            let k = hit(ctx, state, rr);
            if k.clicked { select_track(i); }
            if k.double { play(); }
        }
        ui::list_view_end(ctx);
    }
}

var spinner: f32 = 0.0;

// The info strip: its top edge, chrome, Padding 8,4, the 11 px info and
// while loading a 60 px indeterminate bar (Margin 8,0,0,0).
fn info_bar(ctx: ui::Context, r: ui::Rect) {
    hline(ctx, r.x, r.y, r.w);
    let c = ui::rect(r.x, r.y + 1.0, r.w, r.h - 1.0);
    ui::fill_rect(ctx, c, 0.0, theme::pal.chrome);
    let sf = small(ctx);
    let bar_w: f32 = if loading { 68.0 } else { 0.0 };
    var s: u8[>..] = [];
    fit(s, sf, info, c.w - 16.0 - bar_w);
    text_at(ctx, sf, c.x + 8.0, centred_top(c.y + 4.0, c.h - 8.0, sf), s, theme::pal.subtle);
    if loading {
        // IsIndeterminate: a short block sliding along a 60 px track.
        spinner = (spinner + 0.02) % 1.0;
        let tx = c.x + c.w - 8.0 - 60.0;
        let ty = c.y + round_even((c.h - 4.0) * 0.5);
        ui::fill_rect(ctx, ui::rect(tx, ty, 60.0, 4.0), 2.0, over(theme::pal.chrome, 51));
        ui::fill_rect(ctx, ui::rect(tx + spinner * 40.0, ty, 20.0, 4.0), 2.0, theme::sys_accent(255));
    }
}
