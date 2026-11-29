// Extract to Folder (raw bytes, textures as PNG) and Batch Export
// Converted (textures as PNG, audio as WAV, models as .glb, the rest raw),
// run in a worker so the window keeps drawing; it reports progress and the
// final status line.

import std;
import os;
import core.fsutil;
import core.carve.kind;
import core.carve.carver;
import core.carve.resource;
import core.ttpf.texture;
import core.ttpf.store;
import core.ttpf.decoder;
import core.imaging.png;
import core.model.mesh;
import core.model.drawable;
import core.model.texture_catalog;
import core.model.gltf_export;
import core.awc.decoder;
import core.index.game_index;
import core.index.cache;
namespace explorer;

let EXPORT_RAW = 0;
let EXPORT_CONVERTED = 1;
let EXPORT_ALL_TEXTURES = 2;

// One file: an index entry (path is its archive) or a texture (path is
// its store); `name` is the file stem before SafeName.
struct ExportItem {
    texture: bool,
    model: bool,
    kind: carve::Kind,
    hash: u64,
    entry: carve::Entry,
    path: u8[],
    name: u8[],
    streams: carve::ZStream[],
}

struct ExportJob { mode: i64, root: u8[], out_dir: u8[], items: ExportItem[] }
struct ExportProgress { text: u8[..300], finished: bool }

var export_worker: i64 = -1;
var exporting = false;

fn safe_name(out: u8[>..]&, s: const u8[:]) {
    for c in s {
        let bad = c < 32 || c == '<' || c == '>' || c == ':' || c == '"' || c == '/' || c == '\\' || c == '|' || c == '?' || c == '*';
        out.push(if bad { '_' } else { c });
    }
}

fn raw_extension(k: carve::Kind) -> const u8[:] {
    match k {
        Audio => ".awc", Video => ".bk2", Xml => ".xml", Text => ".txt", Png => ".png", Dds => ".dds", Shader => ".psocache",
        _ => ".bin",
    }
}

fn ends_with_ci(s: const u8[:], suffix: const u8[:]) -> bool { fsutil::ends_with_ci(s, suffix) }

fn out_path(dir: const u8[:], stem: const u8[:], ext: const u8[:], append_if_missing: bool) -> u8[>..] {
    var p: u8[>..] = [];
    fsutil::join(p, dir, stem);
    if !append_if_missing || !ends_with_ci(stem, ext) { p.append(ext); }
    return p;
}

fn report(text: const u8[:]) {
    var p = ExportProgress { text: [], finished: false };
    p.text.append(text[..min(text.len, 300)]);
    qput(p);
}

fn texture_png(it: const ExportItem&, path: const u8[:]) -> bool {
    var st = ttpf::TtpfStore { .. };
    if ttpf::open(it.path, st).len > 0 { return false; }
    for t in st.textures {
        if t.hash != it.hash { continue; }
        var d = ttpf::DecodedTexture { .. };
        if ttpf::decode(st, t, 0, d).len > 0 { return false; }
        return imaging::png_write(path, d.rgba, d.width, d.height);
    }
    return false;
}

fn read_entry(it: const ExportItem&, data: u8[>..]&) -> bool { carve::read_all(it.path, it.entry, it.streams, data) }

// The files one item became, or -1 when it failed.
fn export_converted(it: const ExportItem&, dir: const u8[:], catalog: const model::TextureCatalog&, has_catalog: bool) -> i64 {
    var stem: u8[>..] = [];
    safe_name(stem, it.name);
    if it.texture { return if texture_png(it, out_path(dir, stem, ".png", false)) { 1 } else { -1 }; }
    var data: u8[>..] = [];
    if it.kind == carve::Kind.Audio {
        if !read_entry(it, data) { return -1; }
        let tracks = awc::decode(data);
        if tracks.len == 0 { return if write_file(out_path(dir, stem, ".awc", true), data) { 1 } else { -1 }; }
        var n = 0;
        for t, ti in tracks {
            var name: u8[>..] = [];
            name.append(stem);
            if tracks.len == 1 { name.append(".wav"); } else { name.append("_track"); format_int(name, ti, 10, 2, '0'); name.append(".wav"); }
            var wav: u8[>..] = [];
            awc::write_wav(wav, t);
            var p: u8[>..] = [];
            fsutil::join(p, dir, name);
            if !write_file(p, wav) { return -1; }
            n++;
        }
        return n;
    }
    if it.model {
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        if carve::load(it.path, it.streams, sys, gfx, true) {
            var set = model::MeshSet { .. };
            if has_catalog { model::extract_meshes(carve::Res { sys: sys, gfx: gfx }, set, catalog); }
            else { model::extract_meshes(carve::Res { sys: sys, gfx: gfx }, set); }
            if set.meshes.len > 0 { return if model::write_glb(set, out_path(dir, stem, ".glb", false)).len == 0 { 1 } else { -1 }; }
        }
    }
    if !read_entry(it, data) { return -1; }
    return if write_file(out_path(dir, stem, raw_extension(it.kind), true), data) { 1 } else { -1 };
}

fn export_raw(it: const ExportItem&, dir: const u8[:]) -> bool {
    var stem: u8[>..] = [];
    safe_name(stem, it.name);
    if it.texture { return texture_png(it, out_path(dir, stem, ".png", false)); }
    var data: u8[>..] = [];
    return read_entry(it, data) && write_file(out_path(dir, stem, raw_extension(it.kind), false), data);
}

fn n0(out: u8[>..]&, n: i64) { index::format_n0(out, n); }

// ExportAllTexturesAsync: every store's textures under a folder named
// after the store, files already there kept.
fn export_all_textures_thread(job: const ExportJob&) {
    var listing: u8[>..] = [];
    fsutil::find_files(job.root, ".ttpf", listing);
    var st = ttpf::TtpfStore { .. };
    var total = 0;
    each_split(listing, '\n') { if it.len > 0 && ttpf::open(it, st).len == 0 { total += st.textures.len; } };
    var done = 0;
    var ok = 0;
    var failed = 0;
    each_split(listing, '\n') {
        if it.len > 0 && ttpf::open(it, st).len == 0 {
            var rel = it;
            if starts_with(it, job.root) { rel = it[job.root.len..]; }
            while rel.len > 0 && (rel[0] == '/' || rel[0] == '\\') { rel = rel[1..]; }
            if ends_with_ci(rel, ".ttpf") { rel = rel[..rel.len - 5]; }
            var dir: u8[>..] = [];
            fsutil::join(dir, job.out_dir, rel);
            index::make_dirs(dir);
            for t in st.textures {
                done++;
                var hex: u8[>..] = [];
                format_uint(hex, t.hash, 16, 16, '0');
                let png = out_path(dir, hex, ".png", false);
                if file_exists(png) { ok++; }
                else {
                    var d = ttpf::DecodedTexture { .. };
                    if ttpf::decode(st, t, 0, d).len == 0 && imaging::png_write(png, d.rgba, d.width, d.height) { ok++; } else { failed++; }
                }
                if done % 200 == 0 {
                    var p: u8[>..] = [];
                    p.append("Exporting textures... ");
                    n0(p, done); p.push('/'); n0(p, total);
                    p.append(" ("); n0(p, failed); p.append(" failed)");
                    report(p);
                }
            }
        }
    };
    var s: u8[>..] = [];
    s.append("Exported "); n0(s, ok); s.append(" textures ("); n0(s, failed); format(s, " failed) to ", job.out_dir);
    var p = ExportProgress { text: [], finished: true };
    p.text.append(s[..min(s.len, 300)]);
    qput(p);
}

thread_fn export_thread(job: ExportJob) {
    if job.mode == EXPORT_ALL_TEXTURES { export_all_textures_thread(job); return; }
    var total = 0;
    var any_model = false;
    for it in job.items { total++; if it.model { any_model = true; } }
    var catalog = model::TextureCatalog { .. };
    if job.mode == EXPORT_CONVERTED && any_model { model::build_catalog(catalog, job.root); }
    if job.mode == EXPORT_CONVERTED { make_dir(job.out_dir); }
    var ok = 0;
    var failed = 0;
    var done = 0;
    for it in job.items {
        if job.mode == EXPORT_CONVERTED {
            let n = export_converted(it, job.out_dir, catalog, any_model);
            if n < 0 { failed++; } else { ok += n; }
        } else if export_raw(it, job.out_dir) { ok++; } else { failed++; }
        done++;
        if job.mode == EXPORT_CONVERTED && (done % 25 == 0 || done == total) {
            var p: u8[>..] = [];
            p.append("Batch exporting... ");
            n0(p, done); p.push('/'); n0(p, total);
            p.append(" ("); n0(p, ok); p.append(" exported, "); n0(p, failed); p.append(" failed)");
            report(p);
        }
    }
    var s: u8[>..] = [];
    if job.mode == EXPORT_CONVERTED {
        s.append("Batch exported "); n0(s, ok); format(s, " file(s) to ", job.out_dir);
        if failed > 0 { s.append(" ("); n0(s, failed); s.append(" failed)"); }
    } else {
        format(s, "Extracted ", ok, " file(s) to ", job.out_dir);
        if failed > 0 { format(s, " (", failed, " failed)"); }
    }
    var p = ExportProgress { text: [], finished: true };
    p.text.append(s[..min(s.len, 300)]);
    qput(p);
}

fn start_export(job: ExportJob) {
    exporting = true;
    export_worker = thread_spawn(export_thread, copy(job));
}

// The worker's progress for the status line; true when it finished.
fn poll_export(status: u8[>..]&) -> bool {
    var finished = false;
    loop {
        let p, got = qpoll<ExportProgress>();
        if !got { break; }
        status.clear();
        status.append(p.text);
        if p.finished {
            thread_wait(export_worker);
            export_worker = -1;
            exporting = false;
            finished = true;
        }
    }
    return finished;
}
