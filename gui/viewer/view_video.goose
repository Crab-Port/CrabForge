// Bink 2 playback in the viewer (PreviewViewModel's video half): RAD Video
// Tools' radvideo64.exe converts the video to numbered JPEG frames and a
// WAV in a temp folder while it plays; the viewer shows the frame the
// clock (the sound's position when there is sound) has reached. On Linux
// radvideo64.exe runs under Wine. Frames are decoded by a worker.

import std;
import os;
import audio;
import gfx;
import ui;
import gui.gate;
import core.platform;
import core.fsutil;
import core.video.bk2;
import gui.theme;
import gui.icons;
import gui.game;
import gui.audio.player;
import gui.stores.settings_stores;
import gui.viewer.logic;
import gui.viewer.jpeg;
import gui.viewer.view_audio;
import gui.viewer.tools;
namespace viewer;

let VS_IDLE = 0;
let VS_PREPARING = 1;       // the .bk2 written and its sound decoded, by a worker
let VS_BUFFERING = 2;       // radvideo64 writing frames; waiting for enough of them
let VS_PLAYING = 3;

var vs = VS_IDLE;
var video_playing = false;
var video_position = 0.0;
var video_duration = 1.0;
var video_fps = 30.0;
var video_total = 0;
var video_work: u8[>..];
var video_bk2: u8[>..];
var video_digits = 0;
var video_base = 0;
var video_decoder: i64 = -1;
var video_decoder_done = true;
var video_has_sound = false;
var video_start = 0.0;              // seconds the current run started at
var video_clock = 0.0;              // gfx::time() when it started
var buffer_since = 0.0;
var autoplay_at = -1.0;
var video_gen: i64 = 0;
var frame_tex = gfx::Texture { 0 };
var frame_w: i64 = 0;
var frame_h: i64 = 0;
var frame_shown: i64 = -1;
var frame_wanted: i64 = -1;
var frame_busy = false;
var frame_worker: i64 = -1;
var scrubbing_video = false;
var video_prep_worker: i64 = -1;

struct PrepJob { gen: i64, bk2: u8[], work: u8[], data: u8[], track: i64, rad: u8[], wine: bool }
struct PrepDone { gen: i64, error: u8[], channels: i64, rate: i64, pcm: i16[] }
struct FrameJob { gen: i64, index: i64, path: u8[], quit: bool }
struct FrameDone { gen: i64, index: i64, width: u32, height: u32, rgba: u8[] }

// The command that runs radvideo64.exe with `args`: itself on Windows,
// through wine elsewhere, its paths given as Wine's Z: drive.
fn rad_command(out: (const u8[:])[>..]&, rad: const u8[:], wine: bool, conv_in: const u8[:], conv_out: const u8[:],
               flags: const u8[:][:]) {
    if wine { out.push("wine"); }
    out.push(rad);
    out.push("BinkConv");
    out.push(conv_in);
    out.push(conv_out);
    for f in flags { out.push(f); }
}

fn wine_path(out: u8[>..]&, path: const u8[:], wine: bool) {
    if !wine { out.append(path); return; }
    out.append("Z:");
    for c in path { out.push(if c == '/' { '\\' } else { c }); }
}

thread_fn video_prep(job: PrepJob) {
    var err: u8[>..] = [];
    let info, has = platform::stat(job.bk2);
    if !has || info.size != job.data.len {
        if !write_file(job.bk2, job.data) { err.append("cannot write the video to the temp folder"); }
    }
    var pcm: i16[>..] = [];
    var channels = 0;
    var rate = 0;
    if err.len == 0 && job.track >= 0 {
        var wav: u8[>..] = [];
        fsutil::join(wav, job.work, "audio.wav");
        var a: u8[>..] = [];
        var b: u8[>..] = [];
        wine_path(a, job.bk2, job.wine);
        wine_path(b, wav, job.wine);
        let track_flag = str("/InputTrack", job.track);
        let flags = ["/NoVideo", track_flag[..], "/O", "/#"];
        var cmd: (const u8[:])[>..] = [];
        rad_command(cmd, job.rad, job.wine, a, b, flags);
        platform::run(cmd);
        var bytes: u8[>..] = [];
        if read_file(wav, bytes) && bytes.len > 44 {
            let c, r, ok = wav_pcm(bytes, pcm);
            if ok { channels = c; rate = r; } else { pcm.clear(); }
        }
    }
    qput(PrepDone { gen: job.gen, error: copy(err), channels: channels, rate: rate, pcm: copy(pcm) });
}

thread_fn frame_decoder() {
    loop {
        let job = qget<FrameJob>();
        if job.quit { break; }
        var bytes: u8[>..] = [];
        var rgba: u8[>..] = [];
        var w: u32 = 0;
        var h: u32 = 0;
        if read_file(job.path, bytes) {
            let ww, hh, ok = decode_jpeg(bytes, rgba);
            if ok { w = ww; h = hh; } else { rgba.clear(); }
        }
        qput(FrameDone { gen: job.gen, index: job.index, width: w, height: h, rgba: copy(rgba) });
    }
}


fn frame_file(out: u8[>..]&, index: i64) { frame_path(out, video_work, index, video_base, video_digits, ".jpg"); }

fn video_clock_text(out: u8[>..]&) {
    format_clock(out, video_position);
    out.append(" / ");
    format_clock(out, video_duration);
}

// The .bk2's header: rate, frames, duration (StartVideoPlaybackAsync's first lines).
fn read_video_header() {
    let v, ok = video::parse_bk2(data, data.len as u64);
    video_fps = if ok && video::fps(v) > 0.0 { video::fps(v) } else { 30.0 };
    video_total = if ok { v.frames } else { 0 };
    video_duration = if ok && video::seconds(v) > 0.0 { video::seconds(v) } else { 1.0 };
}

// The item finished loading as a video: autoplay after a beat, as the C#
// did when radvideo64 is found.
fn video_loaded() {
    read_video_header();
    video_position = 0.0;
    if rad_path().len > 0 && rad_runner_ok() { autoplay_at = gfx::time() + 0.2; }
}

fn ensure_frame_worker() {
    if frame_worker < 0 { frame_worker = thread_spawn(frame_decoder); }
}

fn pause_video() {
    video_playing = false;
    if vs == VS_PLAYING || vs == VS_BUFFERING { vs = VS_IDLE; }
    stop_viewer_audio();
}

fn stop_video() {
    pause_video();
    video_position = 0.0;
}

// PlayVideoAsync: pause when playing, else play from where it was paused.
fn play_video_button() {
    guard is_entry() && data.len > 0 else { return; }
    if video_playing || vs == VS_BUFFERING || vs == VS_PREPARING { pause_video(); return; }
    let rad = rad_path();
    if rad.len == 0 {
        status.clear();
        status.append("radvideo64.exe not found next to CrabForge.");
        return;
    }
    if !rad_runner_ok() {
        status.clear();
        status.append("radvideo64.exe needs Wine on this system, and wine was not found on PATH.");
        return;
    }
    let resume = if video_position > 0.0 && video_position < video_duration - 0.2 { video_position } else { 0.0 };
    start_video(resume);
}

fn random_tag(out: u8[>..]&) { format_uint(out, random_seed() & 0xffffffff, 16, 8, '0'); }

// StartVideoPlaybackAsync: the temp folder and decoder once, then buffering.
fn start_video(start: f64) {
    pause_video();
    video_gen++;
    read_video_header();
    video_start = start;
    if video_work.len == 0 || !is_dir(video_work) {
        var base: u8[>..] = [];
        platform::temp_dir(base);
        var dir: u8[>..] = [];
        fsutil::join(dir, base, "CrabForge");
        make_dir(dir);
        video_bk2.clear();
        var name: u8[>..] = [];
        var stem: u8[>..] = [];
        entry_name(stem);
        safe_file_name(name, stem);
        name.append(".bk2");
        fsutil::join(video_bk2, dir, name);
        var tag: u8[>..] = [];
        random_tag(tag);
        video_work.clear();
        fsutil::join(video_work, dir, str("vidplay_", tag));
        make_dir(video_work);
        video_digits = 0;
        video_base = 0;
        video_has_sound = false;
        let tracks = video::read_audio_track_ids(data);
        var first: i64 = -1;
        for t in tracks { if first < 0 || t < first { first = t; } }
        status.clear();
        status.append(if tracks.len > 0 { "Decoding audio..." } else { "Preparing video..." });
        vs = VS_PREPARING;
        video_prep_worker = thread_spawn(video_prep, PrepJob { gen: video_gen, bk2: copy(video_bk2), work: copy(video_work), data: copy(data),
                                                              track: first, rad: rad_path(), wine: !platform::is_windows() });
        return;
    }
    begin_buffering();
}

fn launch_frame_decoder() {
    let v, ok = video::parse_bk2(data, data.len as u64);
    var a: u8[>..] = [];
    var b: u8[>..] = [];
    var out: u8[>..] = [];
    fsutil::join(out, video_work, "frame.jpg");
    let wine = !platform::is_windows();
    wine_path(a, video_bk2, wine);
    wine_path(b, out, wine);
    let rad = rad_path();
    let scaled = ["/NoAudio", "/Scale1280,720", "/O", "/#"];
    let plain = ["/NoAudio", "/O", "/#"];
    var cmd: (const u8[:])[>..] = [];
    rad_command(cmd, rad, wine, a, b, if ok && v.width > 1280 { scaled[..] } else { plain[..] });
    var log: u8[>..] = [];
    fsutil::join(log, video_work, "radvideo.log");
    video_decoder = platform::spawn(cmd, log);
    video_decoder_done = video_decoder < 0;
}

fn begin_buffering() {
    vs = VS_BUFFERING;
    buffer_since = gfx::time();
    status.clear();
    status.append("Buffering frames...");
}

// The first frame file's number and width, once radvideo64 wrote one.
fn find_frame_numbering() {
    var names: u8[>..] = [];
    guard list_dir(video_work, names) else { return; }
    each_split(names, '\n') {
        if video_digits == 0 && starts_with(it, "frame") && ends_with(it, ".jpg") {
            let num = it[5..it.len - 4];
            video_digits = max(1, num.len);
            let v, ok = parse_int(num);
            video_base = if ok { v } else { 0 };
        }
    };
}

fn check_decoder() {
    if video_decoder >= 0 && !video_decoder_done && platform::wait(video_decoder, false) != -1 { video_decoder_done = true; }
}

// The frame at `index` may be shown when it and the next exist (the next
// proves it is complete), or the decoder has finished.
fn frame_ready(index: i64) -> bool {
    var cur: u8[>..] = [];
    var next: u8[>..] = [];
    frame_file(cur, index);
    frame_file(next, index + 1);
    return file_exists(cur) && (video_decoder_done || file_exists(next));
}

fn request_frame(index: i64) {
    if frame_busy || index == frame_shown { return; }
    ensure_frame_worker();
    var path: u8[>..] = [];
    frame_file(path, index);
    qput(FrameJob { gen: video_gen, index: index, path: copy(path), quit: false });
    frame_busy = true;
    frame_wanted = index;
}

fn take_frames() {
    loop {
        let f, got = qpoll<FrameDone>();
        if !got { break; }
        frame_busy = false;
        if f.gen != video_gen || f.width == 0 { continue; }
        let w: i64 = f.width;
        let h: i64 = f.height;
        if frame_tex.id == 0 || w != frame_w || h != frame_h {
            if frame_tex.id != 0 { gfx::release(frame_tex); }
            frame_tex = gfx::texture2d(w, h);
            frame_w = w;
            frame_h = h;
        }
        gfx::update_texture(frame_tex, f.rgba);
        frame_shown = f.index;
    }
}

fn finish_video() {
    stop_viewer_audio();
    video_playing = false;
    vs = VS_IDLE;
    video_position = video_duration;
}

// Once a frame: the prep worker, buffering, the clock and the next frame.
fn tick_video() {
    take_frames();
    check_decoder();
    loop {
        let p, got = qpoll<PrepDone>();
        if !got { break; }
        if video_prep_worker >= 0 { thread_wait(video_prep_worker); video_prep_worker = -1; }
        if p.gen != video_gen || vs != VS_PREPARING { continue; }
        if p.error.len > 0 {
            status.clear();
            format(status, "Playback failed: ", p.error);
            vs = VS_IDLE;
            continue;
        }
        if p.pcm.len > 0 && make_viewer_sound(p.pcm, p.channels, p.rate) {
            v_sound_track = -1;
            video_has_sound = true;
        }
        launch_frame_decoder();
        begin_buffering();
    }
    if autoplay_at > 0.0 && gfx::time() >= autoplay_at {
        autoplay_at = -1.0;
        if shown && mode == MODE_VIDEO && vs == VS_IDLE && !video_playing { play_video_button(); }
    }
    if vs == VS_BUFFERING {
        if video_digits == 0 { find_frame_numbering(); }
        let start_frame = max(0, (video_start * video_fps) as! i64);
        let needed = if video_total > 0 { min(video_total - 1, start_frame + 15) } else { start_frame + 5 };
        var ready = false;
        if video_digits > 0 {
            var p: u8[>..] = [];
            frame_file(p, needed);
            ready = file_exists(p) || video_decoder_done;
        }
        if ready || gfx::time() - buffer_since > 5.0 {
            if video_digits == 0 {
                status.clear();
                status.append("Could not decode video frames.");
                vs = VS_IDLE;
            } else {
                status.clear();
                vs = VS_PLAYING;
                video_playing = true;
                video_clock = gfx::time();
                if video_has_sound && start_viewer_voice(video_start) { } else { stop_viewer_audio(); }
            }
        }
    }
    if vs == VS_PLAYING {
        var elapsed = video_start + (gfx::time() - video_clock);
        let heard = viewer_position();
        if video_has_sound && heard >= 0.0 {
            elapsed = heard;
            video_start = heard;
            video_clock = gfx::time();
        }
        video_position = clamp(elapsed, 0.0, video_duration);
        let idx = max(0, (elapsed * video_fps) as! i64);
        if video_total > 0 && idx >= video_total { finish_video(); return; }
        if idx != frame_shown {
            if frame_ready(idx) {
                request_frame(idx);
            } else if video_decoder_done {
                var cur: u8[>..] = [];
                frame_file(cur, idx);
                if !file_exists(cur) { finish_video(); }
            }
        }
    }
}

// PreviewScrubFrame: the position follows the drag, and the frame there
// shows if it has been decoded.
fn preview_scrub(seconds: f64) {
    video_position = clamp(seconds, 0.0, max(0.0, video_duration));
    guard video_work.len > 0 && video_digits > 0 else { return; }
    var idx = max(0, (video_position * video_fps) as! i64);
    if video_total > 0 { idx = min(video_total - 1, idx); }
    if frame_ready(idx) { request_frame(idx); }
}

fn seek_video(seconds: f64) {
    guard data.len > 0 && rad_path().len > 0 && rad_runner_ok() else { return; }
    start_video(clamp(seconds, 0.0, max(0.0, video_duration - 0.05)));
}

fn delete_tree(dir: const u8[:]) {
    var names: u8[>..] = [];
    if list_dir(dir, names) {
        var p: u8[>..] = [];
        each_split(names, '\n') {
            if it.len > 0 {
                p.clear();
                fsutil::join(p, dir, it);
                delete_file(p);
            }
        };
    }
    delete_dir(dir);
}

// CleanupVideoSession: stop, kill the decoder, drop the temp folder.
fn cleanup_video() {
    stop_video();
    video_gen++;
    autoplay_at = -1.0;
    if video_decoder >= 0 && !video_decoder_done {
        platform::kill(video_decoder);
        platform::wait(video_decoder, true);
    }
    video_decoder = -1;
    video_decoder_done = true;
    video_digits = 0;
    video_has_sound = false;
    frame_shown = -1;
    frame_busy = false;
    if frame_tex.id != 0 { gfx::release(frame_tex); }
    frame_tex = gfx::Texture { 0 };
    if video_work.len > 0 { delete_tree(video_work); }
    video_work.clear();
    if frame_worker >= 0 {
        qput(FrameJob { gen: 0, index: 0, path: [], quit: true });
        thread_wait(frame_worker);
        frame_worker = -1;
        loop { let f, got = qpoll<FrameDone>(); if !got { break; } }
    }
    vs = VS_IDLE;
}

fn video_toolbar(ctx: ui::Context, b: Bar&) {
    if bar_tool(ctx, b, 0.0, icons::PLAY, "Play", "", true) { play_video_button(); }
    if bar_tool(ctx, b, 0.0, icons::PAUSE, "Pause", "", video_playing) { pause_video(); }
    if bar_tool(ctx, b, 0.0, icons::SQUARE, "Stop", "", true) { stop_video(); }
    var t: u8[>..] = [];
    if vs != VS_IDLE || video_position > 0.0 || frame_tex.id != 0 { video_clock_text(t); }
    // VideoTimeText (Margin 8,0,0,0) keeps its place in the StackPanel while empty.
    bar_text(ctx, b, 8.0, t, 0.0, 0.0);
}

fn video_view(ctx: ui::Context, w: f32, h: f32) {
    if frame_tex.id == 0 {
        text_box(ctx, text_view, body, w, h, 16.0, 12.0, theme::pal.surface);
        return;
    }
    // Padding 14,6 round the seek track's 12 px with its Padding 0,8.
    let bar_h: f32 = 40.0;
    ui::layout_row_dynamic(ctx, h - bar_h, 1);
    let state, r = ui::widget(ctx);
    if state != ui::WIDGET_INVALID {
        ui::fill_rect(ctx, r, 0.0, theme::pal.viewport);
        let s = min(r.w / frame_w, r.h / frame_h);
        let fw = frame_w * s;
        let fh = frame_h * s;
        ui::draw_image(ctx, ui::rect(r.x + (r.w - fw) * 0.5, r.y + (r.h - fh) * 0.5, fw, fh), ui::texture_image(frame_tex),
                       ui::rgb(255, 255, 255));
    }
    ui::layout_row_dynamic(ctx, bar_h, 1);
    let bs, bar = ui::widget(ctx);
    guard bs != ui::WIDGET_INVALID else { return; }
    ui::fill_rect(ctx, bar, 0.0, ui::rgba(0, 0, 0, 0xcc));
    var t: u8[>..] = [];
    video_clock_text(t);
    let mono = theme::fonts.mono;
    let tw = ui::text_width(mono, t);
    let track = ui::rect(bar.x + 14.0, bar.y, bar.w - 42.0 - tw, bar.h);
    let mid = track.y + track.h * 0.5;
    let ratio = if video_duration > 0.0 { clamp(video_position / video_duration, 0.0, 1.0) } else { 0.0 };
    let x = (ratio * track.w) as f32;
    ui::fill_rect(ctx, ui::rect(track.x, mid - 2.0, track.w, 4.0), 2.0, ui::rgba(255, 255, 255, 0x4d));
    ui::fill_rect(ctx, ui::rect(track.x, mid - 2.0, x, 4.0), 2.0, ui::rgb(0x3b, 0x82, 0xf6));
    ui::fill_circle(ctx, ui::rect(track.x + x - 6.0, mid - 6.0, 12.0, 12.0), ui::rgb(255, 255, 255));
    theme::text_at(ctx, bar.x + bar.w - 14.0 - tw, bar, t, mono, ui::rgba(255, 255, 255, 0xe0));
    let hit = ui::rect(track.x, bar.y, track.w, bar.h);
    let m = ui::input_mouse(ctx);
    let at = clamp(((m.pos.x - track.x) / track.w) as f64, 0.0, 1.0);
    if !scrubbing_video && bs == ui::WIDGET_VALID && gate::click_down_in(ctx, ui::BUTTON_LEFT, hit) {
        scrubbing_video = true;
        pause_video();
    }
    if scrubbing_video {
        if ui::input_is_mouse_down(ctx, ui::BUTTON_LEFT) {
            preview_scrub(at * video_duration);
        } else {
            scrubbing_video = false;
            seek_video(at * video_duration);
        }
    } else if bs == ui::WIDGET_VALID && gate::hovering(ctx, hit) {
        theme::show_tip(ctx, "Click or drag to seek");
    }
}
