// The viewer's own audio (PreviewViewModel's AudioPlayer): its track list
// and one voice, for an AWC's tracks or a video's decoded sound. The mixer
// device, the volume and its file, and the waveform are gui/audio's,
// shared with the preview pane.

import std;
import audio;
import core.bytes;
import core.awc.decoder;
import gui.audio.player;
import gui.audio.waveform;
namespace viewer;

struct VTrack { index: i64, channels: i32, rate: i32, stream_id: u32, at: i64, len: i64, bin_at: i64, bin_count: i64 }

root struct TrackSet {
    tracks: VTrack[>..] = [],
    pcm: i16[>..] = [],
    bins: audioplay::Bin[>..] = [],
}

var vt = TrackSet {};
var vt_selected: i64 = -1;
var vt_playing = false;

var v_sound = audio::Sound { id: 0 };
var v_voice = audio::Voice { id: 0 };
var v_sound_track: i64 = -2;        // the track v_sound holds; -1 a video's sound
var v_offset = 0.0;                 // where the voice started, for the clock
var v_gain: f32 = -1.0;

fn add_track(t: LoadedTrack) {
    var b: audioplay::Bin[>..] = [];
    audioplay::compute_bins(t.channels, t.samples, b);
    vt.tracks.push(VTrack { index: t.index, channels: t.channels, rate: t.rate, stream_id: t.stream_id, at: vt.pcm.len,
                            len: t.samples.len, bin_at: vt.bins.len, bin_count: b.len });
    vt.pcm.append(t.samples);
    vt.bins.append(b);
    if vt_selected < 0 { vt_selected = 0; }
}

fn clear_tracks() {
    stop_viewer_audio();
    release_viewer_sound();
    vt.tracks.clear();
    vt.pcm.clear();
    vt.bins.clear();
    vt_selected = -1;
}

fn has_vtrack() -> bool { vt_selected >= 0 && vt_selected < vt.tracks.len }

fn vtrack_seconds(t: VTrack) -> f64 { if t.rate > 0 && t.channels > 0 { t.len / ((t.rate * t.channels) as f64) } else { 0.0 } }

fn vtrack_bins() -> const audioplay::Bin[:] {
    if !has_vtrack() { return vt.bins[0..0]; }
    let t = vt.tracks[vt_selected];
    return vt.bins[t.bin_at..t.bin_at + t.bin_count];
}

fn vtrack_audio(t: VTrack) -> awc::DecodedAudio {
    awc::DecodedAudio { channels: t.channels, sample_rate: t.rate, stream_id: t.stream_id, samples: vt.pcm[t.at..t.at + t.len] }
}

fn stop_viewer_audio() {
    if v_voice.id != 0 { audio::stop(v_voice); }
    v_voice = audio::Voice { id: 0 };
    vt_playing = false;
}

fn release_viewer_sound() {
    if v_sound.id != 0 { audio::release_sound(v_sound); }
    v_sound = audio::Sound { id: 0 };
    v_sound_track = -2;
}

// Interleaved 16-bit PCM to the mixer, which takes mono or stereo: wider
// tracks fold to mono, as the pane's player does.
fn make_viewer_sound(samples: const i16[:], channels: i64, rate: i64) -> bool {
    release_viewer_sound();
    guard channels > 0 && rate > 0 && samples.len > 0 && audioplay::ensure_device() else { return false; }
    var f: f32[>..] = [];
    var out_ch = channels;
    if channels <= 2 {
        f.resize(samples.len, 0.0);
        for s, i in samples { f[i] = s / 32768.0; }
    } else {
        let frames = samples.len / channels;
        f.resize(frames, 0.0);
        for fr in frames {
            var sum = 0.0;
            for c in channels { sum += samples[fr * channels + c]; }
            f[fr] = (sum / (channels * 32768.0)) as f32;
        }
        out_ch = 1;
    }
    v_sound = audio::create_sound(f, rate, out_ch);
    return v_sound.id != 0;
}

// Starts the voice from `start` seconds; the pane's player stops first.
fn start_viewer_voice(start: f64) -> bool {
    if v_voice.id != 0 { audio::stop(v_voice); }
    v_voice = audio::Voice { id: 0 };
    guard v_sound.id != 0 && audioplay::ensure_device() else { return false; }
    audioplay::pause();
    v_gain = audioplay::gain();
    v_voice = audio::play(v_sound, v_gain);
    guard v_voice.id != 0 else { return false; }
    v_offset = max(0.0, start);
    if start > 0.0 { audio::seek(v_voice, start); }
    return true;
}

// PlayAudio: the selected track from its start.
fn play_vtrack() -> bool {
    guard has_vtrack() else { return false; }
    let t = vt.tracks[vt_selected];
    if v_sound_track != vt_selected || v_sound.id == 0 {
        guard make_viewer_sound(vt.pcm[t.at..t.at + t.len], t.channels, t.rate) else { return false; }
        v_sound_track = vt_selected;
    }
    vt_playing = start_viewer_voice(0.0);
    return vt_playing;
}

// Where the listener is in the voice, or -1 when it is not playing.
fn viewer_position() -> f64 {
    if v_voice.id == 0 || !audio::playing(v_voice) { return -1.0; }
    return audio::voice_position(v_voice);
}

// Once a frame: the shared volume, and a voice that played to its end.
fn tick_viewer_audio() {
    let g = audioplay::gain();
    if v_voice.id != 0 && g != v_gain {
        audio::set_voice(v_voice, g, 0.0, 1.0);
        v_gain = g;
    }
    if vt_playing && (v_voice.id == 0 || !audio::playing(v_voice)) {
        vt_playing = false;
        v_voice = audio::Voice { id: 0 };
    }
}

// A WAV's PCM (RIFF, format 1, 16 bits), as radvideo64 writes a video's
// sound: channels, rate and the data chunk's samples.
fn wav_pcm(wav: const u8[:], out: i16[>..]&) -> i64, i64, bool {
    if wav.len < 12 || wav[..4] != "RIFF" || wav[8..12] != "WAVE" { return 0, 0, false; }
    var at = 12;
    var channels = 0;
    var rate = 0;
    var bits = 0;
    while at + 8 <= wav.len {
        let id = wav[at..at + 4];
        let size: i64 = bytes::u32le(wav, at + 4);
        let body = at + 8;
        if id == "fmt " && body + 16 <= wav.len {
            channels = bytes::u16le(wav, body + 2);
            rate = bytes::u32le(wav, body + 4);
            bits = bytes::u16le(wav, body + 14);
        } else if id == "data" {
            guard bits == 16 && channels > 0 else { return 0, 0, false; }
            let end = min(wav.len, body + size);
            var i = body;
            while i + 1 < end {
                out.push(bytes::i16le(wav, i));
                i += 2;
            }
            return channels, rate, true;
        }
        at = body + size + size % 2;
    }
    return 0, 0, false;
}
