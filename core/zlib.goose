// zlib (RFC 1950) around DEFLATE (RFC 1951), decode only.
//
// The carver probes every 16-byte boundary of an archive for a zlib header
// and needs to know, for a stream that decodes, exactly how many input bytes
// it took (header and Adler-32 trailer included). Input arrives as one slice;
// a stream that runs past its end reports NEED_INPUT and the caller retries
// with a longer slice, which is cheaper than keeping a resumable state
// machine because nearly every stream fits the first slice.

import std;
namespace zlib;

let OK = 0;
let NEED_INPUT = 1;
let BAD = 2;

let FAST_BITS = 11;
let FAST_SIZE = 2048;

// Canonical Huffman code: counts per length and symbols in code order, as
// in zlib's puff, plus a direct table for codes up to FAST_BITS long.
// A fast entry is `symbol | length << 9`; length 0 means "longer code".
struct Huff { count: u16[16], symbol: u16[320], fast: u16[FAST_SIZE] }

// `short` is set when a read ran past the input; every loop checks it.
struct Bits { src: const u8[:], pos: i64, buf: u64, cnt: i64, short: bool = false }

let LEN_BASE: u16[29] = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
                         35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258];
let LEN_EXTRA: u8[29] = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
                         3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0];
let DIST_BASE: u16[30] = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
                          257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
                          8193, 12289, 16385, 24577];
let DIST_EXTRA: u8[30] = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
                          7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13];
let CLEN_ORDER: u8[19] = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];

// The two-byte header test the carver runs at every candidate offset.
fn header_ok(a: u8, b: u8) -> bool {
    a == 0x78 && (b == 0x01 || b == 0x5e || b == 0x9c || b == 0xda)
        && ((a as i64) << 8 | b) % 31 == 0
}

// Tops the bit buffer up to at least 56 bits. With 8 bytes of input left it
// is one unaligned 64-bit load: the bits above the count are the next
// bytes' own bits, so ORing them in again on the next refill changes nothing.
fn fill(b: Bits&) {
    let p = b.pos;
    if p + 8 <= b.src.len {
        let s = b.src[p..p + 8];
        let v = s[0] | (s[1] as u64) << 8 | (s[2] as u64) << 16 | (s[3] as u64) << 24
              | (s[4] as u64) << 32 | (s[5] as u64) << 40 | (s[6] as u64) << 48 | (s[7] as u64) << 56;
        b.buf |= v << b.cnt;
        b.pos = p + ((63 - b.cnt) >> 3);
        b.cnt |= 56;
        return;
    }
    while b.cnt <= 56 && b.pos < b.src.len {
        b.buf |= (b.src[b.pos] as u64) << b.cnt;
        b.pos++;
        b.cnt += 8;
    }
}

fn build(h: Huff&, lengths: const u8[:]) -> bool {
    h.count = [0; 16];
    h.fast = [0; FAST_SIZE];
    for l in lengths { h.count[l] += 1; }
    if h.count[0] == lengths.len { return true; }   // no codes: only legal if never used
    var left = 1;
    for len in 1..16 {
        left = left * 2 - h.count[len];
        if left < 0 { return false; }                    // over-subscribed
    }
    var offs: u16[16] = [0; 16];
    for len in 1..15 { offs[len + 1] = offs[len] + h.count[len]; }
    for l, sym in lengths {
        if l != 0 {
            h.symbol[offs[l]] = sym as! u16;
            offs[l] += 1;
        }
    }
    // Direct table: walk codes in canonical order, reverse each into the
    // LSB-first order the bit buffer holds, and fill every suffix slot.
    var code = 0;
    var index = 0;
    for len in 1..FAST_BITS + 1 {
        let n = h.count[len] as i64;
        for k in n {
            var rev = 0;
            for bit in len { rev |= ((code >> bit) & 1) << (len - 1 - bit); }
            let entry = (h.symbol[index + k] | len << 9) as! u16;
            var r = rev;
            while r < FAST_SIZE { h.fast[r] = entry; r += 1 << len; }
            code++;
        }
        index += n;
        code <<= 1;
    }
    return true;
}

fn decode(b: Bits&, h: const Huff&) -> i64 {
    fill(b);
    if b.cnt >= FAST_BITS {
        let e = h.fast[(b.buf & (FAST_SIZE - 1)) as! i64] as i64;
        let len = e >> 9;
        if len != 0 {
            b.buf >>= len;
            b.cnt -= len;
            return e & 511;
        }
    }
    // Slow path, one bit at a time (long codes, or the last bits of input).
    var code = 0;
    var first = 0;
    var index = 0;
    for len in 1..16 {
        code |= bits(b, 1) as i64;
        if b.short { return -1; }
        let count = h.count[len] as i64;
        if code - count < first { return h.symbol[index + code - first]; }
        index += count;
        first = (first + count) << 1;
        code <<= 1;
    }
    return -1;
}

fn bits(b: Bits&, n: i64) -> u64 {
    if b.cnt < n {
        fill(b);
        if b.cnt < n { b.short = true; return 0; }
    }
    let v = b.buf & ((1 as u64 << n) - 1);
    b.buf >>= n;
    b.cnt -= n;
    return v;
}

// The block's symbols until end-of-block. `start` is where this stream's
// output begins in `out`: a distance may not reach back past it.
//
// The bit state lives in locals here: in the C, every output byte is a store
// through a byte pointer, which may alias the Bits struct, so state kept in
// the struct would be reloaded after each byte. The slow paths go through
// `b`, synced around them.
fn codes(b: Bits&, lit: const Huff&, dist: const Huff&, out: u8[>..]&, start: i64) -> bool {
    let src = b.src;
    var pos = b.pos;
    var buf = b.buf;
    var cnt = b.cnt;
    fn save() { b.pos = pos; b.buf = buf; b.cnt = cnt; }
    fn load() { pos = b.pos; buf = b.buf; cnt = b.cnt; }
    // Tops the buffer up to 56+ bits; see fill() for why the overlap is harmless.
    fn refill() {
        if pos + 8 <= src.len {
            let w = src[pos..pos + 8];
            let v = w[0] | (w[1] as u64) << 8 | (w[2] as u64) << 16 | (w[3] as u64) << 24
                  | (w[4] as u64) << 32 | (w[5] as u64) << 40 | (w[6] as u64) << 48 | (w[7] as u64) << 56;
            buf |= v << cnt;
            pos += (63 - cnt) >> 3;
            cnt |= 56;
        } else {
            save();
            fill(b);
            load();
        }
    }
    fn slow(h: const Huff&) -> i64 {
        save();
        let v = decode(b, h);
        load();
        return v;
    }
    loop {
        // 56+ bits cover a literal/length code (15) and its extra bits (5);
        // a second refill covers the distance code (15) and its extra bits (13).
        if cnt < 20 { refill(); }
        var sym = 0;
        let e = lit.fast[(buf & (FAST_SIZE - 1)) as! i64] as i64;
        let n = e >> 9;
        if n != 0 && n <= cnt {
            buf >>= n;
            cnt -= n;
            sym = e & 511;
        } else {
            sym = slow(lit);
            if sym < 0 || b.short { save(); return false; }
        }
        if sym < 256 {
            out.push(sym as! u8);
            continue;
        }
        if sym == 256 { save(); return true; }
        let li = sym - 257;
        if li >= 29 { save(); return false; }
        let le = LEN_EXTRA[li] as i64;
        if cnt < le { b.short = true; save(); return false; }
        let len = LEN_BASE[li] + (buf & (((1 as u64) << le) - 1)) as i64;
        buf >>= le;
        cnt -= le;
        if cnt < 28 { refill(); }
        var ds = 0;
        let de0 = dist.fast[(buf & (FAST_SIZE - 1)) as! i64] as i64;
        let dn = de0 >> 9;
        if dn != 0 && dn <= cnt {
            buf >>= dn;
            cnt -= dn;
            ds = de0 & 511;
        } else {
            ds = slow(dist);
            if b.short { save(); return false; }
        }
        if ds < 0 || ds >= 30 { save(); return false; }
        let de = DIST_EXTRA[ds] as i64;
        if cnt < de { b.short = true; save(); return false; }
        let d = DIST_BASE[ds] + (buf & (((1 as u64) << de) - 1)) as i64;
        buf >>= de;
        cnt -= de;
        if d > out.len - start { save(); return false; }
        let from = out.len - d;
        if len <= 16 {
            // Most matches are short: a byte loop beats a memcpy call, and copying
            // byte by byte is also right when the match overlaps its own output.
            for k in len { out.push(out[from + k]); }
        } else if d >= len {
            out.append(out[from..from + len]);
        } else {
            // An overlapping match repeats the last d bytes: each append copies
            // all that is there so far, so a run doubles instead of going byte by byte.
            var left = len;
            while left > 0 {
                let chunk = min(left, out.len - from);
                out.append(out[from..from + chunk]);
                left -= chunk;
            }
        }
    }
}

fn fixed_tables(lit: Huff&, dist: Huff&) {
    var lens: u8[288] = [8; 288];
    for i in 144..256 { lens[i] = 9; }
    for i in 256..280 { lens[i] = 7; }
    build(lit, lens);
    let dl: u8[30] = [5; 30];
    build(dist, dl);
}

fn dynamic_tables(b: Bits&, lit: Huff&, dist: Huff&) -> bool {
    let nlen = bits(b, 5) as i64 + 257;
    let ndist = bits(b, 5) as i64 + 1;
    let ncode = bits(b, 4) as i64 + 4;
    if nlen > 286 || ndist > 30 { return false; }
    var lengths: u8[320] = [0; 320];
    for i in ncode { lengths[CLEN_ORDER[i]] = bits(b, 3) as! u8; }
    var lencode = default<Huff>();
    if !build(lencode, lengths[..19]) { return false; }
    lengths = [0; 320];
    var i = 0;
    while i < nlen + ndist {
        let sym = decode(b, lencode);
        if sym < 0 || b.short { return false; }
        if sym < 16 { lengths[i] = sym as! u8; i++; continue; }
        var rep = 0;
        var val: u8 = 0;
        if sym == 16 {
            if i == 0 { return false; }
            val = lengths[i - 1];
            rep = 3 + bits(b, 2) as i64;
        } else if sym == 17 {
            rep = 3 + bits(b, 3) as i64;
        } else {
            rep = 11 + bits(b, 7) as i64;
        }
        if i + rep > nlen + ndist { return false; }
        for k in rep { lengths[i + k] = val; }
        i += rep;
    }
    if lengths[256] == 0 { return false; }
    return build(lit, lengths[..nlen]) && build(dist, lengths[nlen..nlen + ndist]);
}

fn fail(b: const Bits&) -> i64 { if b.short { NEED_INPUT } else { BAD } }

// Adler-32 state carried across calls, so the sum is taken block by block
// while the output is still in cache instead of in one pass at the end.
struct Adler { a: u32 = 1, s: u32 = 0 }

// Adds `data` to the sum. The kernel is native/platform.c's cf_adler32:
// SSE2 sums 16 bytes per step (about 5x zlib's own scalar loop); the C
// compiler would not vectorize the same loop written in Goose.
extern fn cf_adler32(adler: u32, p: const u8&, n: i64) -> u32;

fn adler_update(st: Adler&, data: const u8[:]) {
    if data.len == 0 { return; }
    let v = cf_adler32(st.s << 16 | st.a, data[0], data.len);
    st.a = v & 0xffff;
    st.s = v >> 16;
}

fn adler32(data: const u8[:]) -> u32 {
    var st = Adler { .. };
    adler_update(st, data);
    return st.s << 16 | st.a;
}

// Inflates the zlib stream at the start of `src`, appending its output to
// `out`. Returns the input bytes the stream took and OK, or NEED_INPUT when
// `src` ends inside the stream, or BAD. On anything but OK, `out` may hold
// partial output; callers that retry clear it first.
fn inflate(src: const u8[:], out: u8[>..]&) -> i64, i64 {
    if src.len < 2 { return 0, NEED_INPUT; }
    if !header_ok(src[0], src[1]) { return 0, BAD; }
    let start = out.len;
    var b = Bits { src: src, pos: 2, buf: 0, cnt: 0 };
    var lit = default<Huff>();
    var dist = default<Huff>();
    var sum = Adler { .. };
    var summed = start;
    loop {
        let last = bits(b, 1);
        let kind = bits(b, 2);
        if kind == 0 {
            // Stored block: give the buffered whole bytes back and copy straight from the input.
            b.pos -= b.cnt / 8;
            b.buf = 0;
            b.cnt = 0;
            if b.pos + 4 > b.src.len { return 0, NEED_INPUT; }
            let len = (b.src[b.pos] | (b.src[b.pos + 1] as u16) << 8) as i64;
            let nlen = (b.src[b.pos + 2] | (b.src[b.pos + 3] as u16) << 8) as i64;
            if len != (nlen ^ 0xffff) { return 0, BAD; }
            b.pos += 4;
            if b.pos + len > b.src.len { return 0, NEED_INPUT; }
            out.append(b.src[b.pos..b.pos + len]);
            b.pos += len;
        } else if kind == 1 {
            fixed_tables(lit, dist);
            if !codes(b, lit, dist, out, start) { return 0, fail(b); }
        } else if kind == 2 {
            if !dynamic_tables(b, lit, dist) { return 0, fail(b); }
            if !codes(b, lit, dist, out, start) { return 0, fail(b); }
        } else {
            return 0, fail(b);
        }
        if b.short { return 0, NEED_INPUT; }
        adler_update(sum, out[summed..]);
        summed = out.len;
        if last == 1 { break; }
    }
    let drop = b.cnt % 8;
    b.buf >>= drop;
    b.cnt -= drop;
    var want: u32 = 0;
    for k in 4 { want = want << 8 | bits(b, 8) as! u32; }
    if b.short { return 0, NEED_INPUT; }
    if want != (sum.s << 16 | sum.a) { return 0, BAD; }
    return b.pos - b.cnt / 8, OK;
}
