// The radio's two background jobs (RadioViewModel.FindStations and
// BuildSongs/BuildBankMap/ScanNestedBanks): the station registry from the
// UI text, and every native song resolved to the AWC stream that plays it,
// including AWCs nested inside the big raw radio banks.

import std;
import os;
import dictionary;
import core.bytes;
import core.platform;
import core.fsutil;
import core.carve.carver;
import core.carve.resource;
import core.index.game_index;
import core.awc.file;
import core.awc.radio_metadata;
import gui.audio.text;
namespace radio;

let MAX_STATION_TEXT_ENTRIES = 300;
let HEADER_PROBE_BYTES: i64 = 1 << 20;
let NESTED_CHUNK_BYTES: i64 = 8 << 20;
let MAX_NESTED_AWC_BYTES: i64 = 64 << 20;
let NESTED_HEADER_BYTES: i64 = 262144;

// An entry a job reads: its index row, archive (a slot of the job's paths),
// and how to read it.
struct JobEntry { row: i64, archive: i32, size: u64, binary: bool, entry: carve::Entry }

fn read_entry(path: const u8[:], e: carve::Entry, streams: const carve::ZStream[:], out: u8[>..]&) -> bool {
    carve::read_all(path, e, streams, out)
}

// --- stations ------------------------------------------------------------------

struct StationsJob { gen: i64, root: u8[], paths: u8[], items: JobEntry[], streams: carve::ZStream[] }
// "key\tdisplay name\n" per station.
struct StationsDone { gen: i64, packed: u8[] }

// UTF-16 to UTF-8; unpaired surrogates become U+FFFD as .NET's decoder does.
fn utf16_to_utf8(d: const u8[:], big: bool, out: u8[>..]&) {
    var i = 0;
    while i + 1 < d.len {
        let u: u32 = if big { bytes::u16be(d, i) } else { bytes::u16le(d, i) };
        i += 2;
        var cp = u;
        if u >= 0xd800 && u < 0xdc00 && i + 1 < d.len {
            let lo: u32 = if big { bytes::u16be(d, i) } else { bytes::u16le(d, i) };
            if lo >= 0xdc00 && lo < 0xe000 {
                cp = 0x10000 + ((u - 0xd800) << 10) + (lo - 0xdc00);
                i += 2;
            } else {
                cp = 0xfffd;
            }
        } else if u >= 0xd800 && u < 0xe000 {
            cp = 0xfffd;
        }
        if cp < 0x80 { out.push(cp as u8); }
        else if cp < 0x800 { out.push((0xc0 | (cp >> 6)) as u8); out.push((0x80 | (cp & 0x3f)) as u8); }
        else if cp < 0x10000 {
            out.push((0xe0 | (cp >> 12)) as u8);
            out.push((0x80 | ((cp >> 6) & 0x3f)) as u8);
            out.push((0x80 | (cp & 0x3f)) as u8);
        } else {
            out.push((0xf0 | (cp >> 18)) as u8);
            out.push((0x80 | ((cp >> 12) & 0x3f)) as u8);
            out.push((0x80 | ((cp >> 6) & 0x3f)) as u8);
            out.push((0x80 | (cp & 0x3f)) as u8);
        }
    }
}

// DecodeText: a BOM decides; else UTF-8 if it holds the station prefix,
// else UTF-16 LE if that does, else UTF-8.
fn decode_text(d: const u8[:], out: u8[>..]&) {
    out.clear();
    if d.len >= 3 && d[0] == 0xef && d[1] == 0xbb && d[2] == 0xbf { out.append(d[3..]); return; }
    if d.len >= 2 && d[0] == 0xff && d[1] == 0xfe { utf16_to_utf8(d[2..], false, out); return; }
    if d.len >= 2 && d[0] == 0xfe && d[1] == 0xff { utf16_to_utf8(d[2..], true, out); return; }
    if find(d, awc::STATION_PREFIX) >= 0 { out.append(d); return; }
    utf16_to_utf8(d, false, out);
    if find(out, awc::STATION_PREFIX) >= 0 { return; }
    out.clear();
    out.append(d);
}

thread_fn stations_worker(job: StationsJob) {
    let paths = split(job.paths, '\n');
    var data: u8[>..] = [];
    var text: u8[>..] = [];
    var path: u8[>..] = [];
    var packed: u8[>..] = [];
    for it in job.items {
        path.clear();
        fsutil::join(path, job.root, paths[it.archive]);
        if !read_entry(path, it.entry, job.streams, data) { continue; }
        decode_text(data, text);
        if find(text, awc::STATION_PREFIX) < 0 { continue; }
        let stations = awc::parse_station_registry(text);
        for s in stations { format(packed, s.key, "\t", s.display_name, "\n"); }
        if packed.len > 0 { break; }
    }
    qput(StationsDone { gen: job.gen, packed: copy(packed) });
}

// --- songs ---------------------------------------------------------------------

struct SongsJob { gen: i64, root: u8[], archive_path: u8[], items: JobEntry[], streams: carve::ZStream[] }

// PlayableBank: an index row, or (row -1) a nested AWC at offset/size of
// the archive; `key_row` is the index row whose favorites key is BankKey.
struct Playable { row: i64, offset: u64, size: u64, stream_index: i32, payload: i64, stream_count: i32, key_row: i64 }

struct SongFound { gen: i64, hash_b: u32, stream_id: u32, duration_ms: i32, bank: Playable, name: u8[] }
struct SongsProgress { gen: i64, percent: f64, text: u8[..120] }
struct SongsDone { gen: i64, count: i64 }

fn progress(gen: i64, percent: f64, text: const u8[:]) {
    var p = SongsProgress { gen: gen, percent: percent, text: [] };
    p.text.append(text[..min(text.len, 120)]);
    qput(p);
}

// RegisterBank: a 2-stream bank wins, then the smaller of equal counts.
fn register(map: dictionary<u32, Playable>&, id: u32, c: Playable) {
    let existing = map.get(id);
    if !existing { map.insert(id, c); return; }
    let e = existing;
    let better = (c.stream_count == 2 && e.stream_count != 2) || (c.stream_count == e.stream_count && c.size < e.size);
    if better { map.insert(id, c); }
}

fn file_length(path: const u8[:]) -> i64 {
    let info, ok = platform::stat(path);
    return if ok { info.size } else { 0 };
}

// ReadHeader: a compressed entry whole (up to 64 MB), a raw one's first MB.
fn read_header(path: const u8[:], file_len: i64, it: JobEntry, streams: const carve::ZStream[:], out: u8[>..]&) {
    out.clear();
    if !carve::is_raw(it.entry) {
        if it.size <= MAX_NESTED_AWC_BYTES as u64 { read_entry(path, it.entry, streams, out); }
        return;
    }
    let remaining = max(0, file_len - it.entry.offset as i64);
    let want = min(min(HEADER_PROBE_BYTES as u64, it.size), remaining as u64) as i64;
    if want < 16 { return; }
    read_file(path, it.entry.offset as i64, want, out);
}

fn still_open(d: dictionary<u32, bool>&, id: u32) -> bool {
    let v = d.get(id);
    if v { return v; }
    return false;
}

fn scan_nested(path: const u8[:], bank: JobEntry, unresolved: dictionary<u32, bool>&, map: dictionary<u32, Playable>&, left: i64&) {
    let length = bank.size as i64;
    var buf: u8[>..] = [];
    var header: u8[>..] = [];
    var pos: i64 = 0;
    while pos < length {
        let want = min(NESTED_CHUNK_BYTES, length - pos);
        buf.clear();
        let got = read_file(path, bank.entry.offset as i64 + pos, want, buf);
        if got < 16 { return; }
        let misalign = ((bank.entry.offset + pos as u64) & 0xfff) as i64;
        var i = if misalign == 0 { 0 } else { 0x1000 - misalign };
        while i + 4 <= got {
            defer i += 0x1000;
            if buf[i..i + 4] != "ADAT" { continue; }
            let relative = pos + i;
            let available = length - relative;
            if available < 16 { continue; }
            header.clear();
            read_file(path, bank.entry.offset as i64 + relative, NESTED_HEADER_BYTES, header);
            let infos = awc::read_stream_infos(header);
            var wanted = false;
            for inf in infos { if unresolved.contains(inf.id) { wanted = true; } }
            if infos.len == 0 || !wanted { continue; }
            let f, ok = awc::parse(header, available);
            let extent = if ok { f.extent } else { 0 };
            if extent <= 0 || extent > MAX_NESTED_AWC_BYTES { continue; }
            let offset = bank.entry.offset + relative as u64;
            for inf, s in infos {
                if !still_open(unresolved, inf.id) || map.contains(inf.id) { continue; }
                register(map, inf.id, Playable { row: -1, offset: offset, size: extent as u64, stream_index: s as i32,
                                                 payload: inf.payload_bytes, stream_count: infos.len as i32, key_row: bank.row });
                unresolved.insert(inf.id, false);
                left--;
            }
            if left <= 0 { return; }
        }
        pos += NESTED_CHUNK_BYTES;
    }
}

fn bank_map(job: const SongsJob&, path: const u8[:], needed: dictionary<u32, bool>&, map: dictionary<u32, Playable>&) {
    let file_len = file_length(path);
    var nested: i64[>..] = [];
    let total = job.items.len;
    var header: u8[>..] = [];
    for it, done0 in job.items {
        let done = done0 + 1;
        if done % 25 == 0 || done == total {
            progress(job.gen, 10.0 + 30.0 * done / max(1, total),
                     str("Scanning indexed AWC headers ", audioplay::n0(done), "/", audioplay::n0(total), "..."));
        }
        read_header(path, file_len, it, job.streams, header);
        let infos = awc::read_stream_infos(header);
        if infos.len == 0 { continue; }
        if carve::is_raw(it.entry) && it.size >= awc::MIN_BANK_SIZE && infos.len >= 2 && infos.len <= 250 { nested.push(done0); }
        for inf, i in infos {
            if !needed.contains(inf.id) { continue; }
            register(map, inf.id, Playable { row: it.row, offset: it.entry.offset, size: it.size, stream_index: i as i32,
                                             payload: inf.payload_bytes, stream_count: infos.len as i32, key_row: it.row });
        }
    }
    var unresolved = dictionary<u32, bool> {};
    var left: i64 = 0;
    needed.each() { id, v =>
        if !map.contains(id) { unresolved.insert(id, true); left++; }
    };
    if left == 0 || nested.len == 0 { return; }
    for k, n in nested {
        progress(job.gen, 40.0 + 60.0 * (n + 1) / nested.len,
                 str("Scanning nested AWC headers ", audioplay::n0(n + 1), "/", audioplay::n0(nested.len), "..."));
        scan_nested(path, job.items[k], unresolved, map, left);
        if left <= 0 { break; }
    }
}

// The biggest config of each kind among the 64 KB to 64 MB binaries,
// largest first, stopping at one with 500 or more records.
fn best_config<F>(job: const SongsJob&, path: const u8[:], order: const i64[:], out: u8[>..]&) -> i64 {
    var best = 0;
    var data: u8[>..] = [];
    for k in order {
        let it = job.items[k];
        if !read_entry(path, it.entry, job.streams, data) { continue; }
        let n = F(data);
        if n > best {
            best = n;
            out.clear();
            out.append(data);
        }
        if best >= 500 { break; }
    }
    return best;
}

thread_fn songs_worker(job: SongsJob) {
    var path: u8[>..] = [];
    fsutil::join(path, job.root, job.archive_path);
    var order: i64[>..] = [];
    for it, k in job.items {
        if it.binary && it.size >= 64 * 1024 && it.size <= 64 * 1024 * 1024 { order.push(k); }
    }
    stable_sort(order) { a, b => job.items[a].size > job.items[b].size };

    progress(job.gen, 1.0, "Locating game song config...");
    var game_config: u8[>..] = [];
    let song_count = best_config(job, path, order, game_config) { d => awc::parse_song_names(d).len };
    progress(job.gen, 5.0, "Locating music duration table...");
    var music_config: u8[>..] = [];
    let music_count = best_config(job, path, order, music_config) { d => awc::parse_music_records(d).len };
    if song_count == 0 || music_count == 0 { qput(SongsDone { gen: job.gen, count: 0 }); return; }

    let names = awc::parse_song_names(game_config);
    let music = awc::parse_music_records(music_config);
    var music_by_hash = dictionary<u32, awc::RadioMusicRecord> {};
    for m in music { if !music_by_hash.contains(m.hash_b) { music_by_hash.insert(m.hash_b, m); } }
    var needed = dictionary<u32, bool> {};
    var playable = 0;
    for n in names {
        let m = music_by_hash.get(n.hash_b);
        if m { needed.insert(m.stream_id, true); playable++; }
    }
    if playable == 0 { qput(SongsDone { gen: job.gen, count: 0 }); return; }
    progress(job.gen, 10.0, str("Scanning AWC headers for ", audioplay::n0(needed.count), " streams..."));
    var banks = dictionary<u32, Playable> {};
    bank_map(job, path, needed, banks);

    var count = 0;
    for n in names {
        let m = music_by_hash.get(n.hash_b);
        if !m { continue; }
        let b = banks.get(m.stream_id);
        if !b { continue; }
        qput(SongFound { gen: job.gen, hash_b: n.hash_b, stream_id: m.stream_id, duration_ms: m.duration_ms, bank: b,
                         name: copy(n.name) });
        count++;
    }
    progress(job.gen, 100.0, str("Resolved ", audioplay::n0(count), " playable songs."));
    qput(SongsDone { gen: job.gen, count: count });
}
