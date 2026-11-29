// Models/AudioMetaCache.cs: each audio entry's AWC header facts, keyed
// by its favorites key and kept in audio-meta-v1.bin (byte for byte the C#
// file: "RFAM", version 1, a count, then per entry a .NET string key and
// the fields). Missing entries are probed in a worker; its results join
// the cache, which is saved, only when the whole scan finished.

import std;
import os;
import binary;
import dictionary;
import core.bytes;
import core.platform;
import core.fsutil;
import core.carve.carver;
import core.carve.resource;
import core.index.game_index;
import core.index.cache;
import core.awc.file;
import core.world.ordinal;
import gui.game;
import gui.settings;
import gui.audio.text;
namespace audioplay;

let META_MAGIC: u32 = 0x4D414652;
let META_VERSION: i32 = 1;
let META_FILE = "audio-meta-v1.bin";
let DEFAULT_PROBE = 65536;
let MAX_PROBE = 262144;
let MAX_META_COUNT = 2000000;

struct Meta {
    size: u64,
    group: awc::AudioGroup,
    flags: u16,
    stream_count: i32,
    sample_rate: i32,
    max_track_seconds: f32,
    total_duration_seconds: f32,
    features: u8,
}

fn unknown_meta(size: u64) -> Meta {
    Meta { size: size, group: awc::AudioGroup.Unknown, flags: 0, stream_count: 0, sample_rate: 0,
           max_track_seconds: 0.0, total_duration_seconds: 0.0, features: 0 }
}

fn meta_of(m: awc::Metadata, size: u64, file_size: u64) -> Meta {
    Meta { size: size, group: awc::classify(m, file_size), flags: m.flags, stream_count: m.stream_count,
           sample_rate: m.sample_rate, max_track_seconds: m.max_track_seconds,
           total_duration_seconds: m.total_duration_seconds, features: m.features }
}

struct MetaRow { key_at: i64, key_len: i64, live: bool, meta: Meta }

var meta_keys: u8[>..];
var meta_rows: MetaRow[>..];
// shortcut: keys are found by a 64-bit hash of their text; a collision
// makes the later key miss the cache and be probed again, never misread.
var meta_index = dictionary<u64, i64> {};
var meta_loaded = false;
// Bumped when a finished scan adds to the cache.
var meta_version = 0;

fn key_hash(s: const u8[:]) -> u64 {
    var h: u64 = 14695981039346656037;
    for c in s { h = (h ^ c) * 1099511628211; }
    return h;
}

fn meta_key(r: MetaRow) -> const u8[:] { meta_keys[r.key_at..r.key_at + r.key_len] }

fn meta_find(key: const u8[:]) -> i64 {
    let at = meta_index.get(key_hash(key));
    if at {
        let r = meta_rows[at];
        if r.live && meta_key(r) == key { return at; }
    }
    return -1;
}

// The cached facts for `key` when they were taken from an entry of `size` bytes.
fn meta_get(key: const u8[:], size: u64) -> Meta, bool {
    let at = meta_find(key);
    if at >= 0 && meta_rows[at].meta.size == size { return meta_rows[at].meta, true; }
    return unknown_meta(size), false;
}

fn meta_put(key: const u8[:], m: Meta) {
    let at = meta_find(key);
    if at >= 0 { meta_rows[at].meta = m; return; }
    let row = MetaRow { key_at: meta_keys.len, key_len: key.len, live: true, meta: m };
    meta_keys.append(key);
    meta_index.insert(key_hash(key), meta_rows.len);
    meta_rows.push(row);
}

fn meta_forget(key: const u8[:]) {
    let at = meta_find(key);
    if at >= 0 { meta_rows[at].live = false; meta_index.remove(key_hash(key)); }
}

fn meta_clear() {
    meta_keys.clear();
    meta_rows.clear();
    meta_index.clear();
}

fn meta_load() {
    meta_loaded = true;
    meta_clear();
    var data: u8[>..] = [];
    guard settings::load(META_FILE, data) else { return; }
    parse_meta(data);
}

// A bad file leaves the cache empty, as the C# catch did.
fn parse_meta(data: const u8[:]) {
    var c = index::Cursor { d: data, at: 0, bad: false };
    guard index::get_u32(c) == META_MAGIC && index::get_i32(c) == META_VERSION else { return; }
    let count = index::get_count(c);
    guard !c.bad && count <= MAX_META_COUNT else { return; }
    for i in count {
        let key = index::get_string(c);
        let size = index::get_u64(c);
        let g = index::get_u8(c);
        let flags = bytes::u16le(c.d, index::take(c, 2));
        let streams = index::get_i32(c);
        let rate = index::get_i32(c);
        let longest = index::get_f32(c);
        let total = index::get_f32(c);
        let features = index::get_u8(c);
        if c.bad { meta_clear(); return; }
        let group, known = world::from_ord<awc::AudioGroup>(g);
        meta_put(key, Meta { size: size, group: if known { group } else { awc::AudioGroup.Unknown },
                             flags: flags, stream_count: streams, sample_rate: rate,
                             max_track_seconds: longest, total_duration_seconds: total, features: features });
    }
}

fn meta_bytes(out: u8[>..]&) {
    var live = 0;
    for r in meta_rows { if r.live { live++; } }
    binary::write_u32le(out, META_MAGIC);
    binary::write_i32le(out, META_VERSION);
    binary::write_i32le(out, live as i32);
    for r in meta_rows {
        if !r.live { continue; }
        index::write_string(out, meta_key(r));
        binary::write_u64le(out, r.meta.size);
        binary::write_u8(out, world::ord(r.meta.group));
        binary::write_u16le(out, r.meta.flags);
        binary::write_i32le(out, r.meta.stream_count);
        binary::write_i32le(out, r.meta.sample_rate);
        binary::write_f32le(out, r.meta.max_track_seconds);
        binary::write_f32le(out, r.meta.total_duration_seconds);
        binary::write_u8(out, r.meta.features);
    }
}

fn meta_save() {
    var out: u8[>..] = [];
    meta_bytes(out);
    settings::save(META_FILE, out);
}

fn entry_key(out: u8[>..]&, e: index::Entry) { key_of(out, index::archive_path(game::ix, e), e.offset); }

// --- the scan worker ---------------------------------------------------------

struct ScanItem { row: i64, archive: i32, size: u64, entry: carve::Entry }
struct ScanJob { gen: i64, root: u8[], paths: u8[], items: ScanItem[], streams: carve::ZStream[] }
struct ScanResult { gen: i64, row: i64, meta: Meta }
struct ScanProgress { gen: i64, done: i64, total: i64 }
struct ScanDone { gen: i64, count: i64, cancelled: bool }
struct ScanCancel { gen: i64 }

fn read_at(path: const u8[:], at: u64, n: i64, out: u8[>..]&) -> i64 {
    out.clear();
    if n <= 0 { return 0; }
    return max(0, read_file(path, at as i64, n, out));
}

// ProbeEntry: the header from the first 64 KB, or up to 256 KB when its
// data starts later; a compressed entry is inflated whole.
fn probe(path: const u8[:], file_len: i64, it: ScanItem, streams: const carve::ZStream[:], buf: u8[>..]&) -> Meta {
    if carve::is_raw(it.entry) {
        let remaining = max(0, file_len - it.entry.offset as i64);
        let want = min(min(DEFAULT_PROBE, it.size), remaining as u64) as i64;
        if want < 16 { return unknown_meta(it.size); }
        let got = read_at(path, it.entry.offset, want, buf);
        var m, ok = awc::inspect_header(buf[..got], it.size);
        if !ok && awc::has_magic(buf[..got]) {
            let doff = bytes::u32le(buf, 12) as i64;
            let needed = min(min(it.size, MAX_PROBE) as i64, remaining);
            if doff > got && doff <= needed {
                let got_large = read_at(path, it.entry.offset, needed, buf);
                m, ok = awc::inspect_header(buf[..got_large], it.size);
            }
        }
        if ok { return meta_of(m, it.size, it.size); }
        return unknown_meta(it.size);
    }
    if carve::read_all(path, it.entry, streams, buf) {
        let m, ok = awc::inspect_header(buf, buf.len as u64);
        if ok { return meta_of(m, it.size, buf.len as u64); }
    }
    return unknown_meta(it.size);
}

thread_fn scan_worker(job: ScanJob) {
    let paths = split(job.paths, '\n');
    var order: i64[>..] = [];
    for i in job.items.len { order.push(i); }
    // GroupBy archive, then by offset within each, as the C# read them.
    stable_sort(order) { a, b =>
        let x = job.items[a];
        let y = job.items[b];
        x.archive < y.archive || (x.archive == y.archive && x.entry.offset < y.entry.offset)
    };
    let total = job.items.len;
    var done = 0;
    var count = 0;
    var buf: u8[>..] = [];
    var path: u8[>..] = [];
    var current = -1;
    var file_len: i64 = 0;
    var present = false;
    for k in order {
        let c, asked = qpoll<ScanCancel>();
        if asked && c.gen == job.gen { qput(ScanDone { gen: job.gen, count: count, cancelled: true }); return; }
        let it = job.items[k];
        if it.archive != current {
            current = it.archive;
            path.clear();
            fsutil::join(path, job.root, paths[it.archive]);
            let info, ok = platform::stat(path);
            present = ok;
            file_len = info.size;
        }
        if !present { continue; }
        let meta = if it.entry.offset < file_len as u64 { probe(path, file_len, it, job.streams, buf) } else { unknown_meta(it.size) };
        qput(ScanResult { gen: job.gen, row: it.row, meta: meta });
        count++;
        done++;
        if done % 250 == 0 || done == total { qput(ScanProgress { gen: job.gen, done: done, total: total }); }
    }
    qput(ScanDone { gen: job.gen, count: count, cancelled: false });
}

// --- the scan, from the main thread ------------------------------------------

let SCAN_AUDIO = 0;
let SCAN_RADIO = 1;

var scanning = false;
var scan_owner = SCAN_AUDIO;
var scan_done: i64 = 0;
var scan_total: i64 = 0;
var scan_gen: i64 = 0;
var scan_index_generation = 0;
var scan_worker_id: i64 = -1;
var scan_results: ScanResult[>..];
// Set by scan_poll for one frame: the scan ended, with this many results
// (scan_cancelled when Cancel stopped it).
var ev_scan_finished = false;
var scan_cancelled = false;
var scan_count: i64 = 0;

fn ensure_meta() { if !meta_loaded { meta_load(); } }

// How many of the index rows `rows` have no cached facts for their size.
fn count_uncached(rows: const i64[:]) -> i64 {
    ensure_meta();
    var key: u8[>..] = [];
    var n = 0;
    for r in rows {
        let e = game::ix.entries[r];
        key.clear();
        entry_key(key, e);
        let m, ok = meta_get(key, e.size);
        if !ok { n++; }
    }
    return n;
}

// Starts probing the rows that are not cached (all of them when `force`,
// which first forgets their cached facts). False when a scan is running
// or nothing is missing.
fn scan_start(rows: const i64[:], force: bool, owner: i64) -> bool {
    guard !scanning && game::root.len > 0 else { return false; }
    ensure_meta();
    var key: u8[>..] = [];
    if force {
        for r in rows {
            key.clear();
            entry_key(key, game::ix.entries[r]);
            meta_forget(key);
        }
    }
    var items: ScanItem[>..] = [];
    var streams: carve::ZStream[>..] = [];
    var paths: u8[>..] = [];
    var archive_slot = dictionary<i32, i32> {};
    var slots = 0;
    for r in rows {
        let e = game::ix.entries[r];
        key.clear();
        entry_key(key, e);
        let m, ok = meta_get(key, e.size);
        if ok { continue; }
        let slot = archive_slot.get(e.archive);
        var local: i32 = 0;
        if slot {
            local = slot;
        } else {
            local = slots as i32;
            archive_slot.insert(e.archive, local);
            if slots > 0 { paths.push('\n'); }
            paths.append(index::archive_path(game::ix, e));
            slots++;
        }
        var carved = index::to_carved(e);
        if carved.count > 0 {
            carved.first = streams.len;
            streams.append(index::streams_of(game::ix, e));
        }
        items.push(ScanItem { row: r, archive: local, size: e.size, entry: carved });
    }
    guard items.len > 0 else { return false; }
    scan_gen++;
    scanning = true;
    scan_owner = owner;
    scan_done = 0;
    scan_total = items.len;
    scan_results.clear();
    scan_index_generation = game::generation;
    scan_worker_id = thread_spawn(scan_worker, ScanJob { gen: scan_gen, root: copy(game::root), paths: copy(paths),
                                                         items: copy(items), streams: copy(streams) });
    return true;
}

fn scan_cancel() { if scanning { qput(ScanCancel { gen: scan_gen }); } }

fn scan_poll() {
    ev_scan_finished = false;
    loop {
        let r, got = qpoll<ScanResult>();
        if !got { break; }
        if r.gen == scan_gen { scan_results.push(r); }
    }
    loop {
        let p, got = qpoll<ScanProgress>();
        if !got { break; }
        if p.gen == scan_gen { scan_done = p.done; scan_total = p.total; }
    }
    loop {
        let d, got = qpoll<ScanDone>();
        if !got { break; }
        guard d.gen == scan_gen else { continue; }
        thread_wait(scan_worker_id);
        scan_worker_id = -1;
        scanning = false;
        scan_cancelled = d.cancelled;
        scan_count = d.count;
        ev_scan_finished = true;
        if !d.cancelled && scan_index_generation == game::generation {
            var key: u8[>..] = [];
            for res in scan_results {
                key.clear();
                entry_key(key, game::ix.entries[res.row]);
                meta_put(key, res.meta);
            }
            meta_save();
            meta_version++;
        }
        scan_results.clear();
    }
}

fn scan_percent() -> i64 { if scan_total > 0 { 100 * scan_done / scan_total } else { 100 } }
