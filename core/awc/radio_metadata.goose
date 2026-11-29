// Radio metadata: station names from the registry text, song and artist
// names from the indexed game config, music records from the config blob,
// and the radio-bank classification of AWCs.

import std;
import regex;
import dictionary;
import core.bytes;
import core.hashing.joaat;
import core.awc.file;
namespace awc;

let STATION_PREFIX = "Core.RadioStation.";
let MIN_BANK_SIZE: u64 = 30 << 20;
let MAX_MUSIC_STREAMS = 250;
let CONFIG_MAGIC: u32 = 0x045A88EA;

struct RadioStation { key: u8[], display_name: u8[] }
struct RadioSongName { hash_b: u32, sound_record_index: i32, name: u8[] }
struct RadioArtist { hash: u32, sound_record_index: i32, name: u8[] }
struct RadioMusicRecord { hash_a: u32, hash_b: u32, stream_id: u32, duration_ms: i32, config_id: u16 }
struct IndexedConfigRecord { key: u32, data_offset: i64, length: i64, kind: u8 }

enum RadioBankKind { Music, Mix, Host }

fn parse_station_registry(text: const u8[:]) -> RadioStation[>..] {
    var stations: RadioStation[>..] = [];
    if text.len == 0 { return stations; }
    let re = regex::compile("Core\\.RadioStation\\.([A-Za-z0-9_]+)");
    var seen = dictionary<const u8[:], bool> {};
    regex::each_captures(re, text) { c =>
        let key = text[c.slots[0]..c.slots[1]];
        if seen.insert(key, true) {
            stations.push(RadioStation { key: key, display_name: format_station_name(text[c.slots[2]..c.slots[3]]) });
        }
    };
    return stations;
}

fn is_name_separator(c: u8) -> bool { c == '_' || c == '-' || c == '.' }

fn format_station_name(identifier: const u8[:]) -> u8[>..] {
    var sb: u8[>..] = [];
    if trim(identifier).len == 0 { return sb; }
    var start = 0;
    for i in identifier.len + 1 {
        if i == identifier.len || is_name_separator(identifier[i]) {
            if i > start {
                if sb.len > 0 { sb.push(' '); }
                append_token(sb, identifier[start..i]);
            }
            start = i + 1;
        }
    }
    return sb;
}

fn is_preserved_acronym(token: const u8[:]) -> bool {
    var upper: u8[..8] = [];
    if token.len > upper.cap { return false; }
    upper.append(token);
    to_upper(upper);
    for a in ["FM", "AM", "DJ", "HD", "TV", "MC", "VIP", "USA", "UK"] {
        if upper == a { return true; }
    }
    return false;
}

fn append_token(sb: u8[>..]&, token: const u8[:]) {
    if token.len == 0 { return; }
    let at = sb.len;
    sb.append(token);
    if is_preserved_acronym(token) {
        to_upper(sb[at..]);
        return;
    }
    var all_upper = true;
    var all_lower = true;
    for c in token {
        if c >= 'a' && c <= 'z' { all_upper = false; }
        if c >= 'A' && c <= 'Z' { all_lower = false; }
    }
    if !all_upper && !all_lower { return; }
    to_upper(sb[at..at + 1]);
    to_lower(sb[at + 1..]);
}

fn classify(size: u64, stream_count: i64, group: AudioGroup) -> RadioBankKind, bool {
    if stream_count < 2 || stream_count > MAX_MUSIC_STREAMS { return RadioBankKind.Music, false; }
    let kind = if stream_count == 2 { RadioBankKind.Mix } else { RadioBankKind.Music };
    if size >= MIN_BANK_SIZE { return kind, true; }
    let music_group = group == AudioGroup.MusicAndStreams || group == AudioGroup.MultichannelStems;
    return kind, music_group;
}

// --- host voice banks ---------------------------------------------------------

// char.IsLetterOrDigit for ASCII. Every byte of a non-ASCII character counts
// as a letter and is kept as it is, without case folding: the game's station
// names are ASCII, so only hand-typed labels can hold such characters.
fn is_label_char(c: u8) -> bool {
    (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c >= 0x80
}

fn lower_ascii(c: u8) -> u8 { if c >= 'A' && c <= 'Z' { c + 32 } else { c } }

// IndexOf(needle, from, OrdinalIgnoreCase) for an ASCII needle, or -1.
fn find_ascii_ci(text: const u8[:], needle: const u8[:], from: i64) -> i64 {
    var at = from;
    while at + needle.len <= text.len {
        var k = 0;
        while k < needle.len && lower_ascii(text[at + k]) == lower_ascii(needle[k]) { k++; }
        if k == needle.len { return at; }
        at++;
    }
    return -1;
}

fn contains_ascii_ci(text: const u8[:], needle: const u8[:]) -> bool { find_ascii_ci(text, needle, 0) >= 0 }

// HasWord: `word` with no letter or digit right before or after it.
fn has_word(text: const u8[:], word: const u8[:]) -> bool {
    var at = find_ascii_ci(text, word, 0);
    while at >= 0 {
        let end = at + word.len;
        let starts = at == 0 || !is_label_char(text[at - 1]);
        let ends = end == text.len || !is_label_char(text[end]);
        if starts && ends { return true; }
        at = find_ascii_ci(text, word, end);
    }
    return false;
}

// LooksLikeHostVoiceLabel: user labels such as "Example FM Host Voice Lines"
// name voice-line banks that are deliberately outside the song catalog.
fn looks_like_host_voice_label(label: const u8[:]) -> bool {
    return has_word(label, "host") || contains_ascii_ci(label, "voice line") || contains_ascii_ci(label, "voice-line") ||
           contains_ascii_ci(label, "voiceline") || contains_ascii_ci(label, "dj voice");
}

// LooksLikeHostCandidate: the loose shape of an unlabeled dialogue or voice
// bank that may be a station's host pool; a label still decides.
fn looks_like_host_candidate(stream_count: i64, group: AudioGroup) -> bool {
    return stream_count >= 50 && stream_count <= 500 &&
           (group == AudioGroup.DialogueAndVoice || group == AudioGroup.LargeSfxBanks);
}

// LooksLikeHostAnchorShape: the unassigned-host shortlist, large-SFX banks
// of 5-30 MiB with 50-500 streams of at most 10 s.
fn looks_like_host_anchor_shape(size: u64, stream_count: i64, group: AudioGroup, max_track_seconds: f32) -> bool {
    return stream_count >= 50 && stream_count <= 500 && group == AudioGroup.LargeSfxBanks &&
           size >= (5 << 20) && size <= (30 << 20) && max_track_seconds <= 10.0;
}

// NormalizeLabelToken: letters and digits only, lower case.
fn normalize_label_token(out: u8[>..]&, value: const u8[:]) {
    out.clear();
    for c in value { if is_label_char(c) { out.push(lower_ascii(c)); } }
}

// LabelTargetsStation: "Example FM Host Voice Lines" belongs to "Example FM".
fn label_targets_station(label: const u8[:], station: const u8[:]) -> bool {
    var s: u8[>..] = [];
    normalize_label_token(s, station);
    if s.len == 0 { return false; }
    var l: u8[>..] = [];
    normalize_label_token(l, label);
    return starts_with(l, s);
}

fn try_parse_indexed_config(data: const u8[:]) -> IndexedConfigRecord[>..], bool {
    var records: IndexedConfigRecord[>..] = [];
    if data.len < 32 { return records, false; }
    let family = bytes::u32le(data, 0);
    let size: i64 = bytes::u32le(data, 4);
    if family > 65535 || size < 5 || size > data.len - 28 { return records, false; }
    if bytes::u32le(data, 8) != CONFIG_MAGIC { return records, false; }

    let index_at = 8 + size;
    if index_at + 20 > data.len { return records, false; }
    if bytes::u32le(data, index_at) != 4 || bytes::u32le(data, index_at + 4) != 0
        || bytes::u32le(data, index_at + 8) != 4 || bytes::u32le(data, index_at + 12) != 0 {
        return records, false;
    }

    let count: i64 = bytes::i32le(data, index_at + 16);
    if count <= 0 || count > (data.len - index_at - 20) / 8 { return records, false; }

    var offsets: i64[>..] = [];
    for i in count {
        let offset: i64 = bytes::u32le(data, index_at + 20 + i * 8 + 4) as! i32;
        if offset < 4 || offset >= size { return records, false; }
        offsets.push(offset);
    }
    var sorted = copy(offsets);
    sort(sorted);
    if sorted[0] != 4 { return records, false; }
    // Strictly increasing offsets, so each record runs to the next one (or to size).
    for i in count {
        let end = if i + 1 < count { sorted[i + 1] } else { size };
        if end <= sorted[i] { return records, false; }
    }

    for offset, i in offsets {
        let k, found = binary_search(sorted, offset);
        let end = if k + 1 < count { sorted[k + 1] } else { size };
        let length = end - offset;
        let data_offset = 8 + offset;
        if data_offset + length > data.len { records.clear(); return records, false; }
        records.push(IndexedConfigRecord { key: bytes::u32le(data, index_at + 20 + i * 8), data_offset: data_offset,
                                           length: length, kind: data[data_offset] });
    }
    return records, true;
}

// The name at span[start..] up to its NUL, decoded as Encoding.ASCII did
// (bytes above 0x7F become '?'); false where the C# skipped it.
fn config_name(span: const u8[:], start: i64) -> u8[>..], bool {
    var name: u8[>..] = [];
    let end = position(span[start..], 0);
    if end <= 1 { return name, false; }
    for c in span[start..start + end] { name.push(if c > 0x7F { '?' } else { c }); }
    for c in name {
        if c < 0x20 || c > 0x7E { return name, false; }
    }
    return name, true;
}

fn parse_song_names(game_config: const u8[:]) -> RadioSongName[>..] {
    var result: RadioSongName[>..] = [];
    let records, ok = try_parse_indexed_config(game_config);
    if !ok { return result; }
    var seen = dictionary<u32, bool> {};
    for r in records {
        if r.kind != 12 || r.length < 20 { continue; }
        let span = game_config[r.data_offset..r.data_offset + r.length];
        let name, named = config_name(span, 12);
        if !named { continue; }
        let hash = hashing::joaat(name);
        if !seen.insert(hash, true) { continue; }
        var sound_record: i32 = 0;
        if span.len >= 16 && bytes::u32le(span, span.len - 12) == 1 && bytes::u32le(span, span.len - 4) == 0 {
            sound_record = bytes::u32le(span, span.len - 8) as! i32;
        }
        result.push(RadioSongName { hash_b: hash, sound_record_index: sound_record, name: copy(name) });
    }
    return result;
}

fn parse_artist_names(game_config: const u8[:]) -> RadioArtist[>..] {
    var result: RadioArtist[>..] = [];
    let records, ok = try_parse_indexed_config(game_config);
    if !ok { return result; }
    var seen = dictionary<u32, bool> {};
    for r in records {
        if r.kind != 7 || r.length < 20 { continue; }
        let span = game_config[r.data_offset..r.data_offset + r.length];
        let name, named = config_name(span, 5);
        if !named { continue; }
        let hash = hashing::joaat(name);
        if !seen.insert(hash, true) { continue; }
        let sound_record = bytes::u32le(span, span.len - 4) as! i32;
        result.push(RadioArtist { hash: hash, sound_record_index: sound_record, name: copy(name) });
    }
    return result;
}

fn parse_music_records(data: const u8[:]) -> RadioMusicRecord[>..] {
    var result: RadioMusicRecord[>..] = [];
    var seen = dictionary<u32, bool> {};
    var at = 4;
    while at + 24 <= data.len {
        var found = find(data[at..], "\x0C\x01");
        if found < 0 { break; }
        found += at;
        at = found + 2;

        if found < 4 || found + 20 > data.len
            || !bytes::starts_with_at(data, found + 4, "\x02\x00\x0C\x00")
            || !bytes::starts_with_at(data, found + 16, "\x00\x00\x02\x23") {
            continue;
        }
        let duration = bytes::u32le(data, found - 4);
        if duration < 20000 || duration > 2000000 { continue; }
        let hash_b = bytes::u32le(data, found + 12);
        if !seen.insert(hash_b, true) { continue; }

        result.push(RadioMusicRecord {
            hash_a: bytes::u32le(data, found + 8),
            hash_b: hash_b,
            stream_id: hash_b & 0x1FFFFFFF,
            duration_ms: duration as i32,
            config_id: bytes::u16le(data, found + 2),
        });
        at = found + 46;
    }
    return result;
}

fn label(kind: RadioBankKind) -> const u8[:] {
    match kind {
        Mix => "Two-Stream Mix",
        Host => "Host / Voice",
        Music => "Music Bank",
    }
}

// `known` false stands for the C#'s null kind: every radio bank.
fn description(kind: RadioBankKind, known: bool) -> const u8[:] {
    if !known { return "Every radio music bank, mix, and host candidate"; }
    match kind {
        Music => "Multi-track radio music banks (3-250 streams)",
        Mix => "Two-stream radio remix / DJ banks",
        Host => "Unlabeled host-shaped voice banks: 5-30 MiB, 50-500 streams, short clips",
    }
}
