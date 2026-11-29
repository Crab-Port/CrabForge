// The radio view's rows: banks, stations, songs and station playlist
// tracks, each a fixed-size struct whose text lives in the shared pool
// `radio::text` (rebuilt with the rows that use it).

import std;
import core.index.game_index;
import core.index.asset_category;
import core.carve.kind;
import core.awc.radio_metadata;
import gui.game;
import gui.audio.meta_cache;
import gui.audio.tags;
import gui.audio.text;
namespace radio;

struct Span { at: i64, len: i64 }

var text: u8[>..];

fn keep(s: const u8[:]) -> Span {
    let at = text.len;
    text.append(s);
    return Span { at: at, len: s.len };
}

fn txt(s: Span) -> const u8[:] { text[s.at..s.at + s.len] }

// A playable AWC: an index row, or (row -1) a raw AWC nested in a bank or
// found from the catalog, named `name` ("song_<hex>", "station_<hex>").
struct Ref { row: i64, archive: i32, offset: u64, size: u64, name: Span }

fn ref_of_row(row: i64) -> Ref {
    let e = game::ix.entries[row];
    Ref { row: row, archive: e.archive, offset: e.offset, size: e.size, name: Span { at: 0, len: 0 } }
}

// The entry to read for a ref: the index's own, or a raw one.
fn ref_entry(r: Ref) -> index::Entry {
    if r.row >= 0 { return game::ix.entries[r.row]; }
    index::Entry { archive: r.archive, offset: r.offset, size: r.size, kind: carve::Kind.Audio,
                   category: index::Category.Audio, stream_count: 0, .. }
}

// RowItem.Name: index::display, or the synthetic name.
fn ref_name(out: u8[>..]&, r: Ref) {
    if r.row >= 0 { out.append(index::display(game::ix, game::ix.entries[r.row])); return; }
    out.append(txt(r.name));
}

fn ref_archive(r: Ref) -> const u8[:] {
    if r.archive < 0 || r.archive >= game::ix.archives.len { return text[0..0]; }
    let a = game::ix.archives[r.archive];
    return game::ix.names[(a.path_at as i64)..a.path_at as i64 + a.path_len];
}

fn ref_key(out: u8[>..]&, r: Ref) { audioplay::key_of(out, ref_archive(r), r.offset); }

struct Bank {
    row: i64,
    kind: awc::RadioBankKind,
    meta: audioplay::Meta,
    tags: audioplay::Tags,
    display: Span,
    label: Span,               // CustomLabel: the raw label, shown or not
    mark: bool,
}

struct Station { key: Span, name: Span, bank_count: i64, song_count: i64, track_count: i64 }

fn has_links(s: Station) -> bool { s.bank_count > 0 || s.song_count > 0 || s.track_count > 0 }

struct Song {
    name: Span,                // the native name; DisplayName formats it
    display: Span,
    artist: Span,
    hash_b: u32,
    stream_id: u32,
    duration_ms: i32,
    size_bytes: u64,
    archive: Span,
    bank_key: Span,
    bank: Ref,
    stream_index: i32,
    bank_streams: i32,         // the bank's stream count, for the cache's "Sub"
}

struct Track {
    number: i32,
    title: Span,
    artist: Span,
    kind: Span,                // "Song", "Chatter" or "Ad"
    duration_ms: i32,
    size_bytes: u64,
    archive: Span,
    bank: Ref,
    playable: bool,
    stream_id: u32,
    stream_index: i32,
    chatter: bool,
}

fn dash_or(s: const u8[:]) -> const u8[:] { if trim(s).len == 0 { "-" } else { s } }

fn song_size_text(b: u64) -> u8[>..] {
    if b > 0 { return audioplay::size_text(b); }
    var s: u8[>..] = [];
    s.push('-');
    return s;
}

// RadioSongItem.StreamText: "0x" and the id in eight upper-case hex digits.
fn stream_text(out: u8[>..]&, id: u32) {
    out.append("0x");
    var hex: u8[>..] = [];
    format_uint(hex, id, 16, 8, '0');
    to_upper(hex);
    out.append(hex);
}
