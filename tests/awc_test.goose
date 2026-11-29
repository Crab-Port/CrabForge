import std;
import math;
import core.bytes;
import core.hashing.joaat;
import core.awc.file;
import core.awc.decoder;
import core.awc.radio_catalog;
import core.awc.radio_metadata;
import tests.check;

// The encoder half of libopus, only the tests need it.
extern "opus" {
    fn opus_encoder_create(fs: i32, channels: i32, application: i32, error: i32&) -> u64;
    fn opus_encoder_destroy(st: u64);
    fn opus_encode(st: u64, pcm: const i16&, frame_size: i32, data: u8&, max_data_bytes: i32) -> i32;
}

let OPUS_APPLICATION_AUDIO: i32 = 2049;

fn put(b: u8[:], at: i64, v: u64, n: i64) {
    for i in n { b[at + i] = ((v >> (8 * i)) & 0xFF) as u8; }
}

fn zeros(n: i64) -> u8[>..] {
    var b: u8[>..] = [];
    b.push_n(0, n);
    return b;
}

fn chunk_word(tag: u8, size: u64, offset: u64) -> u64 { (tag as u64) << 56 | size << 28 | offset }

// AudioClassifierTests.BuildBankAwc: format and data chunks per stream, the
// data pointing past the buffer as in a truncated 64 KB header probe.
fn build_bank_awc(flags: u16, sc: i64, samples: u32, rate: i64, extras: const u8[:]) -> u8[>..] {
    let per_stream = 2 + extras.len;
    let doff = 16 + sc * 4 + sc * per_stream * 8;
    let format_size = 10;
    let total = doff + sc * format_size;
    var buf = zeros(total);
    buf[..4].copy_from("ADAT");
    put(buf, 6, flags, 2);
    put(buf, 8, sc as u64, 4);
    put(buf, 12, doff as u64, 4);
    for s in sc { put(buf, 16 + s * 4, (per_stream << 29 | (s + 1)) as u64, 4); }
    var chunk_pos = 16 + sc * 4;
    var payload = doff;
    for s in sc {
        put(buf, chunk_pos, chunk_word(awc::TAG_FORMAT, format_size as u64, payload as u64), 8);
        chunk_pos += 8;
        put(buf, payload, samples, 4);
        put(buf, payload + 8, rate as u64, 2);
        payload += format_size;
        put(buf, chunk_pos, chunk_word(awc::TAG_DATA, 100000, (total + s * 4096) as u64), 8);
        chunk_pos += 8;
        for tag in extras {
            put(buf, chunk_pos, chunk_word(tag, 16, doff as u64), 8);
            chunk_pos += 8;
        }
    }
    return buf;
}

fn build_multichannel_awc(channels: i64, samples: u32, rate: i64) -> u8[>..] {
    let doff = 16 + 4 + 2 * 8;
    let sf_size = 12 + channels * 16;
    var buf = zeros(doff + sf_size);
    buf[..4].copy_from("ADAT");
    put(buf, 6, 0xFF25, 2);
    put(buf, 8, 1, 4);
    put(buf, 12, doff as u64, 4);
    put(buf, 16, 2 << 29, 4);
    put(buf, 20, chunk_word(awc::TAG_STREAM_FORMAT, sf_size as u64, doff as u64), 8);
    put(buf, 28, chunk_word(awc::TAG_DATA, 500000, (doff + sf_size) as u64), 8);
    put(buf, doff, 1, 4);
    put(buf, doff + 4, 0x8000, 4);
    put(buf, doff + 8, channels as u64, 4);
    for c in channels {
        put(buf, doff + 12 + c * 16 + 4, samples, 4);
        put(buf, doff + 12 + c * 16 + 10, rate as u64, 2);
    }
    return buf;
}

// RadioMetadataTests.BuildHeader.
fn build_header(ids: const u32[:], per_stream: i64, sample_count: u32 = 48000, rate: i64 = 48000) -> u8[>..] {
    let sc = ids.len;
    let doff = 16 + sc * 4 + sc * per_stream * 8;
    let format_size = 10;
    let payload_area = sc * format_size;
    var buf = zeros(doff + payload_area);
    buf[..4].copy_from("ADAT");
    put(buf, 6, 0xFF20, 2);
    put(buf, 8, sc as u64, 4);
    put(buf, 12, doff as u64, 4);
    for id, s in ids { put(buf, 16 + s * 4, (per_stream as u64) << 29 | (id & 0x1FFFFFFF), 4); }
    var chunk_pos = 16 + sc * 4;
    var payload = doff;
    for s in sc {
        put(buf, chunk_pos, chunk_word(awc::TAG_FORMAT, format_size as u64, payload as u64), 8);
        chunk_pos += 8;
        put(buf, payload, sample_count, 4);
        put(buf, payload + 8, rate as u64, 2);
        payload += format_size;
        for k in 1..per_stream {
            put(buf, chunk_pos, chunk_word(awc::TAG_DATA, 100, (doff + payload_area) as u64), 8);
            chunk_pos += 8;
        }
    }
    return buf;
}

fn has(features: u8, flag: u8) -> bool { (features & flag) != 0 }

fn test_audio_classifier() {
    let music = build_multichannel_awc(2, 48000 * 180, 48000);
    let m, ok = awc::inspect_header(music, 6000000);
    check::that(ok, "classifier music inspected");
    check::eq(m.stream_count, 2, "classifier music stream count");
    check::eq(m.sample_rate, 48000, "classifier music rate");
    check::that(has(m.features, awc::FEATURE_MULTICHANNEL), "classifier music multichannel");
    check::that(m.max_track_seconds >= 179.0 && m.max_track_seconds <= 181.0, "classifier music seconds");
    check::eq(awc::classify(m, 6000000), awc::AudioGroup.MusicAndStreams, "classifier music group");

    let stems = build_multichannel_awc(4, 48000 * 120, 48000);
    let sm, sok = awc::inspect_header(stems, 9000000);
    check::that(sok, "classifier stems inspected");
    check::eq(sm.stream_count, 4, "classifier stems stream count");
    check::eq(awc::classify(sm, 9000000), awc::AudioGroup.MultichannelStems, "classifier stems group");

    let engine = build_bank_awc(0xFF21, 18, 48000 * 2, 48000, "\x5A\xD9");
    let em, eok = awc::inspect_header(engine, 600000);
    check::that(eok, "classifier granular inspected");
    check::that(has(em.features, awc::FEATURE_GRANULAR), "classifier granular flag");
    check::eq(awc::classify(em, 600000), awc::AudioGroup.EnginesAndGranular, "classifier granular group");

    let voice = build_bank_awc(0xFF02, 12, 32000 * 3, 32000, "\x5C\xB2");
    let vm, vok = awc::inspect_header(voice, 300000);
    check::that(vok, "classifier dialogue inspected");
    check::eq(vm.sample_rate, 32000, "classifier dialogue rate");
    check::that(has(vm.features, awc::FEATURE_LOW_SAMPLE_RATE), "classifier dialogue low rate");
    check::that(has(vm.features, awc::FEATURE_SPEECH_CHUNKS), "classifier dialogue speech");
    check::eq(awc::classify(vm, 300000), awc::AudioGroup.DialogueAndVoice, "classifier dialogue group");

    let counts: i64[3] = [25, 5, 1];
    let groups: awc::AudioGroup[3] = [awc::AudioGroup.LargeSfxBanks, awc::AudioGroup.SmallSfxBanks,
                                      awc::AudioGroup.SingleShortSounds];
    for n, i in counts {
        let bank = build_bank_awc(0xFF02, n, 48000, 48000, "");
        let bm, bok = awc::inspect_header(bank, 120000);
        check::that(bok, str("classifier sfx ", n, " inspected"));
        check::eq(awc::classify(bm, 120000), groups[i], str("classifier sfx ", n, " group"));
    }

    check::that(awc::label(awc::AudioGroup.LargeSfxBanks) == "Large SFX Banks (10+)", "classifier label");
    check::that(awc::glyph(awc::AudioGroup.MusicAndStreams) == "\xEE\xA3\x96", "classifier glyph U+E8D6");
    check::that(awc::description(awc::AudioGroup.Unknown) == "AWCs whose headers could not be parsed inside the preview prefix",
                "classifier description");
}

fn test_radio_catalog() {
    let text = """
        {
          "names": [
            { "hash32": "0x1234ABCD", "title": "TEST_TITLE", "artist": "TEST_ARTIST" },
            { "hash32": "0x11111111", "title": "TEST_TITLE", "artist": "" }
          ],
          "recordings": [
            { "archive": "test.rpf", "offset": 4096, "role": "music", "native_name": "TEST_TITLE", "hash_b": "0x1234ABCD", "duration_hint_s": 123.5 },
            { "archive": "test.rpf", "offset": 8192, "role": "non-song", "native_name": "", "duration_hint_s": 4.5 }
          ],
          "stations": [
            { "key": "test_station", "name": "Test Station", "kind": "music", "members": [4096, 8192] }
          ]
        }
        """;
    var c = awc::RadioCatalogData { .. };
    check::that(awc::try_parse(c, text), "catalog parsed");
    let name = c.name_by_hash(0x1234ABCD);
    check::that(name != null, "catalog name found");
    if name { check::that(c.text(name.artist) == "TEST_ARTIST", "catalog name artist"); }
    let rec = c.recording_at("test.rpf", 4096);
    check::that(rec != null, "catalog recording found");
    if rec { check::eq(rec.duration_ms, 123500, "catalog recording duration"); }
    check::eq(c.stations.len, 1, "catalog single station");
    if c.stations.len == 1 {
        let st = c.stations[0];
        check::that(c.text(st.key) == "test_station", "catalog station key");
        let members = c.station_members(st);
        check::eq(members.len, 2, "catalog station member count");
        check::eq(members[0], 4096, "catalog station first member");
    }

    var bad = awc::RadioCatalogData { .. };
    check::that(!awc::try_parse(bad, """{"names":[]}"""), "catalog incomplete shape rejected");
}

fn test_station_registry() {
    let text = """
        # synthetic registry
        Core.RadioStation.TEST_ONE = Test One
        Core.RadioStation.TEST_TWO.Name = Test Two
        Core.RadioStation.TEST_ONE = Test One (duplicate)
        Something.Else = ignored
        Core.RadioStation.TEST_THREE
        Core.RadioStation.
        """;
    let stations = awc::parse_station_registry(text);
    check::eq(stations.len, 3, "registry station count");
    let keys: const u8[:][3] = ["Core.RadioStation.TEST_ONE", "Core.RadioStation.TEST_TWO", "Core.RadioStation.TEST_THREE"];
    let names: const u8[:][3] = ["Test One", "Test Two", "Test Three"];
    for s, i in stations {
        if i < 3 {
            check::that(s.key == keys[i], str("registry key ", i));
            check::that(s.display_name == names[i], str("registry name ", i));
        }
    }
    check::eq(awc::parse_station_registry("Core.Other.RADIO_ONE\nno keys here").len, 0, "registry without keys");

    check::that(awc::format_station_name("ALPHA_BETA") == "Alpha Beta", "format upper");
    check::that(awc::format_station_name("MixedCase") == "MixedCase", "format mixed");
    check::that(awc::format_station_name("radio-one") == "Radio One", "format lower");
    check::that(awc::format_station_name("SAMPLE_FM") == "Sample FM", "format acronym FM");
    check::that(awc::format_station_name("DJ_TEST") == "DJ Test", "format acronym DJ");
    check::that(awc::format_station_name("TEST_UK") == "Test UK", "format acronym UK");
    check::that(awc::format_station_name("USA_TEST") == "USA Test", "format acronym USA");
}

fn test_stream_header() {
    let ids: u32[3] = [0x123, 0xABCD, 0x0ABCDEF1];
    let header = build_header(ids, 2);
    let got = awc::read_stream_ids(header);
    check::that(got == ids[..], "stream ids in order");

    let single: u32[1] = [0x42];
    let infos = awc::read_stream_infos(build_header(single, 2, 48000, 48000));
    check::eq(infos.len, 1, "stream infos single");
    if infos.len == 1 {
        check::eq(infos[0].id, 0x42, "stream info id");
        check::eq(infos[0].payload_bytes, 10 + 100, "stream info payload");
        check::that(infos[0].seconds >= 0.99 && infos[0].seconds <= 1.01, "stream info seconds");
        check::eq(infos[0].sample_rate, 48000, "stream info rate");
        check::eq(infos[0].channels, 1, "stream info channels");
    }
}

fn check_kind(size: u64, streams: i64, group: awc::AudioGroup, want: awc::RadioBankKind, what: const u8[:]) {
    let kind, known = awc::classify(size, streams, group);
    check::that(known && kind == want, what);
}

fn check_no_kind(size: u64, streams: i64, group: awc::AudioGroup, what: const u8[:]) {
    let kind, known = awc::classify(size, streams, group);
    check::that(!known, what);
}

fn test_radio_classify() {
    let large: u64 = 40 << 20;
    check_kind(large, 3, awc::AudioGroup.Unknown, awc::RadioBankKind.Music, "radio large 3");
    check_kind(large, 250, awc::AudioGroup.Unknown, awc::RadioBankKind.Music, "radio large 250");
    check_kind(large, 2, awc::AudioGroup.Unknown, awc::RadioBankKind.Mix, "radio large 2");
    check_no_kind(large, 251, awc::AudioGroup.Unknown, "radio large 251");
    check_no_kind(large, 1, awc::AudioGroup.Unknown, "radio large 1");

    let small: u64 = 1 << 20;
    check_kind(small, 3, awc::AudioGroup.MusicAndStreams, awc::RadioBankKind.Music, "radio small music 3");
    check_kind(small, 4, awc::AudioGroup.MultichannelStems, awc::RadioBankKind.Music, "radio small stems 4");
    check_kind(small, 2, awc::AudioGroup.MusicAndStreams, awc::RadioBankKind.Mix, "radio small music 2");
    check_no_kind(small, 3, awc::AudioGroup.Unknown, "radio small unknown");
    check_no_kind(small, 300, awc::AudioGroup.MusicAndStreams, "radio small 300");

    check::that(awc::label(awc::RadioBankKind.Mix) == "Two-Stream Mix", "radio label mix");
    check::that(awc::description(awc::RadioBankKind.Music, false) == "Every radio music bank, mix, and host candidate",
                "radio description of no kind");
    check::that(awc::label(awc::RadioBankKind.Host) == "Host / Voice", "radio label host");
    check::that(awc::description(awc::RadioBankKind.Host, true) ==
                "Unlabeled host-shaped voice banks: 5-30 MiB, 50-500 streams, short clips", "radio description host");
}

// RadioMetadataTests: host voice labels, their stations, host bank shapes.
fn test_radio_host() {
    let labels: const u8[:][7] = ["Test FM Host Voice Lines", "TestFM Host Voice Lines", "Test FM Voice Lines", "Test FM DJ Voice",
                                  "Test FM", "Test FM Music Bank", "Ghost Town"];
    let is_host: bool[7] = [true, true, true, true, false, false, false];
    for l, i in labels { check::eq(awc::looks_like_host_voice_label(l), is_host[i], str("host voice label: ", l)); }
    check::that(!awc::looks_like_host_voice_label(""), "host voice label: empty");

    let targets: const u8[:][7] = ["Test FM Host Voice Lines", "TestFM Host Voice Lines", "Test FM - Host Voice Lines",
                                   "Alpha Rock Host Voice Lines", "Test FM Host Voice Lines", "Test FM Extra Host Voice Lines", ""];
    let stations: const u8[:][7] = ["Test FM", "Test FM", "Test FM", "Alpha Rock", "Alpha Rock", "Test FM", "Test FM"];
    let matches: bool[7] = [true, true, true, true, false, true, false];
    for t, i in targets {
        check::eq(awc::label_targets_station(t, stations[i]), matches[i], str("host label station: ", t, " / ", stations[i]));
    }

    let counts: i64[7] = [50, 287, 500, 49, 501, 287, 287];
    let groups: awc::AudioGroup[7] = [awc::AudioGroup.DialogueAndVoice, awc::AudioGroup.LargeSfxBanks, awc::AudioGroup.DialogueAndVoice,
                                      awc::AudioGroup.DialogueAndVoice, awc::AudioGroup.DialogueAndVoice, awc::AudioGroup.MusicAndStreams,
                                      awc::AudioGroup.Unknown];
    let candidates: bool[7] = [true, true, true, false, false, false, false];
    for n, i in counts { check::eq(awc::looks_like_host_candidate(n, groups[i]), candidates[i], str("host candidate shape ", i)); }

    let sizes: u64[7] = [13 << 20, 5 << 20, 30 << 20, 5 << 20, 4 << 20, 31 << 20, 13 << 20];
    let streams: i64[7] = [287, 50, 500, 287, 287, 287, 287];
    let anchor_groups: awc::AudioGroup[7] = [awc::AudioGroup.LargeSfxBanks, awc::AudioGroup.LargeSfxBanks, awc::AudioGroup.LargeSfxBanks,
                                             awc::AudioGroup.DialogueAndVoice, awc::AudioGroup.LargeSfxBanks, awc::AudioGroup.LargeSfxBanks,
                                             awc::AudioGroup.LargeSfxBanks];
    let longest: f32[7] = [4.5, 0.0, 10.0, 4.5, 4.5, 4.5, 10.1];
    let anchors: bool[7] = [true, true, true, false, false, false, false];
    for z, i in sizes {
        check::eq(awc::looks_like_host_anchor_shape(z, streams[i], anchor_groups[i], longest[i]), anchors[i], str("host anchor shape ", i));
    }
}

// RadioMetadataTests.BuildSongConfig: a kind-12 song record and a kind-2 one after it.
fn build_song_config(name: const u8[:], sound_record: u32) -> u8[>..] {
    var song_len = (12 + name.len + 1 + 15) & ~15;
    song_len += 16;
    var region = zeros(4 + song_len + 32);
    put(region, 0, awc::CONFIG_MAGIC, 4);
    let song_start = 4;
    region[song_start] = 12;
    for k in 1..5 { region[song_start + k] = 0xAA; }
    region[song_start + 8] = 0x11;
    region[song_start + 9] = 0x22;
    region[song_start + 10] = 0x33;
    region[song_start + 11] = 0x44;
    region[song_start + 12..song_start + 12 + name.len].copy_from(name);
    let song_end = song_start + song_len;
    put(region, song_end - 12, 1, 4);
    put(region, song_end - 8, sound_record, 4);
    put(region, song_end - 4, 0, 4);
    let other_start = song_end;
    region[other_start] = 2;
    return wrap_config(region, [song_start, other_start]);
}

fn build_artist_config(name: const u8[:], sound_record: u32) -> u8[>..] {
    let record_len = 76;
    var region = zeros(4 + record_len);
    put(region, 0, awc::CONFIG_MAGIC, 4);
    let start = 4;
    region[start] = 7;
    region[start + 5..start + 5 + name.len].copy_from(name);
    put(region, start + record_len - 4, sound_record, 4);
    return wrap_config(region, [start]);
}

// The config header, the data region and an index of the given record offsets.
fn wrap_config(region: const u8[:], offsets: const i64[:]) -> u8[>..] {
    let size = region.len;
    var out = zeros(8 + size + 20 + offsets.len * 8);
    put(out, 0, 99, 4);
    put(out, 4, size as u64, 4);
    out[8..8 + size].copy_from(region);
    let index_at = 8 + size;
    put(out, index_at, 4, 4);
    put(out, index_at + 8, 4, 4);
    put(out, index_at + 16, offsets.len as u64, 4);
    for off, i in offsets {
        put(out, index_at + 20 + i * 8, 0xAAAA0001 + i as u64, 4);
        put(out, index_at + 24 + i * 8, off as u64, 4);
    }
    return out;
}

fn test_radio_config() {
    let song = build_song_config("TEST_SONG", 0x1234);
    let records, ok = awc::try_parse_indexed_config(song);
    check::that(ok, "config indexed parsed");
    check::eq(records.len, 2, "config record count");
    let songs = awc::parse_song_names(song);
    check::eq(songs.len, 1, "config single song");
    for s in songs {
        check::that(s.name == "TEST_SONG", "config song name");
        check::eq(s.sound_record_index, 0x1234, "config song sound record");
        check::eq(s.hash_b, hashing::joaat("TEST_SONG"), "config song hash");
    }

    let artists = awc::parse_artist_names(build_artist_config("TEST_ARTIST", 0x1234));
    check::eq(artists.len, 1, "config single artist");
    for a in artists {
        check::that(a.name == "TEST_ARTIST", "config artist name");
        check::eq(a.sound_record_index, 0x1234, "config artist sound record");
        check::eq(a.hash, hashing::joaat("TEST_ARTIST"), "config artist hash");
    }

    var blob = zeros(128);
    put(blob, 4, 123456, 4);
    blob[8] = 0x0C;
    blob[9] = 0x01;
    put(blob, 10, 0x002A, 2);
    blob[12..16].copy_from("\x02\x00\x0C\x00");
    put(blob, 16, 0x11112222, 4);
    put(blob, 20, 0xABCDEF01, 4);
    blob[24..28].copy_from("\x00\x00\x02\x23");
    let music = awc::parse_music_records(blob);
    check::eq(music.len, 1, "music single record");
    if music.len == 1 {
        check::eq(music[0].hash_a, 0x11112222, "music hash a");
        check::eq(music[0].hash_b, 0xABCDEF01, "music hash b");
        check::eq(music[0].stream_id, 0x0BCDEF01, "music stream id");
        check::eq(music[0].duration_ms, 123456, "music duration");
        check::eq(music[0].config_id, 0x002A, "music config id");
    }
}

fn test_joaat() {
    check::eq(hashing::joaat(""), 0, "joaat empty");
    check::eq(hashing::joaat("a"), 0xCA2E9442, "joaat a");
    check::eq(hashing::joaat("adder"), 0xB779A091, "joaat adder");
    check::eq(hashing::joaat("TEST_SONG"), 0xB74B2B22, "joaat TEST_SONG");
    check::eq(hashing::joaat("test_song"), 0xB74B2B22, "joaat lowers A-Z");
    check::eq(hashing::joaat("\xC3\xA9"), 0x7D4B7A55, "joaat UTF-16 unit");
}

fn test_awc_parse() {
    let bank = build_bank_awc(0xFF02, 3, 48000, 48000, "");
    check::that(awc::has_magic(bank), "awc magic");
    check::that(!awc::has_magic(bank[..15]), "awc magic needs 16 bytes");
    check::that(!awc::has_magic("RIFF0000WAVEfmt "), "awc magic other");
    let cut, cut_ok = awc::parse(bank, bank.len);
    check::that(!cut_ok, "awc parse rejects chunks past available");
    let f, ok = awc::parse(bank);
    check::that(ok, "awc parse");
    check::eq(f.streams.len, 3, "awc stream count");
    check::eq(f.extent, bank.len + 2 * 4096 + 100000, "awc extent");
    let want_ids: u32[3] = [1, 2, 3];
    check::that(f.stream_ids[..] == want_ids[..], "awc stream ids");
    check::that(!f.multichannel(), "awc not multichannel");
    let chunks = f.stream_chunks(1);
    check::eq(chunks.len, 2, "awc stream chunk count");
    if chunks.len == 2 {
        check::eq(chunks[0].tag, awc::TAG_FORMAT, "awc format chunk tag");
        check::eq(chunks[1].tag, awc::TAG_DATA, "awc data chunk tag");
        check::eq(chunks[1].size, 100000, "awc data chunk size");
    }
    var bad: u8[>..] = [];
    bad.append(bank);
    put(bad, 8, 0, 4);
    let bf, bok = awc::parse(bad);
    check::that(!bok, "awc parse rejects zero streams");
    let tf, tok = awc::parse(bank[..40]);
    check::that(!tok, "awc parse rejects a cut header");
}

// A 440 Hz tone, encoded to `frames` Opus packets of 20 ms mono.
fn encode_tone(frames: i64, packets: u8[][>..]&, pcm_out: i16[>..]&) {
    var err: i32 = 0;
    let enc = opus_encoder_create(48000, 1, OPUS_APPLICATION_AUDIO, err);
    check::eq(err, 0, "opus encoder created");
    defer opus_encoder_destroy(enc);
    var pcm: i16[960] = [0; 960];
    var buf: u8[1500] = [0; 1500];
    for f in frames {
        for i in 960 {
            let t = (f * 960 + i) / 48000.0;
            pcm[i] = round(sin(t * 440.0 * 6.283185307179586) * 12000.0) as i16;
        }
        pcm_out.append(pcm);
        let n = opus_encode(enc, pcm[0], 960, buf[0], 1500);
        check::that(n > 0, "opus encode");
        packets.push(buf[..max(n, 0)]);
    }
}

// Opus packets laid out as AWC stream data: u16-prefixed, in 2048-byte blocks.
fn pack_blocks(packets: const u8[][:], out: u8[>..]&) {
    var used = 0;
    for p in packets {
        if used + 2 + p.len > 2048 {
            out.push_n(0, 2048 - used);
            used = 0;
        }
        put_append(out, p.len as u64, 2);
        out.append(p);
        used += 2 + p.len;
    }
    if used > 0 { out.push_n(0, 2048 - used); }
}

fn put_append(out: u8[>..]&, v: u64, n: i64) {
    for i in n { out.push(((v >> (8 * i)) & 0xFF) as u8); }
}

// The best normalized correlation of b against a over Opus's delay window.
fn best_correlation(a: const i16[:], b: const i16[:]) -> f64 {
    var best = 0.0;
    for lag in 0..400 {
        var ab = 0.0;
        var aa = 0.0;
        var bb = 0.0;
        for i in 1000..a.len - 400 {
            let x: f64 = a[i];
            let y: f64 = b[i + lag];
            ab += x * y;
            aa += x * x;
            bb += y * y;
        }
        if aa > 0.0 && bb > 0.0 { best = max(best, ab / sqrt(aa * bb)); }
    }
    return best;
}

// One stream: a data chunk of Opus blocks and a format chunk naming 48 kHz.
fn build_opus_awc(body: const u8[:], samples: u32, id: u32) -> u8[>..] {
    let doff = 16 + 4 + 2 * 8;
    var buf = zeros(doff + 10);
    buf[..4].copy_from("ADAT");
    put(buf, 6, 0xFF00, 2);
    put(buf, 8, 1, 4);
    put(buf, 12, doff as u64, 4);
    put(buf, 16, (2 << 29) | (id as u64), 4);
    put(buf, 20, chunk_word(awc::TAG_FORMAT, 10, doff as u64), 8);
    put(buf, 28, chunk_word(awc::TAG_DATA, body.len as u64, (doff + 10) as u64), 8);
    put(buf, doff, samples, 4);
    put(buf, doff + 8, 48000, 2);
    buf.append(body);
    return buf;
}

fn test_opus_decode() {
    var packets: u8[][>..] = [];
    var tone: i16[>..] = [];
    encode_tone(25, packets, tone);
    var body: u8[>..] = [];
    pack_blocks(packets, body);
    check::that(body.len > 2048, "opus packets span several blocks");
    let file = build_opus_awc(body, 25 * 960, 0x777);
    var count = 0;
    for a in awc::decode(file) {
        count++;
        check::eq(a.channels, 1, "opus decoded channels");
        check::eq(a.sample_rate, 48000, "opus decoded rate");
        check::eq(a.stream_id, 0x777, "opus decoded stream id");
        check::eq(a.samples.len, 25 * 960, "opus decoded sample count");
        check::that(best_correlation(tone, a.samples) > 0.9, "opus decoded tone matches");
        check::that(awc::seconds(a) == 0.5, "opus decoded seconds");
    }
    let none = awc::decode_until(file) { true };
    var cancelled = 0;
    for a in none { cancelled++; }
    check::eq(cancelled, 0, "opus decode cancelled before the first stream");
    let all = awc::decode_until(file) { false };
    var kept = 0;
    for a in all { kept++; }
    check::eq(kept, count, "opus decode not cancelled keeps every stream");
    check::eq(count, 1, "opus one stream decoded");
}

// A two-channel multichannel AWC: one 0x1800-byte block, each channel one
// 2048-byte frame of packets; channel 0 skips 100 samples, channel 1 is cut
// to 3000 samples at a declared 24 kHz.
fn test_opus_multichannel() {
    var packets: u8[][>..] = [];
    var tone: i16[>..] = [];
    encode_tone(5, packets, tone);
    var frame: u8[>..] = [];
    pack_blocks(packets, frame);
    check::eq(frame.len, 2048, "multichannel packets fit one frame");

    var blk = zeros(0x800);
    for c in 2 { put(blk, c * 24 + 4, 1, 4); }
    put(blk, 8, 100, 4);
    blk.append(frame);
    blk.append(frame);

    let doff = 16 + 4 + 2 * 8;
    let sf_size = 12 + 2 * 16;
    var buf = zeros(doff + sf_size);
    buf[..4].copy_from("ADAT");
    put(buf, 6, 0xFF04, 2);
    put(buf, 8, 1, 4);
    put(buf, 12, doff as u64, 4);
    put(buf, 16, (2 << 29) | 0x55, 4);
    put(buf, 20, chunk_word(awc::TAG_STREAM_FORMAT, sf_size as u64, doff as u64), 8);
    put(buf, 28, chunk_word(awc::TAG_DATA, blk.len as u64, (doff + sf_size) as u64), 8);
    put(buf, doff, 1, 4);
    put(buf, doff + 4, 0x1800, 4);
    put(buf, doff + 8, 2, 4);
    put(buf, doff + 12 + 4, 0, 4);
    put(buf, doff + 12 + 10, 48000, 2);
    put(buf, doff + 28 + 4, 3000, 4);
    put(buf, doff + 28 + 10, 24000, 2);
    buf.append(blk);

    var lens: i64[>..] = [];
    var rates: i64[>..] = [];
    for a in awc::decode(buf) {
        lens.push(a.samples.len);
        rates.push(a.sample_rate);
        check::eq(a.stream_id, 0x55, "multichannel stream id");
    }
    check::that(lens == [5 * 960 - 100, 3000], "multichannel skip and declared cut");
    check::that(rates == [48000, 24000], "multichannel per-channel rates");
}

fn test_wav() {
    let audio = awc::DecodedAudio { channels: 2, sample_rate: 44100, stream_id: 0, samples: [1, -1, 2, -2] };
    var wav: u8[>..] = [];
    awc::write_wav(wav, audio);
    check::eq(wav.len, 44 + 8, "wav length");
    check::that(wav[0..4] == "RIFF" && wav[8..16] == "WAVEfmt " && wav[36..40] == "data", "wav tags");
    check::eq(bytes::u32le(wav, 4), 36 + 8, "wav riff size");
    check::eq(bytes::u32le(wav, 16), 16, "wav fmt size");
    check::eq(bytes::u16le(wav, 20), 1, "wav pcm format");
    check::eq(bytes::u16le(wav, 22), 2, "wav channels");
    check::eq(bytes::u32le(wav, 24), 44100, "wav rate");
    check::eq(bytes::u32le(wav, 28), 44100 * 4, "wav byte rate");
    check::eq(bytes::u16le(wav, 32), 4, "wav blk align");
    check::eq(bytes::u16le(wav, 34), 16, "wav bits");
    check::eq(bytes::u32le(wav, 40), 8, "wav data size");
    check::eq(bytes::i16le(wav, 46), -1, "wav second sample");
}

fn test_awc() {
    test_joaat();
    test_awc_parse();
    test_audio_classifier();
    test_stream_header();
    test_station_registry();
    test_radio_classify();
    test_radio_host();
    test_radio_config();
    test_radio_catalog();
    test_wav();
    test_opus_decode();
    test_opus_multichannel();
}
