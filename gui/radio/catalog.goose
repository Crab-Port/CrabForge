// Models/RadioCatalogStore.cs and the catalog half of RadioViewModel.cs:
// the optional, user-supplied radio_catalog.json, matched to the game's
// stations by name, and each matched station's playlist resolved to the
// AWC streams that play it.

import std;
import os;
import dictionary;
import core.platform;
import core.fsutil;
import core.index.game_index;
import core.index.asset_category;
import core.awc.file;
import core.awc.radio_catalog;
import core.awc.radio_metadata;
import gui.game;
import gui.settings;
import gui.audio.text;
import gui.audio.meta_cache;
import gui.radio.types;
namespace radio;

var catalog = awc::RadioCatalogData {};
var catalog_state = 0;            // 0 not tried, 1 loaded, -1 none

// RadioCatalogStore.Get: the user's copy, else one beside the program; once.
fn has_catalog() -> bool {
    if catalog_state == 0 {
        catalog_state = -1;
        let user = settings::read_path("radio_catalog.json");
        var beside: u8[>..] = [];
        var exe: u8[>..] = [];
        if platform::exe_path(exe) {
            var dir = exe.len;
            while dir > 0 && exe[dir - 1] != '/' && exe[dir - 1] != '\\' { dir--; }
            fsutil::join(beside, exe[..max(0, dir - 1)], "radio_catalog.json");
        }
        // The first file that exists is the one tried, as in the C#.
        if file_exists(user) {
            if awc::try_load(catalog, user) { catalog_state = 1; }
        } else if beside.len > 0 && file_exists(beside) {
            if awc::try_load(catalog, beside) { catalog_state = 1; }
        }
    }
    return catalog_state > 0;
}

// The catalog's artist for a song hash, or empty.
fn catalog_artist(hash: u32) -> const u8[:] {
    if !has_catalog() { return text[0..0]; }
    let n = awc::name_by_hash(catalog, hash);
    if n { return catalog.text(n.artist); }
    return text[0..0];
}

// NormalizeName: letters and digits, upper case, without the
// "CORERADIOSTATION" and "RADIO" prefixes.
fn normalize_name(out: u8[>..]&, v: const u8[:]) {
    out.clear();
    for c in v {
        let up = audioplay::fold(c);
        if (up >= 'A' && up <= 'Z') || (up >= '0' && up <= '9') || c >= 0x80 { out.push(up); }
    }
    if starts_with(out, "CORERADIOSTATION") {
        let n = "CORERADIOSTATION".len;
        let rest = str(out[n..]);
        out.clear();
        out.append(rest);
    }
    if starts_with(out, "RADIO") && out.len > 5 {
        let rest = str(out[5..]);
        out.clear();
        out.append(rest);
    }
}

fn match_score(left: const u8[:], right: const u8[:]) -> i64 {
    if left.len < 4 || right.len < 4 { return 0; }
    if left == right { return 1000 + left.len; }
    if find(right, left) >= 0 { return 200 + left.len; }
    if find(left, right) >= 0 { return 200 + right.len; }
    return 0;
}

// MatchCatalogStation: the best-scoring unused catalog station, if it scores 100.
fn match_station(s: Station, used: dictionary<i64, bool>&) -> i64 {
    var display: u8[>..] = [];
    var key: u8[>..] = [];
    normalize_name(display, txt(s.name));
    normalize_name(key, txt(s.key));
    var best: i64 = -1;
    var best_score = 0;
    var cn: u8[>..] = [];
    var ck: u8[>..] = [];
    for cs, i in catalog.stations {
        if used.contains(i) { continue; }
        normalize_name(cn, catalog.text(cs.name));
        normalize_name(ck, catalog.text(cs.key));
        let score = match_score(display, cn) + match_score(key, cn) + match_score(display, ck) + match_score(key, ck);
        if score > best_score {
            best_score = score;
            best = i;
        }
    }
    return if best_score >= 100 { best } else { -1 };
}

// --- ResolveCatalogRow ---------------------------------------------------------

struct Resolved { key_hash: u64, offset: u64, stream_id: u32, archive: Span, ok: bool, ref: Ref, stream_index: i32, size: u64 }

var resolved: Resolved[>..];
// shortcut: keyed by a hash of archive, offset and stream id, the fields
// checked on a hit; a collision resolves the row again.
var resolved_index = dictionary<u64, i64> {};
// Audio index rows by archive path and offset (the C# _audioEntryByLocation).
var audio_by_location = dictionary<u64, i64> {};

fn location_hash(archive: const u8[:], offset: u64) -> u64 {
    var h = audioplay::key_hash(archive);
    return (h ^ offset) * 1099511628211;
}

fn build_audio_locations() {
    audio_by_location.clear();
    for e, r in game::ix.entries {
        if !is_audio_entry(e) { continue; }
        let h = location_hash(index::archive_path(game::ix, e), e.offset);
        if !audio_by_location.contains(h) { audio_by_location.insert(h, r); }
    }
}

fn audio_row_at(archive: const u8[:], offset: u64) -> i64 {
    let r = audio_by_location.get(location_hash(archive, offset));
    if r {
        let e = game::ix.entries[r];
        if e.offset == offset && index::archive_path(game::ix, e) == archive { return r; }
    }
    return -1;
}

fn is_audio_entry(e: index::Entry) -> bool { match e.category { Audio => true, _ => false } }

fn archive_row(path: const u8[:]) -> i32 {
    for a, i in game::ix.archives {
        if game::ix.names[(a.path_at as i64)..a.path_at as i64 + a.path_len] == path { return i as i32; }
    }
    return -1;
}

fn clear_resolved() {
    resolved.clear();
    resolved_index.clear();
}

// The playable AWC at `offset` of `archive` and the stream of `stream_id`
// in it; false when the file or its header cannot be read.
fn resolve_row(archive: const u8[:], offset: u64, stream_id: u32) -> Resolved {
    let h = (location_hash(archive, offset) ^ stream_id) * 1099511628211;
    let at = resolved_index.get(h);
    if at {
        let r = resolved[at];
        if r.offset == offset && r.stream_id == stream_id && txt(r.archive) == archive { return r; }
    }
    var r = resolve_uncached(archive, offset, stream_id);
    r.key_hash = h;
    r.archive = keep(archive);
    resolved_index.insert(h, resolved.len);
    resolved.push(r);
    return r;
}

fn resolve_uncached(archive: const u8[:], offset: u64, stream_id: u32) -> Resolved {
    var fail = Resolved { key_hash: 0, offset: offset, stream_id: stream_id, archive: Span { at: 0, len: 0 }, ok: false,
                          ref: Ref { row: -1, archive: -1, offset: offset, size: 0, name: Span { at: 0, len: 0 } },
                          stream_index: 0, size: 0 };
    // A catalog offset past what a file offset can be is a bad row, not a crash.
    guard game::root.len > 0 && offset < (1 << 62) else { return fail; }
    var path: u8[>..] = [];
    fsutil::join(path, game::root, archive);
    let info, exists = platform::stat(path);
    guard exists else { return fail; }
    let remaining = max(0, info.size - offset as i64);
    let want = min(256 * 1024, remaining);
    guard want >= 16 else { return fail; }
    var header: u8[>..] = [];
    let got = read_file(path, offset as i64, want, header);
    guard got >= 16 else { return fail; }
    let f, ok = awc::parse(header, remaining);
    guard ok else { return fail; }
    let infos = awc::read_stream_infos(header);
    var stream_index = 0;
    if stream_id != 0 && infos.len > 0 {
        for inf, i in infos { if inf.id == stream_id { stream_index = i; break; } }
    }
    var extent: u64 = if f.extent > 0 { f.extent as u64 } else { 0 };
    let size = if stream_index < infos.len && infos[stream_index].payload_bytes >= 1024 { infos[stream_index].payload_bytes as u64 } else { extent };
    guard extent <= 0x7fffffff else { return fail; }
    let row = audio_row_at(archive, offset);
    var ref = Ref { row: row, archive: archive_row(archive), offset: offset, size: extent, name: Span { at: 0, len: 0 } };
    if row >= 0 {
        ref = ref_of_row(row);
    } else {
        guard ref.archive >= 0 else { return fail; }
        var name: u8[>..] = [];
        name.append("station_");
        format_uint(name, offset, 16);
        ref.name = keep(name);
    }
    fail.ok = true;
    fail.ref = ref;
    fail.stream_index = stream_index as i32;
    fail.size = size;
    return fail;
}
