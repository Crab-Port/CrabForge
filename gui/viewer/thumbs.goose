// Gallery thumbnails (ThumbnailService and BitmapFactory): TTPF textures,
// PNG entries and texture dictionaries decoded at 192 px by four workers,
// cached as textures (400 at most) and as PNGs in the settings folder's
// thumbs/ (256 MiB at most, oldest first out), named by the SHA-256 of the
// same keys the C# edition used, so its cache (in the old RageForge
// folder) keeps working.

import std;
import os;
import dictionary;
import gfx;
import ui;
import core.platform;
import core.fsutil;
import core.carve.carver;
import core.carve.resource;
import core.index.game_index;
import core.ttpf.store;
import core.ttpf.texture;
import core.ttpf.decoder;
import core.model.texture_dictionary;
import core.model.embedded_textures;
import core.imaging.png;
import gui.game;
import gui.settings;
import gui.viewer.sha256;
import gui.viewer.png_decode;
namespace viewer;

let THUMB_DIM = 192;
let THUMB_CACHE = 400;
let THUMB_WORKERS = 4;
let THUMB_DISK_BYTES: i64 = 256 << 20;

let TJ_TEXTURE = 0;
let TJ_PNG = 1;
let TJ_DICT = 2;

struct ThumbJob {
    key: u64,
    kind: i64,
    cache_path: u8[],           // where this thumbnail is written
    old_path: u8[],             // RageForge's copy, read when ours is missing
    path: u8[],                 // the archive or the store
    entry: index::Entry,
    streams: carve::ZStream[],
    hash: u64,                  // a texture's, which finds it in its store
    trim: bool,                 // also trim the disk cache once this one is written
}

struct ThumbDone { key: u64, width: u32, height: u32, rgba: u8[] }

struct Thumb { key: u64, tex: gfx::Texture, w: u16, h: u16 }

// A cached file: its name at names[at..at + len], size and write time.
struct ThumbFile { at: i64, len: i64, size: i64, time: i64 }

var thumbs: Thumb[>..];
var thumb_slots = dictionary<u64, i64> {};       // key -> row of thumbs, -1 while pending or failed
var thumb_order: u64[>..<];                     // keys in the order they were cached
// Asked for and not handed to a worker yet: a texture of the store at
// thumb_text[at..at + len], or an entry row.
struct PendingThumb { key: u64, kind: i64, row: i64, at: i64, len: i64, hash: u64 }
var thumb_pending: PendingThumb[>..<];
var thumb_text: u8[>..];
var thumb_busy = 0;
var thumb_workers_started = false;
var thumb_trimmed = false;

// The PNG a thumbnail is kept in: thumbs/<first 24 hex of SHA-256(key)>.png
// under the given app folder ("CrabForge" or "RageForge").
fn thumb_file(out: u8[>..]&, app: const u8[:], key: const u8[:]) {
    var dir: u8[>..] = [];
    settings::app_dir(dir, app);
    var hex: u8[>..] = [];
    sha256_hex(key, hex);
    fsutil::join(out, dir, "thumbs");
    out.push('/');
    out.append(hex[..24]);
    out.append(".png");
}

fn thumb_dir(out: u8[>..]&, app: const u8[:]) {
    var dir: u8[>..] = [];
    settings::app_dir(dir, app);
    fsutil::join(out, dir, "thumbs");
}

// The cache keys: "store path#HASH" for a texture, "archive@offset" for an entry.
fn texture_key(out: u8[>..]&, store_path: const u8[:], t: ttpf::TtpfTexture) { format(out, store_path, "#", ttpf::hash_hex(t)); }

fn entry_key(out: u8[>..]&, e: index::Entry) {
    out.append(index::archive_path(game::ix, e));
    out.push('@');
    format_uint(out, e.offset, 16);
}

// The newest-first trim: whole files, oldest write first, until the folder
// is within THUMB_DISK_BYTES.
fn trim_thumb_dir(dir: const u8[:]) {
    var names: u8[>..] = [];
    guard list_dir(dir, names) else { return; }
    var files: ThumbFile[>..] = [];
    var total: i64 = 0;
    var p: u8[>..] = [];
    var at = 0;
    each_split(names, '\n') {
        if ends_with(it, ".png") {
            p.clear();
            fsutil::join(p, dir, it);
            let st, ok = platform::stat(p);
            if ok {
                files.push(ThumbFile { at: at, len: it.len, size: st.size, time: st.mtime_ns });
                total += st.size;
            }
        }
        at += it.len + 1;
    };
    guard total > THUMB_DISK_BYTES else { return; }
    sort(files) { a, b => a.time < b.time };
    for f in files {
        if total <= THUMB_DISK_BYTES { break; }
        p.clear();
        fsutil::join(p, dir, names[f.at..f.at + f.len]);
        if delete_file(p) { total -= f.size; }
    }
}

fn decode_thumb(job: const ThumbJob&, st: ttpf::TtpfStore&, open_store: u8[>..]&, rgba: u8[>..]&) -> u32, u32, bool {
    if job.kind == TJ_TEXTURE {
        if open_store != job.path {
            open_store.clear();
            if ttpf::open(job.path, st).len > 0 { return 0, 0, false; }
            open_store.append(job.path);
        }
        var at = -1;
        for x, i in st.textures { if at < 0 && x.hash == job.hash { at = i; } }
        guard at >= 0 else { return 0, 0, false; }
        let t = st.textures[at];
        guard ttpf::decodable(t) else { return 0, 0, false; }
        var d = ttpf::DecodedTexture { .. };
        if ttpf::decode(st, t, THUMB_DIM, d).len > 0 || d.width == 0 || d.height == 0 { return 0, 0, false; }
        rgba.append(d.rgba);
        return d.width, d.height, true;
    }
    if job.kind == TJ_PNG {
        var bytes: u8[>..] = [];
        var table: carve::ZStream[>..] = [];
        table.append(job.streams);
        guard carve::read_all(job.path, index::to_carved(job.entry), table, bytes) else { return 0, 0, false; }
        var full: u8[>..] = [];
        let w, h, ok = decode_png(bytes, full);
        guard ok else { return 0, 0, false; }
        // DecodeToWidth: THUMB_DIM wide, the aspect kept; smaller ones stay as they are.
        let nh = max(1, h * THUMB_DIM / w);
        scale_rgba(full, w, h, THUMB_DIM, nh, rgba);
        if w <= THUMB_DIM { return w, h, true; }
        return THUMB_DIM, nh, true;
    }
    var sys: u8[>..] = [];
    var gfx_page: u8[>..] = [];
    guard carve::load(job.path, job.streams, sys, gfx_page, true) else { return 0, 0, false; }
    let r = carve::Res { sys: sys, gfx: gfx_page };
    var found = dictionary<i64, model::EmbeddedTexture> {};
    model::read_texture_dictionary(r, found);
    var offsets: i64[>..] = [];
    found.each() { k, v => offsets.push(k); };
    sort(offsets);
    for k in offsets {
        let t = found.get(k);
        if t {
            let w, h, mip, ok = model::decode_embedded(r, t, THUMB_DIM, rgba);
            if ok && w > 0 && h > 0 { return w, h, true; }
            rgba.clear();
        }
    }
    return 0, 0, false;
}

// TryLoadFromDisk: a cached PNG, deleted when it does not decode.
fn read_cached(path: const u8[:], rgba: u8[>..]&) -> u32, u32, bool {
    guard file_exists(path) else { return 0, 0, false; }
    var bytes: u8[>..] = [];
    guard read_file(path, bytes) else { return 0, 0, false; }
    let w, h, ok = decode_png(bytes, rgba);
    if ok { return w, h, true; }
    rgba.clear();
    delete_file(path);
    return 0, 0, false;
}

thread_fn thumb_worker() {
    var st = ttpf::TtpfStore { .. };
    var open_store: u8[>..] = [];
    loop {
        let job = qget<ThumbJob>();
        var rgba: u8[>..] = [];
        var w: u32 = 0;
        var h: u32 = 0;
        var cached = false;
        let w1, h1, ok1 = read_cached(job.cache_path, rgba);
        if ok1 {
            w = w1;
            h = h1;
            cached = true;
        } else {
            let w2, h2, ok2 = read_cached(job.old_path, rgba);
            if ok2 { w = w2; h = h2; cached = true; }
        }
        if !cached {
            let ww, hh, ok = decode_thumb(job, st, open_store, rgba);
            if ok {
                w = ww;
                h = hh;
                // TrySaveToDisk: a temp file renamed over the final name.
                var tmp: u8[>..] = [];
                format(tmp, job.cache_path, ".tmp");
                if imaging::png_write(tmp, rgba, w, h) && !rename_file(tmp, job.cache_path) { delete_file(tmp); }
                if job.trim {
                    var dir: u8[>..] = [];
                    var cut = 0;
                    for c, i in job.cache_path { if c == '/' || c == '\\' { cut = i; } }
                    dir.append(job.cache_path[..cut]);
                    trim_thumb_dir(dir);
                }
            } else {
                rgba.clear();
            }
        }
        qput(ThumbDone { key: job.key, width: w, height: h, rgba: copy(rgba) });
    }
}

fn thumb_image(key: u64) -> ui::Image, bool {
    let slot = thumb_slots.get(key);
    if slot && slot >= 0 {
        let t = thumbs[slot];
        return ui::Image { texture: t.tex.id, w: t.w, h: t.h, region: [0, 0, t.w, t.h] }, true;
    }
    return ui::Image {}, false;
}

fn queue_thumb(p: PendingThumb) {
    thumb_slots.insert(p.key, -1);
    thumb_pending.push(p);
}

// RequestThumbnail for a TTPF texture: its image once decoded.
fn thumb_texture(store_path: const u8[:], t: ttpf::TtpfTexture) -> ui::Image, bool {
    var key_text: u8[>..] = [];
    texture_key(key_text, store_path, t);
    let key = hash(key_text);
    if thumb_slots.contains(key) { return thumb_image(key); }
    guard ttpf::decodable(t) else { return ui::Image {}, false; }
    let at = thumb_text.len;
    thumb_text.append(store_path);
    queue_thumb(PendingThumb { key: key, kind: TJ_TEXTURE, row: -1, at: at, len: store_path.len, hash: t.hash });
    return ui::Image {}, false;
}

// RequestThumbnail for an entry: PNGs and texture dictionaries only.
fn thumb_entry(row: i64) -> ui::Image, bool {
    guard row >= 0 && row < game::ix.entries.len else { return ui::Image {}, false; }
    let e = game::ix.entries[row];
    let kind = if e.kind == carve::Kind.Png { TJ_PNG } else if e.tag == "td" { TJ_DICT } else { -1 };
    guard kind >= 0 else { return ui::Image {}, false; }
    var key_text: u8[>..] = [];
    entry_key(key_text, e);
    let key = hash(key_text);
    if thumb_slots.contains(key) { return thumb_image(key); }
    queue_thumb(PendingThumb { key: key, kind: kind, row: row, at: 0, len: 0, hash: 0 });
    return ui::Image {}, false;
}

// ResetGeneration: thumbnails asked for and not yet started are dropped,
// so a folder left behind stops costing work.
fn reset_thumbnails() {
    for j in thumb_pending { thumb_slots.remove(j.key); }
    thumb_pending.clear();
    thumb_text.clear();
}

// The worker's job for a pending thumbnail, with its cache files.
fn thumb_job(p: PendingThumb, trim: bool) -> ThumbJob {
    var key_text: u8[>..] = [];
    var path: u8[>..] = [];
    var e = index::Entry { .. };
    var streams: carve::ZStream[>..] = [];
    if p.kind == TJ_TEXTURE {
        path.append(thumb_text[p.at..p.at + p.len]);
        key_text.append(path);
        key_text.push('#');
        format_uint(key_text, p.hash, 16, 16, '0');
    } else {
        e = game::ix.entries[p.row];
        entry_key(key_text, e);
        game::archive_file(e, path);
        streams.append(index::streams_of(game::ix, e));
        e.first_stream = 0;
    }
    make_dir(settings::write_path("thumbs"));
    var cache_path: u8[>..] = [];
    var old_path: u8[>..] = [];
    thumb_file(cache_path, "CrabForge", key_text);
    thumb_file(old_path, "RageForge", key_text);
    return ThumbJob { key: p.key, kind: p.kind, cache_path: copy(cache_path), old_path: copy(old_path), path: copy(path),
                      entry: e, streams: copy(streams), hash: p.hash, trim: trim };
}

fn evict_thumbs() {
    while thumbs.len > 0 && thumb_order.len > THUMB_CACHE {
        let victim = thumb_order[0];
        remove_at(thumb_order, 0);
        let slot = thumb_slots.get(victim);
        if slot && slot >= 0 {
            gfx::release(thumbs[slot].tex);
            thumbs[slot].tex = gfx::Texture { 0 };
            thumbs[slot].key = 0;
        }
        thumb_slots.remove(victim);
    }
}

fn free_thumb_row() -> i64 {
    for t, i in thumbs { if t.tex.id == 0 { return i; } }
    thumbs.push(Thumb { key: 0, tex: gfx::Texture { 0 }, w: 0, h: 0 });
    return thumbs.len - 1;
}

// Once a frame: hand queued work to idle workers and upload what is done.
fn poll_thumbs() {
    loop {
        let d, got = qpoll<ThumbDone>();
        if !got { break; }
        thumb_busy -= 1;
        guard thumb_slots.contains(d.key) && d.width > 0 && d.height > 0 else { continue; }
        let row = free_thumb_row();
        let tex = gfx::texture2d(d.width, d.height);
        gfx::update_texture(tex, d.rgba);
        thumbs[row] = Thumb { key: d.key, tex: tex, w: min(d.width, 65535) as u16, h: min(d.height, 65535) as u16 };
        thumb_slots.insert(d.key, row);
        thumb_order.push(d.key);
        evict_thumbs();
    }
    while thumb_busy < THUMB_WORKERS && thumb_pending.len > 0 {
        if !thumb_workers_started {
            for i in THUMB_WORKERS { thread_spawn(thumb_worker); }
            thumb_workers_started = true;
        }
        let p = thumb_pending[0];
        remove_at(thumb_pending, 0);
        // ScheduleTrimOnce: the first new thumbnail of the session trims.
        qput(thumb_job(p, !thumb_trimmed));
        if thumb_pending.len == 0 { thumb_text.clear(); }
        thumb_trimmed = true;
        thumb_busy += 1;
    }
}

fn clear_dir_files(dir: const u8[:]) -> i64 {
    var names: u8[>..] = [];
    guard list_dir(dir, names) else { return 0; }
    var n = 0;
    var p: u8[>..] = [];
    each_split(names, '\n') {
        if it.len > 0 {
            p.clear();
            fsutil::join(p, dir, it);
            if file_exists(p) && delete_file(p) { n++; }
        }
    };
    return n;
}

// ClearDiskCache: the memory cache and every cached file, ours and the
// RageForge folder's that is read in its place; how many files went.
fn clear_thumbnail_cache() -> i64 {
    for t in thumbs { if t.tex.id != 0 { gfx::release(t.tex); } }
    thumbs.clear();
    thumb_slots.clear();
    thumb_order.clear();
    thumb_pending.clear();
    var ours: u8[>..] = [];
    var old: u8[>..] = [];
    thumb_dir(ours, "CrabForge");
    thumb_dir(old, "RageForge");
    return clear_dir_files(ours) + clear_dir_files(old);
}

// Tools > Clear Thumbnail Cache, with the C# status line.
fn clear_thumbnail_cache_command() {
    let removed = clear_thumbnail_cache();
    if removed == 0 { game::set_status("Thumbnail cache is already empty."); return; }
    var s: u8[>..] = [];
    s.append("Cleared thumbnail cache (");
    index::format_n0(s, removed);
    s.append(" cached file(s) removed).");
    game::set_status(s);
}
