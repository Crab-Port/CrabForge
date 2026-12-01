// The preview pane for a video row (AudioPreviewPane in video mode, with
// AudioPreviewViewModel.LoadVideoMetaAsync): the .bk2's header read by a
// worker, a Play Video button that opens the viewer, and which decoder
// plays it. Audio rows are gui/audio's pane.

import std;
import ui;
import core.carve.carver;
import core.carve.resource;
import core.carve.kind;
import core.index.game_index;
import core.video.bk2;
import core.netfmt;
import gui.theme;
import gui.icons;
import gui.game;
import gui.dialog;
import gui.audio.rows;
import gui.audio.player;
import gui.audio.pane;
import gui.stores.settings_stores;
import gui.viewer.logic;
import gui.viewer.tools;
namespace viewer;

var vp_row: i64 = -1;
var vp_closed: i64 = -1;            // the row whose pane was closed with its X
var vp_gen: i64 = 0;
var vp_loading = false;
var vp_meta: u8[>..];
var vp_info: u8[>..];
var vp_worker: i64 = -1;
var vp_picking = false;
var vp_text = TextView { id: "video-pane-meta" };

struct MetaJob { gen: i64, path: u8[], entry: index::Entry, streams: carve::ZStream[] }
struct MetaDone { gen: i64, text: u8[], summary: u8[] }

thread_fn video_meta_worker(job: MetaJob) {
    var data: u8[>..] = [];
    var text: u8[>..] = [];
    var summary: u8[>..] = [];
    var table: carve::ZStream[>..] = [];
    table.append(job.streams);
    if !carve::read_all(job.path, index::to_carved(job.entry), table, data) {
        text.append("Failed: the entry could not be read");
    } else {
        let v, ok = video::parse_bk2(data, data.len as u64);
        let tracks = video::read_audio_track_ids(data);
        if ok {
            format(text, "Format       Bink 2 video\nResolution   ", v.width, " x ", v.height, "\nFrames       ");
            index::format_n0(text, v.frames);
            text.append("\nFrame rate   ");
            netfmt::optional(text, video::fps(v), 2);
            text.append(" fps\nDuration     ");
            netfmt::fixed(text, video::seconds(v), 1);
            text.append(" s\nSize         ");
            format_size(text, data.len as u64);
            if tracks.len > 0 {
                format(text, "\nAudio tracks ", tracks.len, " (IDs: ");
                for t, i in tracks { if i > 0 { text.append(", "); } format(text, t); }
                text.push(')');
            }
            format(summary, v.width, "x", v.height, " \xc2\xb7 ");
            netfmt::fixed(summary, video::seconds(v), 1);
            summary.append(" s \xc2\xb7 ");
            format_size(summary, data.len as u64);
        } else {
            text.append("Bink 2 video (header not recognised)");
            format_size(summary, data.len as u64);
        }
    }
    qput(MetaDone { gen: job.gen, text: copy(text), summary: copy(summary) });
}

// Whether the Explorer should give `row` the preview column: a video row
// whose pane was not closed (ShowAudioPreviewPane for IsVideoMode).
fn wants_video_pane(row: i64) -> bool {
    guard row >= 0 && row < game::ix.entries.len else { return false; }
    return game::ix.entries[row].kind == carve::Kind.Video && row != vp_closed;
}

fn load_video_meta(row: i64) {
    vp_row = row;
    vp_gen++;
    vp_loading = true;
    vp_meta.clear();
    vp_meta.append("Reading video metadata...");
    reset_text(vp_text);
    let e = game::ix.entries[row];
    vp_info.clear();
    format_size(vp_info, e.size);
    var path: u8[>..] = [];
    game::archive_file(e, path);
    var je = e;
    je.first_stream = 0;
    let id = thread_spawn(video_meta_worker, MetaJob { gen: vp_gen, path: copy(path), entry: je,
                                                       streams: index::streams_of(game::ix, e) });
    if vp_worker >= 0 { thread_wait(vp_worker); }
    vp_worker = id;
}

fn poll_video_meta() {
    loop {
        let d, got = qpoll<MetaDone>();
        if !got { break; }
        if d.gen != vp_gen { continue; }
        vp_loading = false;
        vp_meta.clear();
        vp_meta.append(d.text);
        vp_info.clear();
        vp_info.append(d.summary);
        reset_text(vp_text);
    }
    if vp_picking {
        var picked: u8[>..] = [];
        let r = dialog::poll(picked);
        if r != 0 { vp_picking = false; }
        if r > 0 { stores::set_rad_video_path(picked); }
    }
}

// The pane for video `row`, `w` by `h`, in the caller's current layout.
fn video_pane(ctx: ui::Context, row: i64, w: f32, h: f32) {
    guard wants_video_pane(row) else { return; }
    if row != vp_row { load_video_meta(row); }
    poll_video_meta();
    let e = game::ix.entries[row];
    let bar_h: f32 = 30.0;
    ui::layout_space_begin(ctx, ui::STATIC, bar_h, 2);
    let b = ui::layout_space_bounds(ctx);
    audioplay::strip(ctx, b);
    ui::layout_space_push(ctx, ui::rect(0.0, 0.0, max(10.0, b.w - 36.0), bar_h));
    ui::style_push_font(ctx, theme::fonts.bold);
    audioplay::fitted_label(ctx, index::display(game::ix, e), theme::pal.text, false);
    ui::style_pop_font(ctx);
    ui::layout_space_push(ctx, ui::rect(b.w - 28.0, 1.0, 28.0, bar_h - 2.0));
    if audioplay::icon_button(ctx, icons::X, theme::pal.text, "Close preview") { vp_closed = row; }
    ui::layout_space_end(ctx);

    ui::layout_row_dynamic(ctx, 30.0, 1);
    let s0 = ui::style(ctx);
    var s = s0;
    s.button.normal = ui::style_item_color(theme::pal.accent);
    s.button.hover = ui::style_item_color(ui::rgb_factor(theme::pal.accent, 0.85));
    s.button.text_normal = ui::rgb(255, 255, 255);
    s.button.text_hover = ui::rgb(255, 255, 255);
    ui::push_style(ctx, s);
    let play = ui::button_label(ctx, str(icons::PLAY, "  Play Video"));
    ui::pop_style(ctx);
    if play { open(row); }
    ui::layout_row_dynamic(ctx, 18.0, 1);
    ui::style_push_font(ctx, theme::fonts.small);
    ui::label_colored(ctx, "Double-click, Enter or Space to play", ui::TEXT_CENTERED, theme::pal.subtle);
    ui::style_pop_font(ctx);

    let bottom_h: f32 = 20.0 + 26.0 + 22.0 + 16.0;
    let meta_h = max(40.0, h - bar_h - 30.0 - 18.0 - bottom_h - 16.0);
    text_box(ctx, vp_text, vp_meta, w, meta_h, 10.0, 6.0, theme::pal.surface);

    let rad = rad_path();
    var status: u8[>..] = [];
    if rad.len > 0 {
        status.append("Decoder: ");
        var cut = 0;
        for c, i in rad { if c == '/' || c == '\\' { cut = i + 1; } }
        status.append(rad[cut..]);
    } else {
        status.append("Decoder: Not Set");
    }
    let tip = if rad.len > 0 { rad[..] } else { "Click 'Set radvideo64.exe...' to choose the Bink 2 decoder." };
    ui::layout_row_dynamic(ctx, 20.0, 1);
    if ui::widget_is_hovered(ctx) { theme::show_tip(ctx, tip); }
    audioplay::fitted_label_in(ctx, theme::fonts.small, status, theme::pal.subtle, false);
    ui::layout_row_dynamic(ctx, 26.0, 1);
    if ui::widget_is_hovered(ctx) { theme::show_tip(ctx, tip); }
    if ui::button_label(ctx, "Set radvideo64.exe...") && !vp_picking {
        vp_picking = dialog::open_file("", "radvideo64.exe", "exe");
    }

    ui::layout_row_dynamic(ctx, 22.0, 1);
    let state, r = ui::widget(ctx);
    if state != ui::WIDGET_INVALID {
        audioplay::strip(ctx, r);
        audioplay::cell_in(ctx, theme::fonts.small, r, r.x + 2.0, r.w - (if vp_loading { 70.0 } else { 0.0 }), vp_info,
                           theme::pal.subtle, false);
        if vp_loading {
            spinner = (spinner + 0.012) % 1.0;
            let tx = r.x + r.w - 66.0;
            let ty = r.y + r.h * 0.5 - 2.0;
            ui::fill_rect(ctx, ui::rect(tx, ty, 60.0, 4.0), 2.0, theme::pal.border);
            ui::fill_rect(ctx, ui::rect(tx + spinner * 40.0, ty, 20.0, 4.0), 2.0, theme::pal.accent);
        }
    }
}

var pane_row: i64 = -1;

fn is_audio_row(row: i64) -> bool { row >= 0 && row < game::ix.entries.len && game::ix.entries[row].kind == carve::Kind.Audio }

// Whether the Explorer's selected `row` gets the preview column
// (ShowAudioPreviewPane): an audio or video row whose pane is open, or
// newly selected.
fn wants_pane(row: i64) -> bool {
    if is_audio_row(row) { return row != pane_row || audioplay::is_open(); }
    return wants_video_pane(row);
}

// The preview pane for the Explorer's selected row, `w` by `h`: gui/audio's
// pane for an audio row (loaded when the selection changes, as
// AudioPreviewViewModel.LoadRow was), the video pane for a video row.
fn preview(ctx: ui::Context, row: i64, w: f32, h: f32) {
    guard row >= 0 && row < game::ix.entries.len else { return; }
    if row != pane_row {
        pane_row = row;
        vp_closed = -1;
        if is_audio_row(row) { audioplay::open_entry(game::ix.entries[row]); }
    }
    if is_audio_row(row) {
        if audioplay::is_open() { audioplay::draw_pane(ctx, w, h); }
        return;
    }
    video_pane(ctx, row, w, h);
}
