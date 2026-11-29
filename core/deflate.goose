// zlib (RFC 1950) compression: greedy LZ77 over hash chains, written as a
// single fixed-Huffman DEFLATE block (RFC 1951). Lighter than zlib's own
// levels, which is the right trade for PNG export of decoded textures.

import std;
import core.zlib;
namespace zlib;

let HASH_SIZE = 32768;
let WINDOW = 32768;
let MIN_MATCH = 3;
let MAX_MATCH = 258;
let MAX_CHAIN = 32;

struct BitWriter { buf: u64 = 0, cnt: i64 = 0 }

fn put_bits(w: BitWriter&, out: u8[>..]&, v: u64, n: i64) {
    w.buf |= v << w.cnt;
    w.cnt += n;
    while w.cnt >= 8 {
        out.push(w.buf as! u8);
        w.buf >>= 8;
        w.cnt -= 8;
    }
}

// Huffman codes go out most significant bit first, the bit stream least first.
fn reversed(code: u32, len: i64) -> u64 {
    var r: u64 = 0;
    for k in len { r |= (((code >> k) & 1) as u64) << (len - 1 - k); }
    return r;
}

fn put_literal(w: BitWriter&, out: u8[>..]&, sym: i64) {
    if sym < 144 {
        put_bits(w, out, reversed((0x30 + sym) as u32, 8), 8);
    } else if sym < 256 {
        put_bits(w, out, reversed((0x190 + sym - 144) as u32, 9), 9);
    } else if sym < 280 {
        put_bits(w, out, reversed((sym - 256) as u32, 7), 7);
    } else {
        put_bits(w, out, reversed((0xc0 + sym - 280) as u32, 8), 8);
    }
}

fn put_match(w: BitWriter&, out: u8[>..]&, len: i64, dist: i64) {
    var li = 28;
    while LEN_BASE[li] > len { li--; }
    put_literal(w, out, 257 + li);
    put_bits(w, out, (len - LEN_BASE[li]) as u64, LEN_EXTRA[li]);
    var di = 29;
    while DIST_BASE[di] > dist { di--; }
    put_bits(w, out, reversed(di as u32, 5), 5);
    put_bits(w, out, (dist - DIST_BASE[di]) as u64, DIST_EXTRA[di]);
}

fn hash3(d: const u8[:], i: i64) -> i64 {
    (((d[i] as i64) << 10) ^ ((d[i + 1] as i64) << 5) ^ d[i + 2]) & (HASH_SIZE - 1)
}

// Appends a complete zlib stream holding `data` to `out`.
fn compress(data: const u8[:], out: u8[>..]&) {
    out.push(0x78);
    out.push(0x9c);
    var w = BitWriter {};
    put_bits(w, out, 1, 1);         // final block
    put_bits(w, out, 1, 2);         // fixed Huffman

    var head: i32[>..] = [];
    push_n(head, -1 as i32, HASH_SIZE);
    var prev: i32[>..] = [];
    push_n(prev, -1 as i32, WINDOW);
    fn insert(i: i64) {
        if i + MIN_MATCH > data.len { return; }
        let h = hash3(data, i);
        prev[i % WINDOW] = head[h];
        head[h] = i as i32;
    }

    var i = 0;
    while i < data.len {
        var best_len = 0;
        var best_dist = 0;
        if i + MIN_MATCH <= data.len {
            let limit = min(MAX_MATCH, data.len - i);
            var cand = head[hash3(data, i)] as i64;
            var chain = MAX_CHAIN;
            while cand >= 0 && i - cand <= WINDOW && chain > 0 {
                if data[cand + best_len] == data[i + best_len] {
                    var n = 0;
                    while n < limit && data[cand + n] == data[i + n] { n++; }
                    if n > best_len {
                        best_len = n;
                        best_dist = i - cand;
                        if n == limit { break; }
                    }
                }
                cand = prev[cand % WINDOW];
                chain--;
            }
        }
        if best_len >= MIN_MATCH {
            put_match(w, out, best_len, best_dist);
            for k in best_len { insert(i + k); }
            i += best_len;
        } else {
            put_literal(w, out, data[i]);
            insert(i);
            i++;
        }
    }
    put_literal(w, out, 256);
    if w.cnt > 0 { put_bits(w, out, 0, 8 - w.cnt); }
    let a = adler32(data);
    for k in 4 { out.push((a >> (24 - 8 * k)) as! u8); }
}
