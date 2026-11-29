// AWC Opus streams to 16-bit PCM, and PCM to WAV.
//
// Stream data is cut into 2048-byte blocks, each holding Opus packets with a
// u16 length prefix. A multichannel AWC interleaves every channel's blocks
// inside larger blocks described by its stream-format chunk. Opus itself is
// the system libopus (the C# used the Concentus port of it).

import std;
import binary;
import core.bytes;
import core.awc.file;
namespace awc;

let SAMPLE_RATE = 48000;
let MAX_FRAME = 5760;
let OPUS_OK = 0;

extern "opus" {
    fn opus_decoder_create(fs: i32, channels: i32, error: i32&) -> u64;
    fn opus_decoder_destroy(st: u64);
    fn opus_decode(st: u64, data: const u8&, len: i32, pcm: i16&, frame_size: i32, decode_fec: i32) -> i32;
}

struct DecodedAudio { channels: i32, sample_rate: i32, stream_id: u32, samples: i16[] }

// A packet's place in the AWC bytes.
struct Packet { at: i64, len: i64 }

// The packets one multichannel block holds for one channel, and the samples
// to drop at its start.
struct Segment { channel: i64, skip: i64, first: i64, count: i64 }

fn seconds(a: const DecodedAudio&) -> f64 { a.samples.len / ((a.channels * a.sample_rate) as f64) }

fn rate_or(declared: i64) -> i32 { if valid_rate(declared) { declared as i32 } else { SAMPLE_RATE } }

fn decode(data: const u8[:]) -> DecodedAudio[>..] {
    return decode_until(data) { false };
}

// decode, asking `cancelled()` before each stream (the C#'s CancellationToken
// check): a worker answers it by polling a cancel queue. A cancelled decode
// returns the streams finished so far.
fn decode_until<F>(data: const u8[:]) -> DecodedAudio[>..] {
    var result: DecodedAudio[>..] = [];
    let awc, ok = parse(data, data.len);
    if !ok { return result; }
    for stream in awc.streams.len {
        if F() { break; }
        let stream_id = if stream < awc.stream_ids.len { awc.stream_ids[stream] } else { 0 };
        var body = Chunk { .. };
        var format = Chunk { .. };
        var info = Chunk { .. };
        var has_body = false;
        var has_format = false;
        var has_info = false;
        for c in awc.stream_chunks(stream) {
            if c.tag == TAG_DATA && c.size > 0 {
                if !has_body { body = c; has_body = true; }
            } else if c.tag == TAG_STREAM_FORMAT {
                if !has_format { format = c; has_format = true; }
            } else if c.tag == TAG_FORMAT && c.size >= 10 {
                if !has_info { info = c; has_info = true; }
            }
        }
        guard has_body else { continue; }

        if awc.multichannel() && has_format {
            decode_multichannel(data, format, body, stream_id, result);
            continue;
        }
        var packets: Packet[>..] = [];
        add_packets(data, body.offset, body.size, packets);
        let rate = if has_info { rate_or(bytes::u16le(data, info.offset + 8)) } else { SAMPLE_RATE };
        decode_packets(data, packets, rate, stream_id, result);
    }
    return result;
}

// Packets of the 2048-byte blocks in data[start..start + len], which the caller has range-checked.
fn add_packets(data: const u8[:], start: i64, len: i64, out: Packet[>..]&) {
    var blk = 0;
    while blk < len {
        let blk_len = min(2048, len - blk);
        let base = start + blk;
        var p = 0;
        while p + 2 <= blk_len {
            let n: i64 = bytes::u16le(data, base + p);
            if n == 0 || p + 2 + n > blk_len { break; }
            out.push(Packet { at: base + p + 2, len: n });
            p += 2 + n;
        }
        blk += 2048;
    }
}

// The TOC byte's stereo flag of the first packet sets the channel count for the whole run.
fn channels_of(data: const u8[:], first: Packet) -> i32 { if (data[first.at] & 0x04) != 0 { 2 } else { 1 } }

// Decodes packets onto samples, dropping the first `skip` samples per channel.
// A packet libopus rejects is skipped, as the C# skipped one Concentus threw on.
fn decode_into(dec: u64, data: const u8[:], packets: const Packet[:], ch: i32, skip: i64, samples: i16[>..]&) {
    var pcm: i16[11520] = [0; 11520];
    var left = skip * ch;
    for pkt in packets {
        let n = opus_decode(dec, data[pkt.at], pkt.len as i32, pcm[0], MAX_FRAME, 0);
        if n < 0 { continue; }
        let got = n * ch;
        let drop = clamp(min(left, got), 0, got);
        left -= drop;
        samples.append(pcm[drop..got]);
    }
}

fn decode_packets(data: const u8[:], packets: const Packet[:], rate: i32, stream_id: u32, out: DecodedAudio[>..]&) {
    if packets.len == 0 { return; }
    let ch = channels_of(data, packets[0]);
    var err: i32 = 0;
    let dec = opus_decoder_create(SAMPLE_RATE, ch, err);
    if err != OPUS_OK { return; }
    defer opus_decoder_destroy(dec);
    var samples: i16[>..] = [];
    decode_into(dec, data, packets, ch, 0, samples);
    if samples.len == 0 { return; }
    out.push(DecodedAudio { channels: ch, sample_rate: rate, stream_id: stream_id, samples: copy(samples) });
}

fn decode_multichannel(data: const u8[:], format: Chunk, body: Chunk, stream_id: u32, out: DecodedAudio[>..]&) {
    let f = data[format.offset..format.offset + format.size];
    if f.len < 12 { return; }
    let block_count = bytes::u32le(f, 0) as! i32;
    let block_size = bytes::u32le(f, 4) as! i32;
    let nch: i64 = bytes::u32le(f, 8) as! i32;
    if nch <= 0 || nch > 64 || block_size < 0x800 || f.len < 12 + nch * 16 { return; }

    var segments: Segment[>..] = [];
    var packets: Packet[>..] = [];
    for blk_idx in block_count {
        let start = blk_idx * (block_size as i64);
        if start + nch * 24 > body.size { break; }
        let blk_at = body.offset + start;
        let blk_len = min(block_size as i64, body.size - start);
        var total_frames = 0;
        for c in nch { total_frames += bytes::u32le(data, blk_at + c * 24 + 4); }
        var p = (nch * 24 + total_frames * 4 + 0x7FF) & ~0x7FF;
        for c in nch {
            let frames: i64 = bytes::u32le(data, blk_at + c * 24 + 4);
            let end = min(p + frames * 2048, blk_len);
            let first = packets.len;
            if p < end { add_packets(data, blk_at + p, end - p, packets); }
            let skip: i64 = bytes::u32le(data, blk_at + c * 24 + 8) as! i32;
            segments.push(Segment { channel: c, skip: skip, first: first, count: packets.len - first });
            p += frames * 2048;
        }
    }

    for c in nch {
        let at = 12 + c * 16;
        let declared = bytes::u32le(f, at + 4);
        let rate = rate_or(bytes::u16le(f, at + 10));
        var ch: i32 = 0;
        for s in segments {
            if s.channel == c && s.count > 0 { ch = channels_of(data, packets[s.first]); break; }
        }
        if ch == 0 { continue; }
        var err: i32 = 0;
        let dec = opus_decoder_create(SAMPLE_RATE, ch, err);
        if err != OPUS_OK { continue; }
        defer opus_decoder_destroy(dec);
        var samples: i16[>..] = [];
        for s in segments {
            if s.channel == c { decode_into(dec, data, packets[s.first..s.first + s.count], ch, s.skip, samples); }
        }
        // The C# multiplied as int, so a huge declared count wraps the same way here.
        let limit = (declared * (ch as u32)) as! i32;
        if limit > 0 && samples.len > limit { samples.resize(limit); }
        if samples.len > 0 {
            out.push(DecodedAudio { channels: ch, sample_rate: rate, stream_id: stream_id, samples: copy(samples) });
        }
    }
}

// A 16-bit PCM WAV file of the audio, appended to out.
fn write_wav(out: u8[>..]&, audio: const DecodedAudio&) {
    let data_bytes = (audio.samples.len * 2) as! i32;
    out.append("RIFF");
    binary::write_i32le(out, 36 + data_bytes);
    out.append("WAVEfmt ");
    binary::write_i32le(out, 16);
    binary::write_i16le(out, 1);
    binary::write_i16le(out, audio.channels as! i16);
    binary::write_i32le(out, audio.sample_rate);
    binary::write_i32le(out, audio.sample_rate * audio.channels * 2);
    binary::write_i16le(out, (audio.channels * 2) as! i16);
    binary::write_i16le(out, 16);
    out.append("data");
    binary::write_i32le(out, data_bytes);
    for s in audio.samples { binary::write_i16le(out, s); }
}
