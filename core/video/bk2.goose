// Bink 2 (.bk2) header: enough to recognise a movie, size it for the
// carver, and list its audio tracks.

import std;
import core.bytes;
namespace video;

struct Bk2Info { width: u32, height: u32, frames: u32, fps_num: u32, fps_den: u32, total_size: u64 }

fn fps(i: Bk2Info) -> f64 { if i.fps_den == 0 { 0.0 } else { i.fps_num as f64 / i.fps_den } }

fn seconds(i: Bk2Info) -> f64 {
    let f = fps(i);
    return if f <= 0.0 { 0.0 } else { i.frames / f };
}

// "KB2" and a lowercase revision letter.
fn has_magic(b: const u8[:]) -> bool { b.len >= 4 && b[..3] == "KB2" && b[3] >= 'a' && b[3] <= 'z' }

// A header whose fields are all plausible and whose file fits in the
// `available` bytes left; false otherwise.
fn parse_bk2(b: const u8[:], available: u64) -> Bk2Info, bool {
    if b.len < 44 || !has_magic(b) { return default<Bk2Info>(), false; }
    let total: u64 = bytes::u32le(b, 4) as u64 + 8;
    let frames = bytes::u32le(b, 8);
    let frames2 = bytes::u32le(b, 16);
    let w = bytes::u32le(b, 20);
    let h = bytes::u32le(b, 24);
    let fnum = bytes::u32le(b, 28);
    let fden = bytes::u32le(b, 32);
    let valid = frames >= 1 && frames <= 500000 && frames == frames2
        && w >= 64 && w <= 8192 && h >= 64 && h <= 8192
        && fnum > 0 && fden > 0 && total >= 1024 && total <= available;
    if !valid { return default<Bk2Info>(), false; }
    return Bk2Info { width: w, height: h, frames: frames, fps_num: fnum, fps_den: fden, total_size: total }, true;
}

// Audio track ids from the table after the header; revisions 'g' and later
// put the table 4 bytes further on.
fn read_audio_track_ids(b: const u8[:]) -> u32[>..] {
    var ids: u32[>..] = [];
    if b.len < 48 || !has_magic(b) { return ids; }
    let count = bytes::u32le(b, 40) as i64;
    if count == 0 || count > 32 { return ids; }
    let table_base = if b[3] >= 'g' { 48 } else { 44 };
    if table_base + count * 12 > b.len { return ids; }
    let id_start = table_base + count * 8;
    for i in count { ids.push(bytes::u32le(b, id_start + i * 4)); }
    return ids;
}
