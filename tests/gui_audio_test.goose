// The Audio and Radio views' logic without a window: text formats, the
// audio-meta-v1.bin round trip, waveform bins, the library's grouping,
// filter and sort, the radio's catalog matching and playlist sorting, the
// registry text decoding, and the player's offline playback.

import std;
import audio;
import core.carve.kind;
import core.index.game_index;
import core.index.asset_category;
import core.awc.file;
import core.awc.radio_metadata;
import gui.game;
import gui.audio.text;
import gui.audio.waveform;
import gui.audio.meta_cache;
import gui.audio.player;
import gui.audio.library;
import gui.radio.types;
import gui.radio.catalog;
import gui.radio.songs;
import gui.radio.song_cache;
import gui.radio.model;
import gui.stores.textmap;
import gui.stores.favorites;
import core.fsutil;
import tests.check;
import tests.awc_test;
namespace gui_audio_test;

fn size_is(b: u64, want: const u8[:]) { check::that(audioplay::size_text(b) == want, str("size text ", b, " -> ", want)); }
fn length_is(s: f32, want: const u8[:]) { check::that(audioplay::duration_text(s) == want, str("duration text ", s, " -> ", want)); }

fn texts() {
    size_is(0, "0 B");
    size_is(1023, "1023 B");
    size_is(1536, "1.5 KB");
    size_is(5 << 20, "5.0 MB");
    size_is(3 << 30, "3.00 GB");
    length_is(0.0, "-");
    length_is(4.25, "4.3s");
    length_is(59.6, "0:59");
    length_is(3661.0, "1:01:01");
    // .NET rounding: "F1" ties to even, "0.0" ties away from zero, TimeSpan cuts.
    size_is(353536, "345.2 KB");
    length_is(0.25, "0.3s");
    length_is(59.99999, "0:59");
    audioplay::volume_percent = 82.5;
    var vt: u8[>..] = [];
    audioplay::volume_text(vt);
    check::that(vt == "82%", str("volume text rounds ties to even: ", vt));
    audioplay::volume_percent = 80.0;
    let tr = audioplay::Track { index: 3, channels: 2, rate: 22050, stream_id: 0, at: 0, len: 22050 * 2 * 3,
                                bin_at: 0, bin_count: 0, title: [], artist: [] };
    var td: u8[>..] = [];
    audioplay::track_display(td, tr);
    check::that(td == "Track 03    2 ch    22.1 kHz    3.0 s", str("track display: ", td));
    var t: u8[>..] = [];
    audioplay::time_text(t, 75.4);
    t.append(" / ");
    audioplay::time_text(t, 3725.0);
    check::that(t == "01:15 / 1:02:05", "preview time text");
    var k: u8[>..] = [];
    audioplay::key_of(k, "x64/audio/sfx.rpf", 0x1f000);
    check::that(k == "x64/audio/sfx.rpf@0x1f000", "favorites key");
    check::that(audioplay::ci_contains("Music_Title", "TITLE"), "ci contains");
    check::that(!audioplay::ci_contains("abc", "abcd"), "ci contains longer needle");
    check::eq(audioplay::ci_compare("abc", "ABD"), -1, "ci compare");
    check::eq(audioplay::ci_compare("Abc", "abc"), 0, "ci compare equal");
    var stem: u8[>..] = [];
    audioplay::safe_stem(stem, "a/b:c?");
    check::that(stem == "a_b_c_", "safe stem");
    var st: u8[>..] = [];
    radio::stream_text(st, 0xabc);
    check::that(st == "0x00000ABC", "stream text");
}

fn meta(size: u64, g: awc::AudioGroup, streams: i32, longest: f32, features: u8) -> audioplay::Meta {
    audioplay::Meta { size: size, group: g, flags: 0xff00, stream_count: streams, sample_rate: 48000,
                      max_track_seconds: longest, total_duration_seconds: longest * streams, features: features }
}

fn meta_cache() {
    audioplay::meta_clear();
    audioplay::meta_put("a.rpf@0x0", meta(100, awc::AudioGroup.MusicAndStreams, 2, 61.5, awc::FEATURE_MULTICHANNEL));
    audioplay::meta_put("a.rpf@0x1000", meta(200, awc::AudioGroup.SmallSfxBanks, 4, 1.25, 0));
    audioplay::meta_put("b.rpf@0x0", meta(300, awc::AudioGroup.Unknown, 0, 0.0, 0));
    audioplay::meta_put("a.rpf@0x1000", meta(201, awc::AudioGroup.LargeSfxBanks, 12, 2.0, 0));
    audioplay::meta_forget("b.rpf@0x0");
    var bin: u8[>..] = [];
    audioplay::meta_bytes(bin);
    check::that(bin[..4] == "RFAM", "meta cache magic");
    check::eq(bin[8], 2, "meta cache count, the forgotten one left out");
    audioplay::meta_clear();
    audioplay::parse_meta(bin);
    let m, ok = audioplay::meta_get("a.rpf@0x1000", 201);
    check::that(ok, "meta cache round trip finds the entry");
    check::eq(m.stream_count, 12, "meta cache stream count");
    check::that(m.group == awc::AudioGroup.LargeSfxBanks, "meta cache group");
    check::that(m.max_track_seconds == 2.0, "meta cache seconds");
    let m2, ok2 = audioplay::meta_get("a.rpf@0x1000", 200);
    check::that(!ok2, "meta cache misses a changed size");
    let m3, ok3 = audioplay::meta_get("b.rpf@0x0", 300);
    check::that(!ok3, "meta cache forgot a key");
    audioplay::meta_clear();
    audioplay::parse_meta(bin[..bin.len - 3]);
    let m4, ok4 = audioplay::meta_get("a.rpf@0x0", 100);
    check::that(!ok4, "a cut meta cache loads empty");
}

fn bins() {
    var s: i16[>..] = [];
    for i in 48000 { s.push(((i % 100) * 300 - 15000) as i16); }
    var b: audioplay::Bin[>..] = [];
    audioplay::compute_bins(2, s, b);
    check::eq(b.len, 512, "waveform bin count");
    check::that(b[0].hi > 0.3 && b[0].lo < -0.3 && b[0].rms > 0.1, "waveform bin range");
    audioplay::compute_bins(1, s[..100], b);
    check::eq(b.len, 100, "waveform bins of a short track");
}

fn add_entry(name: const u8[:], offset: u64, size: u64, cat: index::Category) {
    let at, n = index::add_text(game::ix, name);
    game::ix.entries.push(index::Entry { archive: 0, offset: offset, size: size, kind: carve::Kind.Audio,
        category: cat, name_at: at, name_len: n, first_stream: 0, stream_count: 0, .. });
}

fn library() {
    index::clear_index(game::ix);
    let pa, pn = index::add_text(game::ix, "x64/audio.rpf");
    game::ix.archives.push(index::Archive { path_at: pa, path_len: pn, length: 0, stamp: 0, first_entry: 0, entry_count: 6 });
    add_entry("zeta_music", 0x5000, 9000, index::Category.Audio);
    add_entry("alpha_sfx", 0x1000, 500, index::Category.Audio);
    add_entry("engine_loop", 0x3000, 700, index::Category.Audio);
    add_entry("not_audio", 0x2000, 100, index::Category.Binary);
    add_entry("beta_sfx", 0x4000, 800, index::Category.Audio);
    add_entry("pending", 0x6000, 50, index::Category.Audio);
    game::generation++;
    audioplay::meta_clear();
    audioplay::meta_loaded = true;
    audioplay::meta_put("x64/audio.rpf@0x5000", meta(9000, awc::AudioGroup.MusicAndStreams, 2, 120.0, awc::FEATURE_MULTICHANNEL));
    audioplay::meta_put("x64/audio.rpf@0x1000", meta(500, awc::AudioGroup.SmallSfxBanks, 3, 1.0, 0));
    audioplay::meta_put("x64/audio.rpf@0x3000", meta(700, awc::AudioGroup.EnginesAndGranular, 5, 9.0, awc::FEATURE_GRANULAR));
    audioplay::meta_put("x64/audio.rpf@0x4000", meta(801, awc::AudioGroup.SmallSfxBanks, 2, 0.5, 0));

    audiolib::build_all_items();
    audiolib::update_group_counts();
    check::eq(audiolib::items.len, 5, "library keeps the audio entries");
    check::eq(audiolib::counts[0], 5, "All Audio count");
    check::eq(audiolib::counts[1], 1, "Music & Long Streams count");
    check::eq(audiolib::counts[3], 1, "Engines & Granular count");
    check::eq(audiolib::counts[6], 1, "Small banks count, the stale size not counted");
    check::eq(audiolib::counts[8], 2, "Unclassified count (stale and missing)");

    audiolib::group = 0;
    audiolib::sort_by = audiolib::SORT_OFFSET;
    audiolib::apply_filter();
    check::eq(audiolib::filtered.len, 5, "all rows shown");
    check::that(audiolib::display(audiolib::items[audiolib::filtered[0]]) == "alpha_sfx", "offset order first");
    check::that(audiolib::list_info == "5 audio entries", "list info all");

    audiolib::sort_by = audiolib::SORT_LONGEST;
    audiolib::apply_filter();
    check::that(audiolib::display(audiolib::items[audiolib::filtered[0]]) == "zeta_music", "longest track first");
    audiolib::sort_by = audiolib::SORT_TRACKS;
    audiolib::apply_filter();
    check::that(audiolib::display(audiolib::items[audiolib::filtered[0]]) == "engine_loop", "most tracks first");
    audiolib::sort_by = audiolib::SORT_NAME;
    audiolib::apply_filter();
    check::that(audiolib::display(audiolib::items[audiolib::filtered[4]]) == "zeta_music", "name order last");

    audiolib::set_group(8);
    check::eq(audiolib::filtered.len, 2, "Unclassified group rows");
    audiolib::set_group(0);
    audiolib::only_streams = true;
    audiolib::apply_filter();
    check::eq(audiolib::filtered.len, 1, "streams only");
    check::that(audiolib::list_info == "1 of 5 audio entries", "list info filtered");
    audiolib::only_streams = false;
    audiolib::search_applied.append("0X3000");
    audiolib::apply_filter();
    check::eq(audiolib::filtered.len, 1, "search matches the offset text");
    audiolib::search_applied.resize(0);
    audiolib::search_applied.append("pending scan");
    audiolib::apply_filter();
    check::eq(audiolib::filtered.len, 2, "search matches the group label");
    audiolib::search_applied.resize(0);

    let f = audiolib::format_text(audiolib::items[2].meta);
    check::that(f == "Bank \xc2\xb7 48kHz \xc2\xb7 Granular", "format text");
    check::that(audiolib::format_text(audioplay::unknown_meta(1)) == "AWC", "format text before a scan");
}

fn track(n: i32, title: const u8[:], kind: const u8[:], ms: i32, chatter: bool) -> radio::Track {
    radio::Track { number: n, title: radio::keep(title), artist: radio::keep(""), kind: radio::keep(kind), duration_ms: ms,
                   size_bytes: (n * 10) as u64, archive: radio::keep("audio.rpf"), bank: radio::ref_of_row(0), playable: true,
                   stream_id: 0, stream_index: 0, chatter: chatter }
}

fn radio_logic() {
    var a: u8[>..] = [];
    radio::normalize_name(a, "Core.RadioStation.RADIO_LOS_SANTOS");
    check::that(a == "LOSSANTOS", "normalize drops the station prefixes");
    check::eq(radio::match_score("LOSSANTOS", "LOSSANTOS"), 1009, "exact match score");
    check::eq(radio::match_score("SANTOS", "LOSSANTOS"), 206, "contained match score");
    check::eq(radio::match_score("ABC", "ABCDEF"), 0, "short names do not match");

    radio::init_text();
    radio::playlist.clear();
    radio::playlist.push(track(1, "Bravo", "Song", 200000, false));
    radio::playlist.push(track(2, "alpha", "Chatter", 5000, true));
    radio::playlist.push(track(3, "Charlie", "Song", 100000, false));
    radio::playlist.push(track(4, "Delta", "Ad", 40000, true));
    radio::playlist_mode = true;
    radio::selected_station = -1;
    radio::station_sort = radio::COL_NUMBER;
    radio::station_desc = false;
    radio::station_kind = 0;
    radio::apply_station_track_view();
    check::eq(radio::playlist_view[0], 0, "playlist natural order");
    radio::sort_station_by(radio::COL_TITLE);
    check::eq(radio::playlist_view[0], 1, "playlist title order ignores case");
    radio::sort_station_by(radio::COL_TITLE);
    check::eq(radio::playlist_view[0], 3, "the same column again descends");
    radio::sort_station_by(radio::COL_DURATION);
    check::eq(radio::playlist_view[0], 1, "playlist duration order");
    radio::set_station_kind(radio::KIND_SONGS);
    check::eq(radio::playlist_view.len, 2, "songs only");
    check::that(radio::station_playlist_info == "Station  |  2 of 4 entries", "playlist info");
    radio::set_station_kind(radio::KIND_CHATTER);
    check::eq(radio::playlist_view.len, 2, "chatter and ads");
    radio::set_station_kind(radio::KIND_HOSTS);
    check::eq(radio::playlist_view.len, 0, "no host lines among songs and chatter");
    radio::set_station_kind(0);
    radio::playlist_mode = false;

    radio::stations.clear();
    let names = ["zulu", "Alpha", "mike"];
    for n in names {
        radio::stations.push(radio::Station { key: radio::keep(n), name: radio::keep(n), bank_count: 0, song_count: 0, track_count: 0 });
    }
    radio::stations[2].bank_count = 1;
    radio::station_search.resize(0);
    radio::station_search.append("l");
    radio::apply_station_filter();
    check::eq(radio::station_view.len, 2, "station search");
    check::eq(radio::station_view[0], 1, "stations by name without links");
    radio::stations[0].song_count = 3;
    radio::sort_stations_in_place();
    check::eq(radio::station_view.len, 2, "in-place sort keeps the filtered stations");
    check::eq(radio::station_view[0], 0, "a station with links sorts first");
    radio::station_search.resize(0);
    radio::stations.clear();
    radio::station_view.clear();

    var utf16: u8[>..] = [0xff, 0xfe];
    for c in "Core.RadioStation.X = Y" { utf16.push(c); utf16.push(0); }
    var out: u8[>..] = [];
    radio::decode_text(utf16, out);
    check::that(out == "Core.RadioStation.X = Y", "registry text from UTF-16 LE");
}

// The player offline: a track plays, its position advances, and at its end
// Auto-Play goes on to the next track.
fn player() {
    check::that(audioplay::use_offline(), "offline mixer opened");
    audioplay::tracks.clear();
    audioplay::pcm.clear();
    audioplay::bins.clear();
    for k in 2 {
        let at = audioplay::pcm.len;
        for i in 4800 { audioplay::pcm.push(((i % 48) * 500) as i16); }
        audioplay::tracks.push(audioplay::Track { index: k as i32, channels: 1, rate: 48000, stream_id: (0x10 + k) as u32,
                                                  at: at, len: 4800, bin_at: 0, bin_count: 0, title: [], artist: [] });
    }
    audioplay::open = true;
    audioplay::auto_play = true;
    audioplay::select_quiet(0);
    check::that(audioplay::duration == 0.1, "track duration");
    audioplay::play();
    check::that(audioplay::playing, "playing");
    var buf: f32[>..] = [];
    buf.resize(2 * 2400, 0.0);
    audio::render(buf);
    audioplay::poll();
    check::that(audioplay::position > 0.04 && audioplay::position < 0.06, str("position after 50 ms: ", audioplay::position));
    audioplay::pause();
    check::that(!audioplay::playing && audioplay::position > 0.04, "pause keeps the position");
    audioplay::play();
    audio::render(buf);
    audio::render(buf);
    audioplay::poll();
    check::that(audioplay::ev_ended, "the track ended");
    check::eq(audioplay::selected, 1, "auto-play selected the next track");
    check::that(audioplay::playing, "auto-play started it");
    check::eq(audioplay::track_of_stream(0x11), 1, "track by stream id");
    audioplay::stop();
    audioplay::close();
    audio::close();
}

// Polls the player until its decode is done, at most about five seconds.
fn wait_loaded() {
    for k in 250 {
        audioplay::poll();
        if !audioplay::loading && audioplay::decode_thread < 0 { return; }
        sleep_ms(20);
    }
}

// The decode worker: quick switching decodes only the last entry, a switch
// during a decode ends with the new entry, and the cancel queue's protocol.
fn decoding() {
    var packets: u8[][>..] = [];
    var tone: i16[>..] = [];
    encode_tone(10, packets, tone);
    var body: u8[>..] = [];
    pack_blocks(packets, body);
    var file: u8[>..] = [];
    file.append(build_opus_awc(body, 10 * 960, 0x501));
    let second = 0x4000;
    while file.len < second { file.push(0); }
    file.append(build_opus_awc(body, 10 * 960, 0x502));
    let dir = check::tmp("crabforge_gui_audio");
    make_dir(dir);
    var path: u8[>..] = [];
    fsutil::join(path, dir, "x.rpf");
    check::that(write_file(path, file), "decode test archive written");

    index::clear_index(game::ix);
    let pa, pn = index::add_text(game::ix, "x.rpf");
    game::ix.archives.push(index::Archive { path_at: pa, path_len: pn, length: file.len, stamp: 0, first_entry: 0, entry_count: 2 });
    add_entry("first", 0, second as u64, index::Category.Audio);
    add_entry("second", second as u64, (file.len - second) as u64, index::Category.Audio);
    game::root.clear();
    game::root.append(dir);
    audioplay::auto_start = false;

    audioplay::open_entry(game::ix.entries[0]);
    audioplay::open_entry(game::ix.entries[1]);
    wait_loaded();
    check::eq(audioplay::tracks.len, 1, "quick switching decodes one entry");
    if audioplay::tracks.len == 1 { check::eq(audioplay::tracks[0].stream_id, 0x502, "the last selection is the one decoded"); }
    let want = str("1 track(s)    ", audioplay::size_text(game::ix.entries[1].size));
    check::that(audioplay::info == want, str("decoded info: ", audioplay::info));

    audioplay::open_entry(game::ix.entries[0]);
    for k in 100 {
        audioplay::poll();
        if audioplay::decode_thread >= 0 { break; }
        sleep_ms(5);
    }
    audioplay::open_entry(game::ix.entries[1]);
    wait_loaded();
    check::eq(audioplay::tracks.len, 1, "a switch during a decode keeps one entry's tracks");
    if audioplay::tracks.len == 1 { check::eq(audioplay::tracks[0].stream_id, 0x502, "a switch during a decode ends with the new entry"); }
    audioplay::close();
    wait_loaded();

    while audioplay::decode_cancelled(-99) {}
    qput(audioplay::CancelDecode { generation: 5 });
    check::that(audioplay::decode_cancelled(5), "a cancel reaches its worker");
    qput(audioplay::CancelDecode { generation: 4 });
    check::that(!audioplay::decode_cancelled(5), "a stale cancel is dropped");
    check::that(!audioplay::decode_cancelled(5), "and is gone");
}

// radio-songs-v1.json round trip over the archive decoding() wrote: an index
// row's bank and a nested one come back the same. Writes to the settings
// folder, which the test run points at a temporary XDG_DATA_HOME.
fn song_cache() {
    radio::init_text();
    var list: radio::Song[>..] = [];
    let row_ref = radio::ref_of_row(1);
    list.push(radio::Song { name: radio::keep("TEST_SONG"), display: radio::keep("Test Song"), artist: radio::keep("Someone"),
                            hash_b: 0xabcdef01, stream_id: 0x0bcdef01, duration_ms: 183000, size_bytes: 5000,
                            archive: radio::keep("x.rpf"), bank_key: radio::keep("x.rpf@0x4000"), bank: row_ref,
                            stream_index: 0, bank_streams: 1 });
    let nested = radio::Ref { row: -1, archive: 0, offset: 0x100, size: 64, name: radio::keep("song_100") };
    list.push(radio::Song { name: radio::keep("OTHER_SONG"), display: radio::keep("Other Song"), artist: radio::keep(""),
                            hash_b: 7, stream_id: 7, duration_ms: 1000, size_bytes: 64, archive: radio::keep("x.rpf"),
                            bank_key: radio::keep("x.rpf@0x0"), bank: nested, stream_index: 2, bank_streams: 3 });
    radio::save_song_cache("x.rpf", list);
    var back: radio::Song[>..] = [];
    check::that(radio::load_song_cache("x.rpf", back), "song cache loads what it saved");
    check::eq(back.len, 2, "song cache song count");
    if back.len == 2 {
        check::eq(back[0].hash_b, 0xabcdef01, "song cache hash");
        check::eq(back[0].duration_ms, 183000, "song cache duration");
        check::eq(back[0].bank.row, 1, "song cache bank found in the index");
        check::that(radio::txt(back[0].artist) == "Someone", "song cache artist");
        check::eq(back[1].bank.row, -1, "nested bank stays outside the index");
        check::that(radio::txt(back[1].bank.name) == "song_100", "nested bank name");
        check::eq(back[1].stream_index, 2, "song cache stream index");
    }
    check::that(!radio::load_song_cache("other.rpf", back), "song cache saved for another archive is refused");
    radio::delete_song_cache();
}

// RadioViewModel's host banks (C# b212b64): an unlabeled host-shaped bank is
// an unassigned host candidate; "Label as Host Lines" names it after the
// station and its streams join that station's playlist as host lines.
fn host_banks() {
    let dir = check::tmp("crabforge_gui_radio_host");
    make_dir(dir);
    var ids: u32[>..] = [];
    for k in 60 { ids.push(if k == 7 { 0 } else { (0x9000 + k) as u32 }); }
    let header = build_header(ids, 2, 48000 * 4, 48000);
    var path: u8[>..] = [];
    fsutil::join(path, dir, "audio.rpf");
    check::that(write_file(path, header), "host bank archive written");
    let size: u64 = 6 << 20;

    index::clear_index(game::ix);
    let pa, pn = index::add_text(game::ix, "audio.rpf");
    game::ix.archives.push(index::Archive { path_at: pa, path_len: pn, length: header.len, stamp: 0, first_entry: 0, entry_count: 1 });
    add_entry("radio_host_pool", 0, size, index::Category.Audio);
    game::root.clear();
    game::root.append(dir);
    stores::test_dir.clear();
    stores::test_dir.append(dir);
    audioplay::meta_clear();
    audioplay::meta_loaded = true;
    audioplay::meta_put("audio.rpf@0x0", meta(size, awc::AudioGroup.LargeSfxBanks, 60, 4.0, 0));

    radio::reset_all();
    radio::stations.push(radio::Station { key: radio::keep("Core.RadioStation.TEST_FM"), name: radio::keep("Test FM"),
                                          bank_count: 0, song_count: 0, track_count: 0 });
    radio::clear_station_runs();
    radio::build_all_banks();
    radio::update_group_counts();
    check::eq(radio::banks.len, 1, "a host-shaped bank is a radio bank");
    if radio::banks.len == 1 { check::that(radio::type_text(radio::banks[0]) == "Host / Large SFX", "host bank type text"); }
    check::eq(radio::counts[radio::GROUP_HOSTS], 1, "unassigned host count");
    check::eq(radio::counts[radio::GROUP_MUSIC], 0, "a host bank is no music bank");
    radio::group = radio::GROUP_HOSTS;
    radio::apply_filter();
    check::eq(radio::bank_view.len, 1, "host candidates listed");
    check::that(radio::list_info == "1 unassigned host candidate(s)", str("host list info: ", radio::list_info));

    radio::selected_station = 0;
    radio::selected_bank = 0;
    check::that(radio::can_label_bank_as_host(), "a bank and a station can be labeled");
    radio::label_bank_as_host();
    check::that(stores::label_of("audio.rpf@0x0") == "Test FM Host Voice Lines", "host label stored as the C# stores it");
    check::eq(radio::counts[radio::GROUP_HOSTS], 0, "a labeled bank is no longer unassigned");
    check::eq(radio::host_len[0], 59, "each stream with an id is a host line");
    check::eq(radio::stations[0].track_count, 59, "host lines count in the station badge");
    let at, n = radio::ensure_station_tracks(0);
    check::eq(n, 59, "host lines in the station playlist");
    if n == 59 {
        let first = radio::merged_tracks[at];
        check::eq(first.number, 1, "host lines numbered from 1");
        check::that(radio::txt(first.title) == "Radio host VLs 001", "host line title");
        check::that(radio::txt(first.kind) == "Host" && first.chatter, "host line kind");
        check::eq(first.duration_ms, 4000, "host line duration");
        let eighth = radio::merged_tracks[at + 7];
        check::that(radio::txt(eighth.title) == "Radio host VLs 009", "the stream without an id is skipped, its number kept");
        check::eq(eighth.stream_index, 8, "host line stream index");
    }

    radio::playlist.clear();
    radio::playlist.append(radio::merged_tracks[at..at + n]);
    radio::playlist_mode = true;
    radio::station_kind = 0;
    radio::set_station_kind(radio::KIND_HOSTS);
    check::eq(radio::playlist_view.len, 59, "Host Lines filter");
    radio::set_station_kind(radio::KIND_SONGS);
    check::eq(radio::playlist_view.len, 0, "host lines are no songs");
    radio::set_station_kind(0);

    check::eq(radio::round_half_even(2.5), 2, "Math.Round ties to even");
    check::eq(radio::round_half_even(3.5), 4, "Math.Round ties to even up");
    check::eq(radio::round_half_even(2.6), 3, "Math.Round above a half");

    stores::set_label("audio.rpf@0x0", "");
    stores::test_dir.clear();
    radio::reset_all();
    radio::group = radio::GROUP_ALL;
    radio::playlist_mode = false;
}

fn ::test_gui_audio() {
    gui_audio_test::texts();
    gui_audio_test::meta_cache();
    gui_audio_test::bins();
    gui_audio_test::library();
    gui_audio_test::radio_logic();
    gui_audio_test::player();
    gui_audio_test::decoding();
    gui_audio_test::song_cache();
    gui_audio_test::host_banks();
}
