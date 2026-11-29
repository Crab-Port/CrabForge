import core.bytes;
import core.zlib;
import tests.check;

fn round_trip(z: const u8[:], plain: const u8[:], name: const u8[:]) {
    var out: u8[>..] = [];
    let used, st = zlib::inflate(z, out);
    check::eq(st, zlib::OK, str("zlib ", name, " status"));
    check::eq(used, z.len, str("zlib ", name, " consumed"));
    check::that(out == plain, str("zlib ", name, " output"));
}

fn test_zlib() {
    let plain = embed_file("data/zlib_plain.bin");
    let rand = embed_file("data/zlib_rand.bin");
    var out: u8[>..] = [];

    round_trip(embed_file("data/zlib_text9.z"), plain, "text9");
    round_trip(embed_file("data/zlib_text1.z"), plain, "text1");

    let stored = embed_file("data/zlib_rand.z");
    out.clear();
    let used, st = zlib::inflate(stored, out);
    check::eq(st, zlib::OK, "zlib stored status");
    check::eq(used, stored.len, "zlib stored consumed");
    check::that(out == rand, "zlib stored output");

    let fixed = embed_file("data/zlib_fixed.z");
    out.clear();
    let fu, fs = zlib::inflate(fixed, out);
    check::eq(fs, zlib::OK, "zlib fixed status");
    check::that(out == plain[..5000], "zlib fixed output");

    // Trailing garbage is not consumed; a cut stream asks for more input.
    var padded: u8[>..] = [];
    padded.append(fixed);
    padded.append("garbage!");
    out.clear();
    let pu, ps = zlib::inflate(padded, out);
    check::eq(pu, fixed.len, "zlib stops at the trailer");
    out.clear();
    let cu, cs = zlib::inflate(fixed[..fixed.len - 3], out);
    check::eq(cs, zlib::NEED_INPUT, "zlib cut stream");

    // A flipped byte in the data fails the Adler-32 check or the decode.
    var bad: u8[>..] = [];
    bad.append(fixed);
    bad[40] ^= 0x10;
    out.clear();
    let bu, bs = zlib::inflate(bad, out);
    check::that(bs != zlib::OK, "zlib corrupt stream rejected");

    check::that(zlib::header_ok(0x78, 0x9c), "zlib header 789c");
    check::that(!zlib::header_ok(0x78, 0x00), "zlib header 7800");
}

// Overlapping matches (distances 1-7, runs up to 258), Huffman-only, RLE
// and fixed-code streams, and back-references at the 32 KiB window edge,
// each at levels 1, 6 and 9.
fn test_zlib_cases() {
    let file = embed_file("data/zlib_cases.bin");
    let n = bytes::u32le(file, 0) as i64;
    var at = 4;
    var out: u8[>..] = [];
    var ok = 0;
    for k in n {
        let zl = bytes::u32le(file, at) as i64;
        let rl = bytes::u32le(file, at + 4) as i64;
        at += 8;
        let z = file[at..at + zl];
        let raw = file[at + zl..at + zl + rl];
        at += zl + rl;
        out.clear();
        let used, st = zlib::inflate(z, out);
        if st == zlib::OK && used == zl && out == raw { ok++; } else { print("zlib case ", k, " status ", st); }
    }
    check::eq(ok, n, "zlib cases decode exactly");
}
