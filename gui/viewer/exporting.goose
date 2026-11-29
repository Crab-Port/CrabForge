// Export from the viewer (ViewerWindow.ExportAsync, PreviewViewModel's
// SuggestedExportName, ExportAsync and ExportVideoConvertedAsync): the
// system save dialog, then the write in a worker. Models go to GLB through
// the loader, which re-reads their meshes.

import std;
import os;
import core.platform;
import core.netfmt;
import core.fsutil;
import core.awc.decoder;
import core.video.bk2;
import core.imaging.png;
import core.carve.carver;
import core.index.game_index;
import core.ttpf.texture;
import gui.game;
import gui.dialog;
import gui.viewer.logic;
import gui.viewer.loader;
import gui.viewer.view_audio;
import gui.viewer.view_image;
import gui.viewer.view_shader;
import gui.viewer.tools;
namespace viewer;

let EX_BYTES = 0;       // `data` as it is
let EX_PNG = 1;         // `data` is width * height RGBA
let EX_VIDEO = 2;       // `data` is a .bk2, converted with radvideo64 and ffmpeg

struct ExportJob {
    kind: i64,
    path: u8[],
    data: u8[],
    width: u32,
    height: u32,
    rad: u8[],
    ffmpeg: u8[],
    temp: u8[],
    name: u8[],
    seq: i64,
}

struct ExportNews { seq: i64, text: u8[], done: bool }

var export_picking = false;
struct Exporter { seq: i64, id: i64 }
var exporters: Exporter[>..];
var export_seq: i64 = 0;

fn news(job: const ExportJob&, text: const u8[:], done: bool) { qput(ExportNews { seq: job.seq, text: text, done: done }); }

fn ext_of(path: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    var dot = -1;
    for c, i in path {
        if c == '.' { dot = i; }
        if c == '/' || c == '\\' { dot = -1; }
    }
    if dot >= 0 { out.append(path[dot + 1..]); }
    to_lower(out);
    return out;
}

fn last_line(text: const u8[:]) -> const u8[:] {
    var best = text[0..0];
    each_split(text, '\n') { if trim(it).len > 0 { best = trim(it); } };
    return best;
}


// ExportVideoConvertedAsync: radvideo64 to a WAV and JPEG frames, ffmpeg
// to H.264 (and AAC) in an MP4 or MOV.
fn export_video(job: const ExportJob&) {
    let wine = !platform::is_windows();
    var dir: u8[>..] = [];
    fsutil::join(dir, job.temp, "CrabForge");
    make_dir(dir);
    var bk2: u8[>..] = [];
    fsutil::join(bk2, dir, str(job.name, ".bk2"));
    let st, has = platform::stat(bk2);
    if !has || st.size != job.data.len { write_file(bk2, job.data); }
    var work: u8[>..] = [];
    var tag: u8[>..] = [];
    format_uint(tag, random_seed() & 0xffffffff, 16, 8, '0');
    fsutil::join(work, dir, str("conv_", tag));
    make_dir(work);
    defer delete_tree(work);

    let v, ok = video::parse_bk2(job.data, job.data.len as u64);
    let fps = if ok && video::fps(v) > 0.0 { video::fps(v) } else { 30.0 };
    let tracks = video::read_audio_track_ids(job.data);
    var wav: u8[>..] = [];
    fsutil::join(wav, work, "audio.wav");
    var a: u8[>..] = [];
    var b: u8[>..] = [];
    wine_path(a, bk2, wine);
    var has_audio = false;
    if tracks.len > 0 {
        news(job, "Exporting video: decoding audio...", false);
        var first = tracks[0];
        for t in tracks { first = min(first, t); }
        wine_path(b, wav, wine);
        let track_flag = str("/InputTrack", first);
        let flags = ["/NoVideo", track_flag[..], "/O", "/#"];
        var cmd: (const u8[:])[>..] = [];
        rad_command(cmd, job.rad, wine, a, b, flags);
        platform::run(cmd);
        let ws, wok = platform::stat(wav);
        has_audio = wok && ws.size > 44;
    }
    news(job, "Exporting video: decoding frames...", false);
    var frames: u8[>..] = [];
    fsutil::join(frames, work, "frame.jpg");
    b.clear();
    wine_path(b, frames, wine);
    let flags2 = ["/NoAudio", "/O", "/#"];
    var cmd2: (const u8[:])[>..] = [];
    rad_command(cmd2, job.rad, wine, a, b, flags2);
    platform::run(cmd2);

    var names: u8[>..] = [];
    list_dir(work, names);
    var digits = -1;
    each_split(names, '\n') {
        if digits < 0 && starts_with(it, "frame") && ends_with(it, ".jpg") { digits = it.len - 9; }
    };
    if digits < 0 { news(job, "Export failed: radvideo64.exe did not output any video frames.", true); return; }
    var pattern: u8[>..] = [];
    let frame_name: u8[>..] = if digits > 1 { str("frame%0", digits, "d.jpg") } else { str("frame%d.jpg") };
    fsutil::join(pattern, work, frame_name);

    let ext = ext_of(job.path);
    var upper: u8[>..] = [];
    upper.append(ext);
    to_upper(upper);
    news(job, str("Exporting video: encoding ", upper, "..."), false);
    var fps_text: u8[>..] = [];
    netfmt::optional(fps_text, fps, 3);
    var args: (const u8[:])[>..] = [];
    for s in [job.ffmpeg[..], "-y", "-framerate", fps_text[..], "-start_number", "0", "-i", pattern[..]] { args.push(s); }
    if has_audio { args.push("-i"); args.push(wav); }
    for s in ["-vf", "pad=ceil(iw/2)*2:ceil(ih/2)*2", "-c:v", "libx264", "-crf", "18", "-preset", "medium", "-pix_fmt", "yuv420p"] {
        args.push(s);
    }
    if has_audio { for s in ["-c:a", "aac", "-b:a", "192k", "-shortest"] { args.push(s); } }
    if ext == "mp4" { args.push("-movflags"); args.push("+faststart"); }
    args.push(job.path);
    var log: u8[>..] = [];
    fsutil::join(log, work, "ffmpeg.log");
    let code = platform::run(args, log);
    if code != 0 {
        var err: u8[>..] = [];
        read_file(log, err);
        news(job, str("Export failed: ffmpeg exited with code ", code, ": ", last_line(err)), true);
        return;
    }
    news(job, str("Exported to ", job.path), true);
}

thread_fn export_worker(job: ExportJob) {

    match job.kind {
        EX_PNG => {
            if imaging::png_write(job.path, job.data, job.width, job.height) { news(job, str("Exported to ", job.path), true); }
            else { news(job, str("Export failed: cannot write ", job.path), true); }
        },
        EX_VIDEO => export_video(job),
        _ => {
            if write_file(job.path, job.data) { news(job, str("Exported to ", job.path), true); }
            else { news(job, str("Export failed: cannot write ", job.path), true); }
        },
    }
}

// SuggestedExportName.
fn suggested_export_name(out: u8[>..]&) {
    let other = if is_entry() && entry().kind == carve::Kind.Xml { "xml" }
                else if is_entry() && entry().kind == carve::Kind.Text { "txt" } else { "bin" };
    let ext = match mode {
        MODE_MODEL => "glb",
        MODE_AUDIO => "wav",
        MODE_VIDEO => if rad_path().len > 0 && ffmpeg_path().len > 0 { "mp4" } else { "bk2" },
        MODE_SHADER => if show_hlsl { "hlsl" } else { "s" },
        MODE_IMAGE => "png",
        _ => other,
    };
    var stem: u8[>..] = [];
    var e = default<shaders::ShaderEntry>();
    if mode == MODE_SHADER && selected_shader(e) {
        stem.append("shader_");
        format_int(stem, e.index, 10, 5, '0');
    } else if dict_selected >= 0 && dict_selected < dict.len {
        stem.append(dict[dict_selected].name);
    } else if is_entry() {
        entry_name(stem);
    } else {
        item_name(stem);
    }
    safe_file_name(out, stem);
    format(out, ".", ext);
}

fn begin_export() {
    guard shown && !export_picking && mode != MODE_NONE else { return; }
    var name: u8[>..] = [];
    suggested_export_name(name);
    let pattern: u8[>..] = if mode == MODE_VIDEO { "mp4;mov;bk2" } else { ext_of(name) };
    export_picking = dialog::save_file("", name, pattern);
}

fn spawn_export(job: ExportJob) {
    export_seq++;
    var j = job;
    j.seq = export_seq;
    exporters.push(Exporter { seq: export_seq, id: thread_spawn(export_worker, copy(j)) });
    status.clear();
    status.append("Exporting...");
}

fn bytes_job(path: const u8[:], bytes: const u8[:]) -> ExportJob {
    ExportJob { kind: EX_BYTES, path: path, data: bytes, width: 0, height: 0, rad: [], ffmpeg: [], temp: [], name: [], seq: 0 }
}

// ExportAsync, for the path the dialog gave.
fn export_to(path: const u8[:]) {
    status.clear();
    let ext = ext_of(path);
    if mode == MODE_MODEL && layers.len > 0 && is_entry() {
        spawn_job(entry_job(JOB_GLB, model_view_gen, path));
        status.append("Exporting...");
        return;
    }
    if is_placement {
        status.append("Use CLI 'export' to export map placements or interiors.");
        return;
    }
    if mode == MODE_VIDEO && (ext == "mp4" || ext == "mov") {
        let rad = rad_path();
        let ff = ffmpeg_path();
        if rad.len == 0 { status.append("Export failed: radvideo64.exe not found next to CrabForge or in RADVideo."); return; }
        if !rad_runner_ok() { status.append("Export failed: radvideo64.exe needs Wine, and wine was not found on PATH."); return; }
        if ff.len == 0 { status.append("Export failed: ffmpeg not found in PATH or next to CrabForge."); return; }
        var temp: u8[>..] = [];
        platform::temp_dir(temp);
        var name: u8[>..] = [];
        var stem: u8[>..] = [];
        entry_name(stem);
        safe_file_name(name, stem);
        spawn_export(ExportJob { kind: EX_VIDEO, path: path, data: copy(data), width: 0, height: 0, rad: copy(rad), ffmpeg: copy(ff),
                                 temp: copy(temp), name: copy(name), seq: 0 });
        return;
    }
    if mode == MODE_AUDIO && has_vtrack() {
        var wav: u8[>..] = [];
        let track = vtrack_audio(vt.tracks[vt_selected]);
        awc::write_wav(wav, track);
        spawn_export(bytes_job(path, wav));
        return;
    }
    if mode == MODE_SHADER {
        spawn_export(bytes_job(path, shader_text));
        return;
    }
    if mode == MODE_IMAGE && has_texture && pic.w > 0 {
        spawn_export(ExportJob { kind: EX_PNG, path: path, data: copy(pic.rgba), width: pic.w as u32, height: pic.h as u32,
                                 rad: [], ffmpeg: [], temp: [], name: [], seq: 0 });
        return;
    }
    if data.len == 0 {
        status.append("Nothing to export.");
        return;
    }
    spawn_export(bytes_job(path, data));
}

// Once a frame: the save dialog's answer and the exporters' news.
fn poll_exports() {
    if export_picking {
        var path: u8[>..] = [];
        let r = dialog::poll(path);
        if r != 0 { export_picking = false; }
        if r > 0 && shown { export_to(path); }
    }
    loop {
        let n, got = qpoll<ExportNews>();
        if !got { break; }
        status.clear();
        status.append(n.text);
        if !n.done { continue; }
        for x, i in exporters {
            if x.seq == n.seq {
                thread_wait(x.id);
                remove_at(exporters, i);
                break;
            }
        }
    }
}
