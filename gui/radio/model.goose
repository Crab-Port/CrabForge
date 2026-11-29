// RadioViewModel.cs: radio banks (big AWCs the meta cache classifies as
// music banks or two-stream mixes), the game's station registry, native
// songs resolved to streams, and, with a user catalog, each station's
// playlist. The page is gui/pages/radio.goose.
//
// The C# radio queue (PlayStation, chatter/ad interleaving, shuffle, next
// and previous) has no control in MainWindow.axaml, so it is not ported;
// IsRadioPlaying is always false there and its StopRadio calls do nothing.

import std;
import os;
import dictionary;
import core.fsutil;
import core.carve.carver;
import core.index.game_index;
import core.index.asset_category;
import core.carve.kind;
import core.awc.file;
import core.awc.decoder;
import core.awc.radio_metadata;
import core.awc.radio_catalog;
import core.world.ordinal;
import gui.game;
import gui.icons;
import gui.stores.favorites;
import gui.audio.text;
import gui.audio.tags;
import gui.audio.meta_cache;
import gui.audio.player;
import gui.radio.types;
import gui.radio.catalog;
import gui.radio.song_cache;
import gui.radio.songs;
namespace radio;

let GROUP_ALL = 0;
let GROUP_MUSIC = 1;
let GROUP_MIX = 2;
let GROUP_HOSTS = 3;
let GROUP_SONGS = 4;
let GROUP_NAMES = ["All Banks", "Music Banks", "Mixes", "Unassigned Host Banks", "All Songs"];

let SORT_OPTIONS = ["Size (Largest)", "Tracks (Most)", "Name", "Offset (Clusters)"];
let SORT_SIZE = 0;
let SORT_TRACKS = 1;
let SORT_NAME = 2;
let SORT_OFFSET = 3;

// Station playlist columns, the keys SortStationBy takes.
let COL_NUMBER = 0;
let COL_TITLE = 1;
let COL_ARTIST = 2;
let COL_KIND = 3;
let COL_DURATION = 4;
let COL_SIZE = 5;
let COL_ARCHIVE = 6;
let KIND_OPTIONS = ["All", "Songs Only", "Host Lines", "Chatter & Ads"];
let KIND_SONGS = 1;
let KIND_HOSTS = 2;
let KIND_CHATTER = 3;

var banks: Bank[>..];
var bank_view: i64[>..];
var selected_bank: i64 = -1;
var bank_anchor: i64 = -1;

var stations: Station[>..];
var station_view: i64[>..];
var selected_station: i64 = -1;
// Per station: its catalog station (-1 none); its catalog playlist, a run of
// `cat_tracks` (-1 not built); its host lines, a run of `host_tracks`; the
// two merged and numbered, a run of `merged_tracks` (-1 not built, the C#
// _stationTracksByStation); its linked songs, a run of `station_songs`.
var station_cat: i64[>..];
var cat_at: i64[>..];
var cat_len: i64[>..];
var host_at: i64[>..];
var host_len: i64[>..];
var merged_at: i64[>..];
var merged_len: i64[>..];
var station_songs_at: i64[>..];
var station_songs_len: i64[>..];
var cat_tracks: Track[>..];
var host_tracks: Track[>..];
var merged_tracks: Track[>..];
var station_songs: i64[>..];
var host_loaded = false;
// Audio index rows by the hash of their favorites key (the C# _audioEntryByKey).
var audio_by_key = dictionary<u64, i64> {};

var songs: Song[>..];
var song_view: i64[>..];
var selected_song: i64 = -1;
var songs_by_stream = dictionary<u32, i64> {};
var songs_by_hash = dictionary<u32, i64> {};
// Songs of each bank (by bank key hash), runs of `bank_songs` in stream order.
var bank_song_runs = dictionary<u64, Span> {};
var bank_songs: i64[>..];

var playlist: Track[>..];           // _stationTracksFull
var playlist_view: i64[>..];
var selected_track: i64 = -1;

var group = GROUP_ALL;
var counts: i64[5] = [0; 5];
var songs_mode = false;
var playlist_mode = false;
var suppress_station_clear = false;

var search: u8[..256] = [];
var search_applied: u8[..256] = [];
var search_due = 0.0;
var station_search: u8[..256] = [];
var song_search: u8[..256] = [];
var sort_by = SORT_SIZE;
var only_untagged = false;
var station_sort = COL_NUMBER;
var station_desc = false;
var station_kind = 0;

var list_info: u8[>..];
var song_info: u8[>..];
var song_scan_status: u8[>..];
var song_scan_progress = 0.0;
var scan_status: u8[>..];
var station_filter_hint: u8[>..];
var station_playlist_info: u8[>..];
var station_filter_empty = false;

var loaded_generation = -1;
var stations_loaded = false;
var stations_gen: i64 = 0;
var stations_thread: i64 = -1;
var songs_loaded = false;
var songs_from_cache = false;
var songs_gen: i64 = 0;
var songs_thread: i64 = -1;
var loading_songs = false;
var force_song_rescan = false;
var found: SongFound[>..];
var tags_seen: i64 = -1;
var meta_seen = 0;
var label_seen = 0;

// What the preview should select once it has decoded (MainViewModel's
// _pendingSongStreamId and _pendingStationTrack).
var pending_song: u32 = 0;
var pending_track: i64 = -1;

fn init_text() {
    if text.len == 0 { text.push(0); }
}

fn bank_entry(b: Bank) -> index::Entry { game::ix.entries[b.row] }

fn bank_key(out: u8[>..]&, b: Bank) {
    let e = bank_entry(b);
    audioplay::key_of(out, index::archive_path(game::ix, e), e.offset);
}

fn station_name(i: i64) -> const u8[:] { txt(stations[i].name) }
fn selected_station_name() -> const u8[:] { if selected_station >= 0 { station_name(selected_station) } else { "Station" } }

fn kind_text(b: Bank) -> const u8[:] { awc::label(b.kind) }
fn type_text(b: Bank) -> const u8[:] {
    match b.kind {
        Mix => "2-Stream Mix",
        Host => if b.meta.group == awc::AudioGroup.LargeSfxBanks { "Host / Large SFX" } else { "Host / Dialogue" },
        Music => "Music",
    }
}

fn tracks_text(m: audioplay::Meta) -> u8[>..] {
    if m.stream_count > 0 { return audioplay::n0(m.stream_count); }
    var s: u8[>..] = [];
    s.push('-');
    return s;
}

fn group_tip(node: i64) -> const u8[:] {
    match node {
        GROUP_MUSIC => awc::description(awc::RadioBankKind.Music, true),
        GROUP_MIX => awc::description(awc::RadioBankKind.Mix, true),
        GROUP_HOSTS => awc::description(awc::RadioBankKind.Host, true),
        GROUP_SONGS => "Every native song resolved to a playable AWC stream",
        _ => awc::description(awc::RadioBankKind.Music, false),
    }
}

fn group_glyph(node: i64) -> const u8[:] {
    match node {
        GROUP_MUSIC => icons::MUSIC,
        GROUP_MIX => icons::LAYERS,
        GROUP_HOSTS => icons::MIC,
        GROUP_SONGS => icons::RADIO,
        _ => icons::HEADPHONES,
    }
}

fn is_audio(e: index::Entry) -> bool { match e.category { Audio => true, _ => false } }
fn is_binary(e: index::Entry) -> bool { match e.category { Binary => true, _ => false } }
fn is_ui_text(e: index::Entry) -> bool {
    let text_kind = match e.kind { Text => true, _ => false };
    let ui = match e.category { UiText => true, _ => false };
    return text_kind && ui;
}

// NeedsRadioMeta: the big audio banks, and every audio entry of an audio.rpf
// (where host voice banks live).
fn needs_radio_meta(e: index::Entry) -> bool {
    return is_audio(e) &&
           (e.size >= awc::MIN_BANK_SIZE || audioplay::ci_equal(audioplay::file_name(index::archive_path(game::ix, e)), "audio.rpf"));
}

fn radio_meta_rows(out: i64[>..]&) {
    for e, r in game::ix.entries { if needs_radio_meta(e) { out.push(r); } }
}

// --- Activate ------------------------------------------------------------------

fn reset_all() {
    songs_gen++;
    stations_gen++;
    banks.clear();
    bank_view.clear();
    stations.clear();
    station_view.clear();
    clear_station_runs();
    songs.clear();
    song_view.clear();
    playlist.clear();
    playlist_view.clear();
    cat_tracks.clear();
    reset_host_state();
    station_songs.clear();
    bank_songs.clear();
    songs_by_stream.clear();
    songs_by_hash.clear();
    bank_song_runs.clear();
    clear_resolved();
    found.clear();
    text.clear();
    init_text();
    stations_loaded = false;
    songs_loaded = false;
    songs_from_cache = false;
    loading_songs = false;
    playlist_mode = false;
    selected_bank = -1;
    selected_station = -1;
    selected_song = -1;
    selected_track = -1;
    station_playlist_info.clear();
}

fn clear_station_runs() {
    station_cat.clear();
    cat_at.clear();
    cat_len.clear();
    host_at.clear();
    host_len.clear();
    merged_at.clear();
    merged_len.clear();
    station_songs_at.clear();
    station_songs_len.clear();
    for s in stations {
        station_cat.push(-1);
        cat_at.push(-1);
        cat_len.push(0);
        host_at.push(0);
        host_len.push(0);
        merged_at.push(-1);
        merged_len.push(0);
        station_songs_at.push(0);
        station_songs_len.push(0);
    }
}

// The merged playlists are built again on next use (the C# replacing
// _stationTracksByStation with an empty dictionary).
fn clear_merged() {
    merged_tracks.clear();
    for &m in merged_at { m = -1; }
    for &n in merged_len { n = 0; }
}

// ResetHostState.
fn reset_host_state() {
    host_tracks.clear();
    for &h in host_len { h = 0; }
    clear_merged();
    audio_by_key.clear();
    host_loaded = false;
}

fn activate() {
    init_text();
    if game::ix.entries.len == 0 {
        reset_all();
        update_group_counts();
        station_filter_empty = false;
        station_filter_hint.clear();
        list_info.clear();
        list_info.append("0 banks");
        song_info.clear();
        song_info.append("No songs loaded yet.");
        return;
    }
    audioplay::ensure_meta();
    if loaded_generation != game::generation {
        reset_all();
        build_all_banks();
        loaded_generation = game::generation;
        meta_seen = audioplay::meta_version;
        update_group_counts();
        apply_filter();
        if songs_mode { apply_song_filter(); }
    }
    if !audioplay::scanning && !songs_from_cache && count_uncached() > 0 { scan_missing(false); }
    if !stations_loaded { ensure_stations(); }
    ensure_songs_loaded();
}

fn count_uncached() -> i64 {
    var rows: i64[>..] = [];
    radio_meta_rows(rows);
    return audioplay::count_uncached(rows);
}

// Rescan: the song cache goes, songs and headers are scanned again.
fn rescan() {
    delete_song_cache();
    force_song_rescan = true;
    songs_gen++;
    loading_songs = false;
    songs_loaded = false;
    songs_from_cache = false;
    songs.clear();
    song_view.clear();
    selected_song = -1;
    songs_by_stream.clear();
    songs_by_hash.clear();
    bank_song_runs.clear();
    bank_songs.clear();
    station_songs.clear();
    cat_tracks.clear();
    for k in cat_at.len { cat_at[k] = -1; cat_len[k] = 0; station_songs_len[k] = 0; }
    clear_merged();
    playlist.clear();
    playlist_view.clear();
    station_playlist_info.clear();
    selected_track = -1;
    update_group_counts();
    apply_song_filter();
    update_station_bank_counts();
    ensure_songs_loaded();
    if !audioplay::scanning { scan_missing(true); }
}

fn build_all_banks() {
    let keep_row = if selected_bank >= 0 { banks[selected_bank].row } else { -1 };
    banks.clear();
    audio_by_key.clear();
    var key: u8[>..] = [];
    for e, r in game::ix.entries {
        if !is_audio(e) { continue; }
        key.clear();
        audioplay::entry_key(key, e);
        audio_by_key.insert(audioplay::key_hash(key), r);
        let m, cached = audioplay::meta_get(key, e.size);
        let kind, ok = awc::classify(e.size, m.stream_count, m.group);
        if !ok && !awc::looks_like_host_candidate(m.stream_count, m.group) { continue; }
        banks.push(Bank { row: r, kind: if ok { kind } else { awc::RadioBankKind.Host }, meta: m, tags: audioplay::Tags { .. },
                          display: Span { at: 0, len: 0 }, label: Span { at: 0, len: 0 }, mark: false });
    }
    selected_bank = -1;
    for b, i in banks { if b.row == keep_row { selected_bank = i; } }
    sync_bank_tags();
    update_station_bank_counts();
}

fn sync_bank_tags() {
    var key: u8[>..] = [];
    var shown: u8[>..] = [];
    var raw: u8[>..] = [];
    for &b in banks {
        key.clear();
        bank_key(key, b);
        let name = index::display(game::ix, bank_entry(b));
        b.tags = audioplay::sync_tags(key, name, shown, raw);
        b.display = keep(shown);
        b.label = keep(raw);
    }
    tags_seen = audioplay::tags_stamp();
}

fn scan_missing(force: bool) {
    guard game::root.len > 0 else { return; }
    var rows: i64[>..] = [];
    radio_meta_rows(rows);
    guard rows.len > 0 else { return; }
    if audioplay::scan_start(rows, force, audioplay::SCAN_RADIO) {
        scan_status.clear();
        format(scan_status, "Scanning headers for ", audioplay::n0(rows.len), " radio candidate banks...");
        game::set_status(scan_status);
    }
}

fn update_group_counts() {
    var music = 0;
    var mix = 0;
    var hosts = 0;
    for b in banks {
        match b.kind {
            Mix => { mix++; },
            Host => { if is_unassigned_host_bank(b) { hosts++; } },
            Music => { music++; },
        }
    }
    counts[GROUP_ALL] = banks.len;
    counts[GROUP_MUSIC] = music;
    counts[GROUP_MIX] = mix;
    counts[GROUP_HOSTS] = hosts;
    counts[GROUP_SONGS] = song_source_len();
}

fn has_custom_label(b: Bank) -> bool { trim(txt(b.label)).len > 0 }

// IsUnassignedHostBank: a host-shaped bank nobody has labeled yet.
fn is_unassigned_host_bank(b: Bank) -> bool {
    let host = match b.kind { Host => true, _ => false };
    return host && !has_custom_label(b) &&
           awc::looks_like_host_anchor_shape(bank_entry(b).size, b.meta.stream_count, b.meta.group, b.meta.max_track_seconds);
}

// --- per frame -------------------------------------------------------------------

fn tick() {
    if audioplay::scanning && audioplay::scan_owner == audioplay::SCAN_RADIO {
        scan_status.clear();
        format(scan_status, "Analyzing radio bank headers: ", audioplay::n0(audioplay::scan_done), " / ",
               audioplay::n0(audioplay::scan_total));
    }
    if audioplay::ev_scan_finished && audioplay::scan_owner == audioplay::SCAN_RADIO {
        scan_status.clear();
        if audioplay::scan_cancelled { scan_status.append("Radio header scan cancelled."); }
        else { format(scan_status, "Classified ", audioplay::n0(audioplay::scan_count), " radio candidate headers."); }
        game::set_status(scan_status);
    }
    if meta_seen != audioplay::meta_version && loaded_generation == game::generation {
        meta_seen = audioplay::meta_version;
        build_all_banks();
        update_group_counts();
        apply_filter();
    }
    if tags_seen != audioplay::tags_stamp() { refresh_tags_in_place(); }
    poll_stations();
    poll_songs();
    after_preview_load();
    if label_seen != audioplay::label_generation { label_preview_tracks(); }
    if search != search_applied && clock() >= search_due {
        search_applied.clear();
        search_applied.append(search);
        apply_filter();
    }
    poll_export();
}

fn search_edited() { search_due = clock() + 0.12; }

// AudioPreview.TrackLabeler: preview tracks whose stream is a song get its name.
fn label_preview_tracks() {
    label_seen = audioplay::label_generation;
    for t, i in audioplay::tracks {
        let s = songs_by_stream.get(t.stream_id);
        if s { audioplay::set_track_label(i, txt(songs[s].display), txt(songs[s].artist)); }
        else { audioplay::set_track_label(i, "", ""); }
    }
}

// The preview finished decoding: select the song or playlist track that
// asked for it (SelectPreviewSongTrack / SelectPreviewStationTrack).
fn after_preview_load() {
    guard audioplay::ev_loaded else { return; }
    if pending_track >= 0 {
        let t = if pending_track < playlist.len { playlist[pending_track] } else { default<Track>() };
        pending_track = -1;
        var pick: i64 = if t.stream_id == 0 { -1 } else { audioplay::track_of_stream(t.stream_id) };
        if pick < 0 && t.stream_index >= 0 && t.stream_index < audioplay::tracks.len { pick = t.stream_index; }
        if pick < 0 && audioplay::tracks.len > 0 { pick = 0; }
        if pick >= 0 { audioplay::select_track(pick); }
        return;
    }
    if pending_song != 0 {
        var pick = audioplay::track_of_stream(pending_song);
        if pick < 0 && selected_song >= 0 {
            let si = songs[selected_song].stream_index;
            if si >= 0 && si < audioplay::tracks.len { pick = si; }
        }
        pending_song = 0;
        if pick >= 0 { audioplay::select_track(pick); }
    }
}

// --- selection -----------------------------------------------------------------

fn open_ref(r: Ref) {
    var name: u8[>..] = [];
    ref_name(name, r);
    audioplay::open_entry(ref_entry(r), name);
}

fn set_bank(i: i64) {
    if i == selected_bank { return; }
    selected_bank = i;
    if i >= 0 {
        pending_song = 0;
        open_ref(ref_of_row(banks[i].row));
    }
}

fn set_song(i: i64) {
    if i == selected_song { return; }
    selected_song = i;
    if i >= 0 {
        pending_song = songs[i].stream_id;
        open_ref(songs[i].bank);
    }
}

fn set_track(i: i64) {
    if i == selected_track { return; }
    selected_track = i;
    if i >= 0 && playlist[i].playable {
        pending_track = i;
        open_ref(playlist[i].bank);
    }
}

// OnSelectedGroupChanged.
recursive fn set_group(node: i64) {
    if node == group { return; }
    group = node;
    playlist_mode = false;
    playlist_view.clear();
    station_playlist_info.clear();
    selected_track = -1;
    if node == GROUP_SONGS {
        songs_mode = true;
        ensure_songs_loaded();
        apply_song_filter();
        return;
    }
    songs_mode = false;
    if !suppress_station_clear && selected_station >= 0 && node != GROUP_HOSTS {
        set_station(-1);
        return;
    }
    apply_filter();
}

// A click in the group list while a station filters: the filter goes first,
// except for the host candidates, which are shown for labeling to it.
fn click_group(node: i64) {
    if node != GROUP_HOSTS && selected_station >= 0 { set_station(-1); }
    set_group(node);
}

fn set_group_quiet(node: i64) {
    suppress_station_clear = true;
    set_group(node);
    suppress_station_clear = false;
}

// OnSelectedStationChanged.
recursive fn set_station(i: i64) {
    if i == selected_station { return; }
    selected_station = i;
    if i >= 0 {
        let at, n = ensure_station_tracks(i);
        if n > 0 {
            if group != GROUP_ALL { set_group_quiet(GROUP_ALL); }
            songs_mode = false;
            playlist_mode = true;
            playlist.clear();
            playlist.append(merged_tracks[at..at + n]);
            selected_track = -1;
            apply_station_track_view();
            selected_bank = -1;
            update_group_counts();
            return;
        }
    }
    playlist_mode = false;
    playlist.clear();
    playlist_view.clear();
    station_playlist_info.clear();
    selected_track = -1;
    if i >= 0 {
        if group != GROUP_ALL { set_group_quiet(GROUP_ALL); }
        if only_untagged { only_untagged = false; apply_filter(); }
        if search.len > 0 { search.resize(0); search_edited(); }
    }
    if i >= 0 && station_songs_len[i] > 0 {
        set_group_quiet(GROUP_SONGS);
        songs_mode = true;
        selected_bank = -1;
        update_group_counts();
        apply_song_filter();
        return;
    }
    update_group_counts();
    apply_filter();
    if songs_mode { apply_song_filter(); }
}

fn can_rename_bank() -> bool { selected_bank >= 0 && selected_station >= 0 }
fn can_label_bank_as_host() -> bool { selected_bank >= 0 && selected_station >= 0 }

// RenameSelectedBankToStation.
fn rename_bank_to_station() {
    guard can_rename_bank() else { return; }
    var key: u8[>..] = [];
    bank_key(key, banks[selected_bank]);
    let entry_name = str(index::name(game::ix, bank_entry(banks[selected_bank])));
    let name = str(station_name(selected_station));
    stores::set_label(key, name);
    refresh_tags_in_place();
    game::set_status(str("Renamed ", entry_name, " to ", name));
}

// LabelSelectedBankAsHost: "<Station> Host Voice Lines", which puts the
// bank's streams into that station's playlist as host lines.
fn label_bank_as_host() {
    guard can_label_bank_as_host() else { return; }
    var key: u8[>..] = [];
    bank_key(key, banks[selected_bank]);
    // The refresh drops the bank from the host candidates, and so the selection.
    let entry_name = str(index::name(game::ix, bank_entry(banks[selected_bank])));
    let station = str(station_name(selected_station));
    stores::set_label(key, str(station, " Host Voice Lines"));
    refresh_tags_in_place();
    game::set_status(str("Labeled ", entry_name, " as host lines for ", station));
}

// ShowStationPlaylist: a click on the already selected station brings its
// playlist back.
fn show_station_playlist() {
    guard selected_station >= 0 else { return; }
    if group != GROUP_ALL { set_group_quiet(GROUP_ALL); }
    refresh_selected_station_playlist();
}

fn refresh_tags_in_place() {
    sync_bank_tags();
    if songs_loaded { rebuild_song_indexes(); }
    rebuild_host_banks();
    update_station_bank_counts();
    update_group_counts();
    apply_filter();
    if selected_station >= 0 && playlist_mode { refresh_selected_station_playlist(); }
    if songs_mode { apply_song_filter(); }
}

// --- banks ---------------------------------------------------------------------

fn cmp_u64(a: u64, b: u64) -> i64 { if a < b { -1 } else if b < a { 1 } else { 0 } }

fn compare_banks(a: Bank, b: Bank) -> i64 {
    let ea = bank_entry(a);
    let eb = bank_entry(b);
    match sort_by {
        SORT_TRACKS => {
            if a.meta.stream_count != b.meta.stream_count { return if b.meta.stream_count < a.meta.stream_count { -1 } else { 1 }; }
            return cmp_u64(eb.size, ea.size);
        },
        SORT_NAME => audioplay::ci_compare(txt(a.display), txt(b.display)),
        SORT_OFFSET => {
            let c = audioplay::ci_compare(index::archive_path(game::ix, ea), index::archive_path(game::ix, eb));
            if c != 0 { return c; }
            return cmp_u64(ea.offset, eb.offset);
        },
        _ => cmp_u64(eb.size, ea.size),
    }
}

fn bank_matches(b: Bank, needle: const u8[:]) -> bool {
    let e = bank_entry(b);
    return audioplay::ci_contains(txt(b.display), needle) || audioplay::ci_contains(index::name(game::ix, e), needle) ||
           audioplay::ci_contains(index::archive_path(game::ix, e), needle) || audioplay::ci_contains(kind_text(b), needle) ||
           audioplay::ci_contains(type_text(b), needle);
}

fn apply_filter() {
    bank_view.clear();
    list_info.clear();
    if banks.len == 0 {
        selected_bank = -1;
        station_filter_empty = false;
        station_filter_hint.clear();
        list_info.append("0 banks");
        return;
    }
    let needle = trim(search_applied);
    let host_view = group == GROUP_HOSTS;
    let by_station = !host_view && selected_station >= 0;
    for b, i in banks {
        if !group_takes(b) { continue; }
        if host_view && !is_unassigned_host_bank(b) { continue; }
        if only_untagged && b.tags.custom { continue; }
        if needle.len > 0 && !bank_matches(b, needle) { continue; }
        if by_station && !audioplay::ci_equal(txt(b.label), station_name(selected_station)) { continue; }
        bank_view.push(i);
    }
    if host_view {
        stable_sort(bank_view) { x, y => compare_location(banks[x], banks[y]) < 0 };
    } else {
        stable_sort(bank_view) { x, y => compare_banks(banks[x], banks[y]) < 0 };
    }
    var still = false;
    for i in bank_view { if i == selected_bank { still = true; } }
    if !still {
        if by_station && bank_view.len > 0 { set_bank(bank_view[0]); } else { selected_bank = -1; }
    }
    station_filter_empty = by_station && bank_view.len == 0;
    station_filter_hint.clear();
    if station_filter_empty { format(station_filter_hint, "No bank labeled '", station_name(selected_station), "' yet"); }
    if host_view { format(list_info, audioplay::n0(bank_view.len), " unassigned host candidate(s)"); }
    else { format(list_info, audioplay::n0(bank_view.len), " banks"); }
}

// The group's RadioBankKind filter: All Banks and All Songs take every kind.
fn group_takes(b: Bank) -> bool {
    match group {
        GROUP_MUSIC => match b.kind { Music => true, _ => false },
        GROUP_MIX => match b.kind { Mix => true, _ => false },
        GROUP_HOSTS => match b.kind { Host => true, _ => false },
        _ => true,
    }
}

// Archive, then offset: the host candidates' order.
fn compare_location(a: Bank, b: Bank) -> i64 {
    let ea = bank_entry(a);
    let eb = bank_entry(b);
    let c = audioplay::ci_compare(index::archive_path(game::ix, ea), index::archive_path(game::ix, eb));
    if c != 0 { return c; }
    return cmp_u64(ea.offset, eb.offset);
}

fn set_sort(s: i64) { if s != sort_by { sort_by = s; apply_filter(); } }

fn selected_banks(out: i64[>..]&) {
    for i in bank_view { if banks[i].mark { out.push(i); } }
    if out.len == 0 && selected_bank >= 0 { out.push(selected_bank); }
}

// --- stations --------------------------------------------------------------------

fn ensure_stations() {
    guard !stations_loaded && stations_thread < 0 && game::ix.entries.len > 0 else { return; }
    var all: JobEntry[>..] = [];
    var audio: JobEntry[>..] = [];
    var streams: carve::ZStream[>..] = [];
    var paths: u8[>..] = [];
    var slots = dictionary<i32, i32> {};
    var n_slots = 0;
    for e, r in game::ix.entries {
        if !is_ui_text(e) { continue; }
        let in_audio = audioplay::ci_equal(audioplay::file_name(index::archive_path(game::ix, e)), "audio.rpf");
        guard in_audio || all.len < MAX_STATION_TEXT_ENTRIES else { continue; }
        let s = slots.get(e.archive);
        var slot: i32 = 0;
        if s { slot = s; } else {
            slot = n_slots as i32;
            slots.insert(e.archive, slot);
            if n_slots > 0 { paths.push('\n'); }
            paths.append(index::archive_path(game::ix, e));
            n_slots++;
        }
        var carved = index::to_carved(e);
        if carved.count > 0 { carved.first = streams.len; streams.append(index::streams_of(game::ix, e)); }
        let it = JobEntry { row: r, archive: slot, size: e.size, binary: false, entry: carved };
        if in_audio { audio.push(it); }
        if all.len < MAX_STATION_TEXT_ENTRIES { all.push(it); }
    }
    stations_gen++;
    stations_thread = thread_spawn(stations_worker, StationsJob { gen: stations_gen, root: copy(game::root),
                                    paths: copy(paths), items: if audio.len > 0 { copy(audio) } else { copy(all) },
                                    streams: copy(streams) });
}

fn poll_stations() {
    loop {
        let d, got = qpoll<StationsDone>();
        if !got { break; }
        if stations_thread >= 0 { thread_wait(stations_thread); stations_thread = -1; }
        if d.gen != stations_gen { continue; }
        // The pick is an index into the list being replaced: drop it first,
        // as the C#'s ListBox drops its selection when Stations is replaced.
        set_station(-1);
        stations.clear();
        each_split(d.packed, '\n') {
            let k, v, ok = split_once(it, '\t');
            if ok { stations.push(Station { key: keep(k), name: keep(v), bank_count: 0, song_count: 0, track_count: 0 }); }
        };
        clear_station_runs();
        stations_loaded = true;
        if songs_loaded { rebuild_song_indexes(); } else { rebuild_catalog_station_map(); }
        rebuild_host_banks();
        update_station_bank_counts();
        refresh_selected_station_playlist();
        update_group_counts();
        apply_station_filter();
    }
}

fn apply_station_filter() {
    station_view.clear();
    let needle = trim(station_search);
    for s, i in stations {
        if needle.len > 0 && !audioplay::ci_contains(txt(s.name), needle) && !audioplay::ci_contains(txt(s.key), needle) { continue; }
        station_view.push(i);
    }
    stable_sort(station_view) { x, y => station_before(x, y) };
}

// UpdateStationBankCounts: banks labeled with each station's name, the
// distinct songs in them, and its playlist length.
fn update_station_bank_counts() {
    guard stations.len > 0 else { return; }
    var key: u8[>..] = [];
    for &s, si in stations {
        var bank_count = 0;
        var ids = dictionary<u32, bool> {};
        for b in banks {
            if trim(txt(b.label)).len == 0 || !audioplay::ci_equal(txt(b.label), txt(s.name)) { continue; }
            bank_count++;
            key.clear();
            bank_key(key, b);
            let run = bank_song_runs.get(audioplay::key_hash(key));
            if run { for k in bank_songs[run.at..run.at + run.len] { ids.insert(songs[k].stream_id, true); } }
        }
        s.bank_count = bank_count;
        s.song_count = ids.count;
        let catalog_count = if cat_at[si] >= 0 { cat_len[si] } else if station_cat[si] >= 0 { distinct_members(station_cat[si]) } else { 0 };
        s.track_count = if merged_at[si] >= 0 { merged_len[si] } else { catalog_count + host_len[si] };
    }
    sort_stations_in_place();
}

// Linked stations first, then by name.
fn station_before(x: i64, y: i64) -> bool {
    let a = stations[x];
    let b = stations[y];
    let la = has_links(a);
    let lb = has_links(b);
    if la != lb { return la; }
    return audioplay::ci_compare(txt(a.name), txt(b.name)) < 0;
}

// SortStationsInPlace (C# v0.9.1): the stations shown are reordered by
// their new counts, without filtering them again.
fn sort_stations_in_place() {
    if station_view.len < 2 { return; }
    stable_sort(station_view) { x, y => station_before(x, y) };
}

fn distinct_members(cs: i64) -> i64 {
    var seen = dictionary<u64, bool> {};
    for m in awc::station_members(catalog, catalog.stations[cs]) { seen.insert(m, true); }
    return seen.count;
}

// EnsureCatalogStationTracks: the station's catalog playlist, then its host
// lines, numbered 1.. in that order; a run of merged_tracks, built once.
fn ensure_station_tracks(si: i64) -> i64, i64 {
    if merged_at[si] >= 0 { return merged_at[si], merged_len[si]; }
    // The C# builds the host lines after the catalog tracks; they do not
    // depend on each other, and building them first keeps this run whole.
    if !host_loaded { rebuild_host_banks(); }
    let cs = station_cat[si];
    if cs >= 0 && cat_at[si] < 0 {
        let at = cat_tracks.len;
        build_station_tracks(cs);
        let n = cat_tracks.len - at;
        // Only a playlist with entries is kept, as in the C#.
        if n > 0 { cat_at[si] = at; cat_len[si] = n; } else { cat_tracks.resize(at); }
    }
    let start = merged_tracks.len;
    if cat_at[si] >= 0 { merged_tracks.append(cat_tracks[cat_at[si]..cat_at[si] + cat_len[si]]); }
    merged_tracks.append(host_tracks[host_at[si]..host_at[si] + host_len[si]]);
    let n = merged_tracks.len - start;
    if n == 0 { return 0, 0; }
    for k in n { merged_tracks[start + k].number = (k + 1) as i32; }
    merged_at[si] = start;
    merged_len[si] = n;
    stations[si].track_count = n;
    return start, n;
}

// RebuildHostBanks: every label that names host voice lines and the start of
// a station's name gives that station the labeled bank's streams.
fn rebuild_host_banks() {
    host_tracks.clear();
    for &h in host_len { h = 0; }
    clear_merged();
    host_loaded = true;
    guard stations.len > 0 && stores::labels.count > 0 && game::root.len > 0 else { return; }
    // The longest station name a label starts with wins.
    var order: i64[>..] = [];
    for i in stations.len { order.push(i); }
    stable_sort(order) { x, y => stations[x].name.len > stations[y].name.len };
    // (station, index row) in the labels' order, gathered first so each
    // station's lines can be one run.
    var pairs: i64[>..] = [];
    var key: u8[>..] = [];
    stores::map_each(stores::labels) { k, label =>
        if awc::looks_like_host_voice_label(label) {
            let row = audio_row_of_key(k, key);
            if row >= 0 {
                var target = -1;
                for si in order {
                    if target < 0 && awc::label_targets_station(label, txt(stations[si].name)) { target = si; }
                }
                if target >= 0 { pairs.push(target); pairs.push(row); }
            }
        }
    };
    var header: u8[>..] = [];
    for si in stations.len {
        host_at[si] = host_tracks.len;
        var p = 0;
        while p < pairs.len {
            if pairs[p] == si { append_host_tracks(pairs[p + 1], host_tracks.len - host_at[si], header); }
            p += 2;
        }
        host_len[si] = host_tracks.len - host_at[si];
    }
}

// The audio index row whose favorites key is `k`, or -1.
fn audio_row_of_key(k: const u8[:], scratch: u8[>..]&) -> i64 {
    let r = audio_by_key.get(audioplay::key_hash(k));
    guard r else { return -1; }
    scratch.clear();
    audioplay::entry_key(scratch, game::ix.entries[r]);
    return if scratch == k { r } else { -1 };
}

// Math.Round: to the nearest integer, ties to the even one.
fn round_half_even(v: f64) -> i64 {
    let f = floor(v);
    let d = v - f;
    var n = f as! i64;
    if d > 0.5 || (d == 0.5 && n % 2 != 0) { n++; }
    return n;
}

// AppendHostTracks: one "Radio host VLs NNN" line per stream with an id,
// numbered on from the station's `before` lines.
fn append_host_tracks(row: i64, before: i64, header: u8[>..]&) {
    let e = game::ix.entries[row];
    var path: u8[>..] = [];
    game::archive_file(e, path);
    read_header(path, file_length(path), JobEntry { row: row, archive: 0, size: e.size, binary: false, entry: index::to_carved(e) },
                game::ix.streams, header);
    let infos = awc::read_stream_infos(header);
    let ref = ref_of_row(row);
    let archive = keep(index::archive_path(game::ix, e));
    var title: u8[>..] = [];
    var count = before;
    for inf, i in infos {
        if inf.id == 0 { continue; }
        count++;
        title.clear();
        title.append("Radio host VLs ");
        format_uint(title, (i + 1) as u64, 10, 3, '0');
        host_tracks.push(Track { number: count as i32, title: keep(title), artist: Span { at: 0, len: 0 }, kind: keep("Host"),
                                 duration_ms: round_half_even((inf.seconds as f64) * 1000.0) as i32,
                                 size_bytes: if inf.payload_bytes > 0 { inf.payload_bytes as u64 } else { e.size },
                                 archive: archive, bank: ref, playable: true, stream_id: inf.id, stream_index: i as i32,
                                 chatter: true });
    }
}

fn rebuild_catalog_station_map() {
    for &c in station_cat { c = -1; }
    clear_merged();
    guard has_catalog() && stations.len > 0 else { return; }
    songs_by_hash.clear();
    for s, i in songs { if !songs_by_hash.contains(s.hash_b) { songs_by_hash.insert(s.hash_b, i); } }
    build_audio_locations();
    var used = dictionary<i64, bool> {};
    for s, i in stations {
        let cs = match_station(s, used);
        if cs < 0 { continue; }
        station_cat[i] = cs;
        used.insert(cs, true);
    }
}

fn format_number2(out: u8[>..]&, n: i64) { format_uint(out, n as u64, 10, 2, '0'); }

// BuildCatalogStationTracks: the catalog station's members in order, each
// a known song, a named one, or chatter and ads; appended to cat_tracks.
fn build_station_tracks(cs: i64) {
    var seen = dictionary<u64, bool> {};
    var ordinal = 0;
    var title: u8[>..] = [];
    for offset in awc::station_members(catalog, catalog.stations[cs]) {
        if seen.contains(offset) { continue; }
        seen.insert(offset, true);
        let rec = awc::recording_at(catalog, "audio.rpf", offset);
        guard rec else { continue; }
        let role = catalog.text(rec.role);
        let stream_id: u32 = if role == "music" && rec.has_hash_b { rec.hash_b & 0x1fffffff } else { 0 };
        let res = resolve_row(catalog.text(rec.archive), offset, stream_id);
        let archive = if res.ok { str(ref_archive(res.ref)) } else { str(catalog.text(rec.archive)) };
        let size: u64 = if res.ok { res.size } else { 0 };
        let rec_ms = if rec.has_duration { rec.duration_ms } else { 0 };
        let native = catalog.text(rec.native_name);
        if audioplay::ci_equal(role, "music") && rec.has_hash_b {
            ordinal++;
            let s = songs_by_hash.get(rec.hash_b);
            if s {
                let song = songs[s];
                cat_tracks.push(Track { number: ordinal as i32, title: song.display, artist: song.artist, kind: keep("Song"),
                    duration_ms: if song.duration_ms > 0 { song.duration_ms } else { rec_ms },
                    size_bytes: if song.size_bytes > 0 { song.size_bytes } else { size }, archive: song.archive,
                    bank: song.bank, playable: true, stream_id: song.stream_id, stream_index: song.stream_index, chatter: false });
            } else {
                title.clear();
                if trim(native).len > 0 { title.append(awc::format_station_name(native)); }
                else { title.append("Song "); format_number2(title, ordinal); }
                cat_tracks.push(Track { number: ordinal as i32, title: keep(title), artist: keep(catalog_artist(rec.hash_b)),
                    kind: keep("Song"), duration_ms: rec_ms, size_bytes: size, archive: keep(archive), bank: res.ref,
                    playable: res.ok, stream_id: rec.hash_b & 0x1fffffff, stream_index: if res.ok { res.stream_index } else { 0 },
                    chatter: false });
            }
        } else if role == "non-song" || role == "premixed" {
            ordinal++;
            title.clear();
            if trim(native).len > 0 { title.append(native); } else { title.append("Chatter / Ad "); format_number2(title, ordinal); }
            cat_tracks.push(Track { number: ordinal as i32, title: keep(title), artist: Span { at: 0, len: 0 },
                kind: keep(if rec_ms > 30000 { "Ad" } else { "Chatter" }), duration_ms: rec_ms, size_bytes: size,
                archive: keep(archive), bank: res.ref, playable: res.ok, stream_id: 0,
                stream_index: if res.ok { res.stream_index } else { 0 }, chatter: true });
        }
    }
}

fn refresh_selected_station_playlist() {
    if selected_station >= 0 {
        let at, n = ensure_station_tracks(selected_station);
        if n > 0 {
            playlist.clear();
            playlist.append(merged_tracks[at..at + n]);
            songs_mode = false;
            playlist_mode = true;
            apply_station_track_view();
            return;
        }
    }
    if playlist_mode {
        playlist_mode = false;
        playlist.clear();
        playlist_view.clear();
        station_playlist_info.clear();
        selected_track = -1;
    }
}

fn compare_tracks(a: Track, b: Track) -> i64 {
    let c = match station_sort {
        COL_TITLE => audioplay::ci_compare(txt(a.title), txt(b.title)),
        COL_ARTIST => audioplay::ci_compare(dash_or(txt(a.artist)), dash_or(txt(b.artist))),
        COL_DURATION => if a.duration_ms < b.duration_ms { -1 } else if b.duration_ms < a.duration_ms { 1 } else { 0 },
        COL_KIND => audioplay::ci_compare(txt(a.kind), txt(b.kind)),
        COL_SIZE => cmp_u64(a.size_bytes, b.size_bytes),
        COL_ARCHIVE => audioplay::ci_compare(txt(a.archive), txt(b.archive)),
        _ => 0,
    };
    if c != 0 { return c; }
    return if a.number < b.number { -1 } else if b.number < a.number { 1 } else { 0 };
}

// ApplyStationTrackView: the kind filter, then the clicked column's order.
fn apply_station_track_view() {
    playlist_view.clear();
    station_playlist_info.clear();
    if !playlist_mode || playlist.len == 0 {
        if playlist_mode { format(station_playlist_info, selected_station_name(), " - no playlist entries"); }
        return;
    }
    for t, i in playlist {
        if station_kind == KIND_SONGS && t.chatter { continue; }
        if station_kind == KIND_HOSTS && txt(t.kind) != "Host" { continue; }
        if station_kind == KIND_CHATTER && !t.chatter { continue; }
        playlist_view.push(i);
    }
    stable_sort(playlist_view) { x, y =>
        let c = compare_tracks(playlist[x], playlist[y]);
        if station_desc { c > 0 } else { c < 0 }
    };
    var still = false;
    for i in playlist_view { if i == selected_track { still = true; } }
    if !still { selected_track = -1; }
    format(station_playlist_info, selected_station_name(), "  |  ", audioplay::n0(playlist_view.len), " of ",
           audioplay::n0(playlist.len), " entries");
}

// SortStationBy: the same column again flips the order.
fn sort_station_by(col: i64) {
    if col == station_sort { station_desc = !station_desc; } else { station_sort = col; station_desc = false; }
    apply_station_track_view();
}

fn set_station_kind(k: i64) { if k != station_kind { station_kind = k; apply_station_track_view(); } }

// --- songs ---------------------------------------------------------------------

fn song_source_len() -> i64 {
    if selected_station >= 0 { return station_songs_len[selected_station]; }
    return songs.len;
}

fn song_source(i: i64) -> i64 {
    if selected_station >= 0 { return station_songs[station_songs_at[selected_station] + i]; }
    return i;
}

fn song_matches(s: Song, needle: const u8[:]) -> bool {
    var st: u8[>..] = [];
    stream_text(st, s.stream_id);
    return audioplay::ci_contains(txt(s.display), needle) || audioplay::ci_contains(txt(s.name), needle) ||
           audioplay::ci_contains(txt(s.artist), needle) || audioplay::ci_contains(txt(s.archive), needle) ||
           audioplay::ci_contains(st, needle);
}

fn apply_song_filter() {
    song_view.clear();
    song_info.clear();
    if songs.len == 0 {
        selected_song = -1;
        if selected_station >= 0 { format(song_info, "No resolved songs linked to ", station_name(selected_station), " yet."); }
        else if loading_songs { song_info.append(song_scan_status); }
        else { song_info.append("No native songs resolved yet."); }
        return;
    }
    let needle = trim(song_search);
    let n = song_source_len();
    for k in n {
        let i = song_source(k);
        if needle.len > 0 && !song_matches(songs[i], needle) { continue; }
        song_view.push(i);
    }
    var still = false;
    for i in song_view { if i == selected_song { still = true; } }
    if !still { selected_song = -1; }
    if selected_station >= 0 {
        format(song_info, audioplay::n0(song_view.len), " of ", audioplay::n0(n), " song(s) linked to ", station_name(selected_station));
    } else if song_view.len == n {
        format(song_info, audioplay::n0(n), " song(s)");
    } else {
        format(song_info, audioplay::n0(song_view.len), " of ", audioplay::n0(n), " song(s)");
    }
}

// FindRadioArchive: the archive of the first audio entry in an audio.rpf.
fn radio_archive() -> const u8[:] {
    for e in game::ix.entries {
        if is_audio(e) && audioplay::ci_equal(audioplay::file_name(index::archive_path(game::ix, e)), "audio.rpf") {
            return index::archive_path(game::ix, e);
        }
    }
    return text[0..0];
}

fn ensure_songs_loaded() {
    guard !songs_loaded && !loading_songs else { return; }
    if game::ix.entries.len == 0 || game::root.len == 0 {
        songs_loaded = true;
        song_info.clear();
        song_info.append("No indexed entries loaded yet.");
        return;
    }
    if !force_song_rescan && load_songs_from_cache() { return; }
    force_song_rescan = false;
    start_songs_worker();
}

fn load_songs_from_cache() -> bool {
    let archive = str(radio_archive());
    guard archive.len > 0 else { return false; }
    var cached: Song[>..] = [];
    if !load_song_cache(archive, cached) || cached.len == 0 {
        delete_song_cache();
        return false;
    }
    songs.clear();
    for &s in cached {
        let a = catalog_artist(s.hash_b);
        if trim(a).len > 0 { s.artist = keep(a); }
        songs.push(s);
    }
    songs_loaded = true;
    songs_from_cache = true;
    songs_ready();
    song_scan_progress = 100.0;
    song_scan_status.clear();
    format(song_scan_status, "Loaded ", audioplay::n0(songs.len), " cached resolved song(s).");
    song_info.clear();
    song_info.append(song_scan_status);
    game::set_status(song_scan_status);
    return true;
}

// What follows a song list arriving, from the cache or a scan.
fn songs_ready() {
    rebuild_song_indexes();
    update_group_counts();
    apply_song_filter();
    update_station_bank_counts();
    refresh_selected_station_playlist();
    label_preview_tracks();
}

fn start_songs_worker() {
    var items: JobEntry[>..] = [];
    var streams: carve::ZStream[>..] = [];
    var archive_path: u8[>..] = [];
    for e, r in game::ix.entries {
        let a = index::archive_path(game::ix, e);
        if !audioplay::ci_equal(a, "audio.rpf") { continue; }
        if archive_path.len == 0 { archive_path.append(a); }
        var carved = index::to_carved(e);
        if carved.count > 0 { carved.first = streams.len; streams.append(index::streams_of(game::ix, e)); }
        items.push(JobEntry { row: r, archive: 0, size: e.size, binary: is_binary(e), entry: carved });
    }
    songs_gen++;
    found.clear();
    loading_songs = true;
    song_scan_progress = 0.0;
    song_scan_status.clear();
    song_scan_status.append("Locating native song and music configs...");
    song_info.clear();
    song_info.append(song_scan_status);
    game::set_status(song_scan_status);
    if archive_path.len == 0 { archive_path.append("audio.rpf"); }
    songs_thread = thread_spawn(songs_worker, SongsJob { gen: songs_gen, root: copy(game::root),
                                 archive_path: copy(archive_path), items: copy(items), streams: copy(streams) });
}

fn poll_songs() {
    loop {
        let p, got = qpoll<SongsProgress>();
        if !got { break; }
        if p.gen != songs_gen { continue; }
        song_scan_status.clear();
        song_scan_status.append(p.text);
        song_scan_progress = p.percent;
    }
    loop {
        let s, got = qpoll<SongFound>();
        if !got { break; }
        if s.gen == songs_gen { found.push(copy(s)); }
    }
    loop {
        let d, got = qpoll<SongsDone>();
        if !got { break; }
        if songs_thread >= 0 { thread_wait(songs_thread); songs_thread = -1; }
        if d.gen != songs_gen { continue; }
        finish_songs();
    }
}

fn finish_songs() {
    loading_songs = false;
    songs.clear();
    let arow = archive_row(radio_archive_or_default());
    for f in found {
        var ref = Ref { row: f.bank.row, archive: arow, offset: f.bank.offset, size: f.bank.size, name: Span { at: 0, len: 0 } };
        if f.bank.row < 0 {
            var n: u8[>..] = [];
            n.append("song_");
            format_uint(n, f.bank.offset, 16);
            ref.name = keep(n);
        } else {
            ref.archive = game::ix.entries[f.bank.row].archive;
        }
        var key: u8[>..] = [];
        ref_key(key, ref_of_row(f.bank.key_row));
        let size: u64 = if f.bank.payload >= 1024 { f.bank.payload as u64 } else { f.bank.size };
        songs.push(Song { name: keep(f.name), display: keep(awc::format_station_name(f.name)),
                          artist: keep(catalog_artist(f.hash_b)), hash_b: f.hash_b, stream_id: f.stream_id,
                          duration_ms: f.duration_ms, size_bytes: size, archive: keep(ref_archive(ref)), bank_key: keep(key),
                          bank: ref, stream_index: f.bank.stream_index, bank_streams: f.bank.stream_count });
    }
    found.clear();
    stable_sort(songs) { a, b => audioplay::ci_compare(txt(a.display), txt(b.display)) < 0 };
    songs_loaded = true;
    songs_from_cache = false;
    songs_ready();
    song_scan_status.clear();
    format(song_scan_status, "Resolved ", audioplay::n0(songs.len), " playable song(s).");
    song_scan_progress = 100.0;
    save_song_cache(radio_archive(), songs);
    game::set_status(song_scan_status);
}

fn radio_archive_or_default() -> const u8[:] {
    for a in game::ix.archives {
        let p = game::ix.names[(a.path_at as i64)..a.path_at as i64 + a.path_len];
        if audioplay::ci_equal(p, "audio.rpf") { return p; }
    }
    return text[0..0];
}

// RebuildSongIndexes: songs by stream id, by bank (in stream order) and by
// the stations whose name labels their banks.
fn rebuild_song_indexes() {
    songs_by_stream.clear();
    for s, i in songs { if !songs_by_stream.contains(s.stream_id) { songs_by_stream.insert(s.stream_id, i); } }

    bank_song_runs.clear();
    bank_songs.clear();
    var order: i64[>..] = [];
    for i in songs.len { order.push(i); }
    stable_sort(order) { x, y =>
        let c = compare(txt(songs[x].bank_key), txt(songs[y].bank_key));
        c < 0 || (c == 0 && songs[x].stream_index < songs[y].stream_index)
    };
    var k = 0;
    while k < order.len {
        let key = txt(songs[order[k]].bank_key);
        let at = bank_songs.len;
        while k < order.len && txt(songs[order[k]].bank_key) == key { bank_songs.push(order[k]); k++; }
        bank_song_runs.insert(audioplay::key_hash(key), Span { at: at, len: bank_songs.len - at });
    }

    station_songs.clear();
    var key: u8[>..] = [];
    for s, si in stations {
        let at = station_songs.len;
        var seen = dictionary<u32, bool> {};
        for b in banks {
            if !audioplay::ci_equal(txt(b.label), txt(s.name)) { continue; }
            key.clear();
            bank_key(key, b);
            let run = bank_song_runs.get(audioplay::key_hash(key));
            guard run else { continue; }
            for idx in bank_songs[run.at..run.at + run.len] {
                if seen.contains(songs[idx].stream_id) { continue; }
                seen.insert(songs[idx].stream_id, true);
                station_songs.push(idx);
            }
        }
        stable_sort(station_songs[at..]) { x, y => songs[x].stream_index < songs[y].stream_index };
        station_songs_at[si] = at;
        station_songs_len[si] = station_songs.len - at;
    }
    rebuild_catalog_station_map();
}

// --- export ----------------------------------------------------------------------

struct ExportJob { gen: i64, path: u8[], entry: carve::Entry, streams: carve::ZStream[], folder: u8[], stem: u8[] }
struct ExportDone { gen: i64, count: i64, ok: bool, error: u8[..200] }

var export_gen: i64 = 0;
var export_worker: i64 = -1;
var export_name: u8[>..];
var export_folder: u8[>..];

thread_fn export_worker_fn(job: ExportJob) {
    var data: u8[>..] = [];
    var done = ExportDone { gen: job.gen, count: 0, ok: false, error: [] };
    if !carve::read_all(job.path, job.entry, job.streams, data) {
        done.error.append("cannot read the entry");
        qput(done);
        return;
    }
    make_dir(job.folder);
    var wav: u8[>..] = [];
    var file: u8[>..] = [];
    for a, i in awc::decode(data) {
        wav.clear();
        awc::write_wav(wav, a);
        file.clear();
        var name: u8[>..] = [];
        format(name, job.stem, "_");
        format_uint(name, (i + 1) as u64, 10, 2, '0');
        name.append(".wav");
        fsutil::join(file, job.folder, name);
        if !write_file(file, wav) {
            done.error.clear();
            let msg = str("cannot write ", file);
            done.error.append(msg[..min(msg.len, 200)]);
            qput(done);
            return;
        }
        done.count++;
    }
    done.ok = true;
    qput(done);
}

// ExportStationWavsAsync: every track of the selected bank, as stem_01.wav...
fn export_station(folder: const u8[:]) {
    guard selected_bank >= 0 else { game::set_status("Select a radio bank first."); return; }
    let b = banks[selected_bank];
    let e = bank_entry(b);
    export_name.clear();
    export_name.append(txt(b.display));
    export_folder.clear();
    export_folder.append(folder);
    var stem: u8[>..] = [];
    audioplay::safe_stem(stem, if trim(export_name).len == 0 { "radio" } else { export_name[..] });
    var path: u8[>..] = [];
    game::archive_file(e, path);
    var carved = index::to_carved(e);
    var table: carve::ZStream[>..] = [];
    if carved.count > 0 { table.append(index::streams_of(game::ix, e)); carved.first = 0; }
    game::set_status(str("Exporting ", export_name, "..."));
    export_gen++;
    export_worker = thread_spawn(export_worker_fn, ExportJob { gen: export_gen, path: copy(path), entry: carved,
                                  streams: copy(table), folder: str(folder), stem: copy(stem) });
}

fn poll_export() {
    loop {
        let d, got = qpoll<ExportDone>();
        if !got { break; }
        if export_worker >= 0 { thread_wait(export_worker); export_worker = -1; }
        if d.ok { game::set_status(str("Exported ", audioplay::n0(d.count), " track(s) from ", export_name, " to ", export_folder)); }
        else { game::set_status(str("Export failed: ", d.error)); }
    }
}
