// Models/RadioSongCache.cs: the resolved songs, saved as radio-songs-v1.json
// in System.Text.Json's shape (PascalCase names, compact) and trusted only
// while audio.rpf keeps the length and write time it had.

import std;
import os;
import json;
import core.platform;
import core.fsutil;
import core.carve.kind;
import core.index.game_index;
import core.index.indexer;
import core.world.ordinal;
import gui.game;
import gui.settings;
import gui.audio.text;
import gui.radio.types;
import gui.radio.catalog;
namespace radio;

let SONG_CACHE_FILE = "radio-songs-v1.json";

fn json_string(out: u8[>..]&, s: const u8[:]) { json::format_string(out, s); }

fn json_text_or_null(out: u8[>..]&, s: const u8[:]) {
    if s.len == 0 { out.append("null"); } else { json_string(out, s); }
}

// The archive's length and .NET write-time ticks; false when it is missing.
fn archive_stamp(path: const u8[:]) -> i64, i64, bool {
    let info, ok = platform::stat(path);
    if !ok { return 0, 0, false; }
    return info.size, index::ticks_of(info.mtime_ns), true;
}

fn bank_json(out: u8[>..]&, r: Ref, streams_in_header: i32) {
    out.append("{\"Archive\":");
    json_string(out, ref_archive(r));
    format(out, ",\"Offset\":", r.offset, ",\"Size\":", r.size, ",\"Kind\":");
    if r.row >= 0 {
        let e = game::ix.entries[r.row];
        format(out, world::ord(e.kind), ",\"Sub\":");
        json_string(out, e.sub);
        out.append(",\"Name\":");
        json_string(out, index::name(game::ix, e));
        out.append(",\"Tag\":");
        json_text_or_null(out, e.tag);
        format(out, ",\"Category\":", world::ord(e.category), ",\"Streams\":[");
        for s, i in index::streams_of(game::ix, e) {
            if i > 0 { out.push(','); }
            format(out, "{\"Offset\":", s.offset, ",\"Csize\":", s.csize, ",\"Usize\":", s.usize, "}");
        }
        out.append("]}");
        return;
    }
    format(out, world::ord(carve::Kind.Audio), ",\"Sub\":");
    json_string(out, str(streams_in_header, "st"));
    out.append(",\"Name\":");
    json_string(out, txt(r.name));
    format(out, ",\"Tag\":null,\"Category\":", world::ord(index::Category.Audio), ",\"Streams\":[]}");
}

// SaveSongCache: nothing is written when there is no audio.rpf or no song.
fn save_song_cache(archive: const u8[:], list: const Song[:]) {
    guard archive.len > 0 && list.len > 0 else { return; }
    var path: u8[>..] = [];
    fsutil::join(path, game::root, archive);
    let length, ticks, ok = archive_stamp(path);
    guard ok else { return; }
    var out: u8[>..] = [];
    out.append("{\"Version\":1,\"Archive\":");
    json_string(out, archive);
    format(out, ",\"ArchiveLength\":", length, ",\"ArchiveStampTicks\":", ticks, ",\"Songs\":[");
    for s, i in list {
        if i > 0 { out.push(','); }
        out.append("{\"Name\":");
        json_string(out, txt(s.name));
        out.append(",\"Artist\":");
        json_text_or_null(out, txt(s.artist));
        format(out, ",\"HashB\":", s.hash_b, ",\"StreamId\":", s.stream_id, ",\"DurationMs\":", s.duration_ms,
               ",\"SizeBytes\":", s.size_bytes, ",\"Archive\":");
        json_string(out, txt(s.archive));
        out.append(",\"BankKey\":");
        json_string(out, txt(s.bank_key));
        format(out, ",\"StreamIndex\":", s.stream_index, ",\"Bank\":");
        bank_json(out, s.bank, s.bank_streams);
        out.push('}');
    }
    out.append("]}");
    settings::save(SONG_CACHE_FILE, out);
}

fn delete_song_cache() {
    let p = settings::write_path(SONG_CACHE_FILE);
    if file_exists(p) { delete_file(p); }
    let old = settings::read_path(SONG_CACHE_FILE);
    if file_exists(old) && old != p { delete_file(old); }
}

fn member_text(n: json::Node?, key: const u8[:]) -> const u8[:] {
    let s, ok = json::as_string(json::member(n, key));
    return s;
}

fn member_int(n: json::Node?, key: const u8[:]) -> i64 {
    let v, ok = json::as_i64(json::member(n, key));
    return v;
}

// The row of the entry at `offset` of `archive`, or -1.
fn row_at(archive: const u8[:], offset: u64) -> i64 {
    for a in game::ix.archives {
        if game::ix.names[(a.path_at as i64)..a.path_at as i64 + a.path_len] != archive { continue; }
        for k in a.first_entry..a.first_entry + a.entry_count {
            if game::ix.entries[k].offset == offset { return k; }
        }
    }
    return -1;
}

// TryLoadSongsFromCache's reading half: the cached songs, when the cache is
// version 1, was saved for `archive`, and audio.rpf has not changed since.
fn load_song_cache(archive: const u8[:], out: Song[>..]&) -> bool {
    out.clear();
    var data: u8[>..] = [];
    guard settings::load(SONG_CACHE_FILE, data) else { return false; }
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(data, doc, decoded);
    guard root else { return false; }
    guard member_int(root, "Version") == 1 else { return false; }
    guard audioplay::ci_equal(member_text(root, "Archive"), archive) else { return false; }
    var path: u8[>..] = [];
    fsutil::join(path, game::root, archive);
    let length, ticks, exists = archive_stamp(path);
    guard exists && member_int(root, "ArchiveLength") == length && member_int(root, "ArchiveStampTicks") == ticks else { return false; }
    let list = json::member(root, "Songs");
    guard list else { return false; }
    json::each(list) { s =>
        let bank = json::member(s, "Bank");
        if bank {
            let bank_archive = member_text(bank, "Archive");
            let offset = member_int(bank, "Offset") as! u64;
            let row = row_at(bank_archive, offset);
            var ref = Ref { row: row, archive: archive_row(bank_archive), offset: offset,
                            size: member_int(bank, "Size") as! u64, name: Span { at: 0, len: 0 } };
            if row < 0 { ref.name = keep(member_text(bank, "Name")); }
            if row >= 0 || ref.archive >= 0 {
                let name = member_text(s, "Name");
                let entry_archive = ref_archive(ref);
                let song_archive = member_text(s, "Archive");
                var key: u8[>..] = [];
                let cached_key = member_text(s, "BankKey");
                if trim(cached_key).len == 0 { ref_key(key, ref); } else { key.append(cached_key); }
                out.push(Song {
                    name: keep(name), display: keep(awc::format_station_name(name)), artist: keep(member_text(s, "Artist")),
                    hash_b: member_int(s, "HashB") as! u32, stream_id: member_int(s, "StreamId") as! u32,
                    duration_ms: member_int(s, "DurationMs") as! i32, size_bytes: member_int(s, "SizeBytes") as! u64,
                    archive: keep(if trim(song_archive).len == 0 { entry_archive } else { song_archive }),
                    bank_key: keep(key), bank: ref, stream_index: member_int(s, "StreamIndex") as! i32, bank_streams: 0,
                });
            }
        }
    };
    return true;
}
