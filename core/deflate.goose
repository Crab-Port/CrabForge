// zlib (RFC 1950) compression with dynamic-Huffman DEFLATE (RFC 1951).
//
// Matches come from hash chains on 4-byte prefixes, a one-entry table for
// 3-byte matches and, for images, the same spot one row up. The parser prices
// its choices with what each symbol cost in the codes so far: a short match
// must cost less than its literals, and a match is put off for one at the
// next position when that one comes out cheaper (one step of lazy
// evaluation). A block ends where its symbols' statistics shift, judged by
// entropy, so each block's Huffman codes fit its own data; each is written
// with dynamic codes, the fixed codes or stored, whichever is smallest.

import std;
import math;
import core.zlib;
namespace zlib;

let WINDOW = 32768;
let WINDOW_MASK = 32767;
let MAX_MATCH = 258;
let HASH4_BITS = 16;
let HASH4_SIZE = 1 << HASH4_BITS;
let HASH3_BITS = 15;
let HASH3_SIZE = 1 << HASH3_BITS;
// The tables hold positions as u16 offsets from a base, 0 meaning none; the
// base moves up a window whenever an offset would no longer fit.
let SLIDE_AT = 65536 - 1024;

let SEARCH_DEPTH = 32;          // chain steps per position
let LAZY_DEPTH = 8;             // chain steps for the lazy look; a quarter of it past GOOD_LEN
let GOOD_LEN = 8;
let NICE_LEN = 128;             // a match this long is taken without looking further
let PRICED_LEN = 16;            // shorter matches must cost less than their literals
let LONG_RUN = 200;             // inside a longer match only the last RUN_TAIL positions are hashed
let RUN_TAIL = 16;
let ROW_TRIAL = 4096;           // row-above tries per block before it must have paid
let ROW_RATE = 20;              // ... with one match in this many tries

// Bits the parser assumes for symbols the last block did not use: cheap
// enough to be tried, dear enough not to be preferred.
let UNUSED_LIT_BITS = 12;
let UNUSED_LEN_BITS = 9;
let UNUSED_DIST_BITS = 8;

let MAX_BLOCK = 300000;
let MAX_BLOCK_SEQS = 65535;      // a block of literals then fits one stored block
let CHECK_EVERY = 1024;         // symbols between checks for a better block boundary
let CHECK_MAX = 8192;           // ... growing to this while no boundary turns up
let SPLIT_BITS = 1000;          // what a split is assumed to cost: a block header, with margin
let SPLIT_STEP = 512;           // block cuts are placed to this many symbols

// Lengths 3..258 to length symbol index (symbol 257 + index).
fn make_len_slots() -> u8[259] {
    var t: u8[259] = [0; 259];
    var s = 0;
    for len in 3..259 {
        while s < 28 && LEN_BASE[s + 1] <= len { s++; }
        t[len] = s as u8;
    }
    return t;
}

// Distance symbol of distance d: entry d - 1 below 256, else 256 + (d - 1) >> 7.
fn make_dist_slots() -> u8[512] {
    var t: u8[512] = [0; 512];
    for s in 30 {
        for d in (DIST_BASE[s] as i64)..(DIST_BASE[s] as i64) + (1 << DIST_EXTRA[s]) {
            if d <= 256 { t[d - 1] = s as u8; } else { t[256 + ((d - 1) >> 7)] = s as u8; }
        }
    }
    return t;
}

let LEN_SLOT: u8[259] = make_len_slots();
let DIST_SLOT: u8[512] = make_dist_slots();

fn dist_slot(d: i64) -> i64 { if d <= 256 { DIST_SLOT[d - 1] } else { DIST_SLOT[256 + ((d - 1) >> 7)] } }

fn fixed_lit_len(sym: i64) -> i64 { if sym < 144 { 8 } else if sym < 256 { 9 } else if sym < 280 { 7 } else { 8 } }

// --- Huffman codes -----------------------------------------------------------

// Optimal code lengths no longer than `limit`, by package-merge. Unused
// symbols get 0. With fewer than two symbols in use, symbols 0 and 1 fill in,
// so every code is complete and any decoder takes it.
fn code_lengths(freq: const u32[:], limit: i64, lens: u8[:]) {
    var leaves: u64[>..] = [];
    for f, s in freq {
        lens[s] = 0;
        if f > 0 { leaves.push((f as u64) << 16 | s as u64); }
    }
    if leaves.len < 2 {
        let used = if leaves.len == 1 { (leaves[0] & 0xffff) as i64 } else { 0 };
        lens[used] = 1;
        lens[if used == 0 { 1 } else { 0 }] = 1;
        return;
    }
    sort(leaves);
    if tree_lengths(leaves, limit, lens) { return; }
    let m = leaves.len;
    fn weight(k: i64) -> u64 { leaves[k] >> 16 }

    // Level 1 is the leaves; level i adds packages, each the sum of a pair
    // of level i - 1's merged list. Only the packages are kept.
    var packages: u64[>..] = [];
    var start: i64[17] = [0; 17];
    var cur: u64[>..] = [];
    var next: u64[>..] = [];
    for k in m { cur.push(weight(k)); }
    for level in 2..limit + 1 {
        start[level] = packages.len;
        var p = 0;
        while p + 1 < cur.len { packages.push(cur[p] + cur[p + 1]); p += 2; }
        let pend = packages.len;
        next.clear();
        var li = 0;
        var pi = start[level];
        while li < m || pi < pend {
            if pi >= pend || (li < m && weight(li) <= packages[pi]) {
                next.push(weight(li));
                li++;
            } else {
                next.push(packages[pi]);
                pi++;
            }
        }
        cur.clear();
        cur.append(next);
    }
    start[limit + 1] = packages.len;

    // Taking the 2m - 2 lightest items of the top level, a leaf's code
    // length is the number of levels it is taken at; on each level the taken
    // items are a prefix, and so are the leaves among them.
    var depth: u8[>..] = [];
    push_n(depth, 0 as u8, m);
    var take = 2 * m - 2;
    var level = limit;
    while level >= 2 {
        var li = 0;
        var pi = start[level];
        let pend = start[level + 1];
        var taken_packages = 0;
        for k in take {
            if pi >= pend || (li < m && weight(li) <= packages[pi]) { li++; } else { pi++; taken_packages++; }
        }
        for j in li { depth[j] += 1; }
        take = 2 * taken_packages;
        level--;
    }
    for j in take { depth[j] += 1; }
    for j in m { lens[(leaves[j] & 0xffff) as i64] = depth[j]; }
}

// Depths of an ordinary Huffman tree over `leaves` (weight << 16 | symbol,
// ascending), built with two queues, as code lengths. False when a leaf is
// deeper than `limit`, which needs package-merge instead.
fn tree_lengths(leaves: const u64[:], limit: i64, lens: u8[:]) -> bool {
    let m = leaves.len;
    var node_weight: u64[>..] = [];
    var node_parent: i32[>..] = [];
    var leaf_parent: i32[>..] = [];
    push_n(node_weight, 0 as u64, m - 1);
    push_n(node_parent, 0 as i32, m - 1);
    push_n(leaf_parent, 0 as i32, m);
    var li = 0;
    var ni = 0;
    for k in m - 1 {
        var sum: u64 = 0;
        for t in 2 {
            if li < m && (ni >= k || leaves[li] >> 16 <= node_weight[ni]) {
                sum += leaves[li] >> 16;
                leaf_parent[li] = k as i32;
                li++;
            } else {
                sum += node_weight[ni];
                node_parent[ni] = k as i32;
                ni++;
            }
        }
        node_weight[k] = sum;
    }
    var depth: i32[>..] = [];
    push_n(depth, 0 as i32, m - 1);
    var k = m - 3;
    while k >= 0 {
        depth[k] = depth[node_parent[k] as i64] + 1;
        k--;
    }
    for j in m {
        let d = depth[leaf_parent[j] as i64] + 1;
        if d > limit { return false; }
        lens[(leaves[j] & 0xffff) as i64] = d as u8;
    }
    return true;
}

// Canonical codes for `lens`, bit-reversed for the LSB-first stream.
fn make_codes(lens: const u8[:], codes: u16[:]) {
    var count: u32[16] = [0; 16];
    for l in lens { count[l] += 1; }
    count[0] = 0;
    var next: u32[16] = [0; 16];
    var code: u32 = 0;
    for bits in 1..16 {
        code = (code + count[bits - 1]) << 1;
        next[bits] = code;
    }
    for l, s in lens {
        if l == 0 { codes[s] = 0; continue; }
        let c = next[l];
        next[l] += 1;
        var r: u32 = 0;
        for k in l { r |= ((c >> k) & 1) << (l - 1 - k); }
        codes[s] = r as u16;
    }
}

// --- Costs -------------------------------------------------------------------

// Expected bits per literal, per match length (symbol and extra bits) and per
// distance symbol (with its extra bits), from the previous block's codes.
struct Costs { lit: u8[256], len: u8[259], dist: u8[30] }

fn learn_costs(c: Costs&, lit_lens: const u8[:], dist_lens: const u8[:]) {
    for b in 256 { c.lit[b] = if lit_lens[b] > 0 { lit_lens[b] } else { UNUSED_LIT_BITS }; }
    for len in 3..259 {
        let s = LEN_SLOT[len] as i64;
        let l = if lit_lens[257 + s] > 0 { lit_lens[257 + s] } else { UNUSED_LEN_BITS };
        c.len[len] = l + LEN_EXTRA[s];
    }
    for s in 30 {
        let l = if dist_lens[s] > 0 { dist_lens[s] } else { UNUSED_DIST_BITS };
        c.dist[s] = l + DIST_EXTRA[s];
    }
}

// Before the first block: literals priced from a sample's byte counts
// (log2 of total over count, rounded), lengths and distances as in the fixed code.
fn first_costs(c: Costs&, sample: const u8[:]) {
    var count: u32[256] = [0; 256];
    for b in sample { count[b] += 1; }
    let total_log = log2_fixed(sample.len as u32);
    for b in 256 {
        c.lit[b] = if count[b] == 0 { UNUSED_LIT_BITS } else { clamp((total_log - log2_fixed(count[b]) + 128) >> 8, 1, 15) as u8 };
    }
    for len in 3..259 {
        let s = LEN_SLOT[len] as i64;
        c.len[len] = (fixed_lit_len(257 + s) + LEN_EXTRA[s]) as u8;
    }
    for s in 30 { c.dist[s] = 5 + DIST_EXTRA[s]; }
}

// Costs from the running counts of the block being parsed, so a block that
// has just split off is priced by its own data: log2(total / count), rounded.
fn count_costs(c: Costs&, f: const BlockFreqs&) {
    var lit_total: u32 = 0;
    var dist_total: u32 = 0;
    for k in f.lit { lit_total += k; }
    for k in f.dist { dist_total += k; }
    let lit_log = log2_fixed(lit_total);
    let dist_log = log2_fixed(dist_total);
    fn bits(total_log: i64, k: u32, unused: i64) -> i64 {
        if k == 0 { unused } else { clamp((total_log - log2_fixed(k) + 128) >> 8, 1, 15) }
    }
    for b in 256 { c.lit[b] = bits(lit_log, f.lit[b], UNUSED_LIT_BITS) as u8; }
    var slot_bits: u8[29] = [0; 29];
    for s in 29 { slot_bits[s] = (bits(lit_log, f.lit[257 + s], UNUSED_LEN_BITS) + LEN_EXTRA[s]) as u8; }
    for len in 3..259 { c.len[len] = slot_bits[LEN_SLOT[len] as i64]; }
    for s in 30 { c.dist[s] = (bits(dist_log, f.dist[s], UNUSED_DIST_BITS) + DIST_EXTRA[s]) as u8; }
}

// --- Bit output --------------------------------------------------------------

struct BitWriter { buf: u64 = 0, cnt: i64 = 0 }

// At most 32 bits at a time; whole 32-bit words go out as soon as they fill.
fn put_bits(w: BitWriter&, out: u8[>..]&, v: u64, n: i64) {
    w.buf |= v << w.cnt;
    w.cnt += n;
    if w.cnt >= 32 {
        out.push(w.buf as! u8);
        out.push((w.buf >> 8) as! u8);
        out.push((w.buf >> 16) as! u8);
        out.push((w.buf >> 24) as! u8);
        w.buf >>= 32;
        w.cnt -= 32;
    }
}

// Pads to a byte boundary and writes out everything pending.
fn flush_bits(w: BitWriter&, out: u8[>..]&) {
    while w.cnt > 0 {
        out.push(w.buf as! u8);
        w.buf >>= 8;
        w.cnt -= 8;
    }
    w.buf = 0;
    w.cnt = 0;
}

// --- Blocks ------------------------------------------------------------------

// How often a block uses each literal/length and distance symbol. The block's
// symbols themselves are u32s: a literal byte, or a match as length << 16 | distance.
struct BlockFreqs { lit: u32[288], dist: u32[30] }

fn is_match(v: u32) -> bool { v >= 65536 }

// The code-length sequence of a dynamic block, run-length coded with the
// repeat symbols 16, 17 and 18. Each item is symbol | extra-bits value << 5.
fn rle_lengths(lens: const u8[:], items: u16[>..]&, freq: u32[19]&) {
    fn emit(sym: i64, extra: i64) {
        items.push((sym | extra << 5) as u16);
        freq[sym] += 1;
    }
    var i = 0;
    while i < lens.len {
        let v = lens[i] as i64;
        var run = 1;
        while i + run < lens.len && lens[i + run] == lens[i] { run++; }
        var left = run;
        if v == 0 {
            while left >= 11 {
                let c = min(left, 138);
                emit(18, c - 11);
                left -= c;
            }
            if left >= 3 {
                emit(17, left - 3);
                left = 0;
            }
        } else {
            emit(v, 0);
            left--;
            while left >= 3 {
                let c = min(left, 6);
                emit(16, c - 3);
                left -= c;
            }
        }
        for k in left { emit(v, 0); }
        i += run;
    }
}

fn rle_extra_bits(sym: i64) -> i64 { if sym == 16 { 2 } else if sym == 17 { 3 } else if sym == 18 { 7 } else { 0 } }

// Codes ready to write: a literal's code | length << 16; a match length's
// code and extra bits together | their total length << 24; a distance
// symbol's code | length << 16 (its extra bits come from the distance).
struct CodeTables { lit: u32[288], len: u32[259], dist: u32[30] }

fn code_tables(lit_lens: const u8[:], dist_lens: const u8[:], t: CodeTables&) {
    var lit_codes: u16[288] = [0; 288];
    var dist_codes: u16[30] = [0; 30];
    make_codes(lit_lens, lit_codes[..lit_lens.len]);
    make_codes(dist_lens, dist_codes[..dist_lens.len]);
    for sym in lit_lens.len { t.lit[sym] = lit_codes[sym] | (lit_lens[sym] as u32) << 16; }
    for len in 3..259 {
        let ls = LEN_SLOT[len] as i64;
        let n = lit_lens[257 + ls] as u32;
        t.len[len] = (lit_codes[257 + ls] | ((len - LEN_BASE[ls]) as u32) << n) | (n + LEN_EXTRA[ls]) << 24;
    }
    for sym in dist_lens.len { t.dist[sym] = dist_codes[sym] | (dist_lens[sym] as u32) << 16; }
}

// Writes the block's symbols with the given codes, then end-of-block.
fn write_symbols(w: BitWriter&, out: u8[>..]&, seqs: const u32[:], t: const CodeTables&) {
    var buf = w.buf;
    var cnt = w.cnt;
    fn flush() {
        if cnt >= 32 {
            out.push(buf as! u8);
            out.push((buf >> 8) as! u8);
            out.push((buf >> 16) as! u8);
            out.push((buf >> 24) as! u8);
            buf >>= 32;
            cnt -= 32;
        }
    }
    for v in seqs {
        if !is_match(v) {
            let e = t.lit[(v & 255) as i64];
            buf |= ((e & 0xffff) as u64) << cnt;
            cnt += e >> 16;
            flush();
            continue;
        }
        let e = t.len[(v >> 16) as i64];
        buf |= ((e & 0xffffff) as u64) << cnt;
        cnt += e >> 24;
        flush();
        let dist = (v & 0xffff) as i64;
        let ds = dist_slot(dist);
        let de = t.dist[ds];
        buf |= ((de & 0xffff) | ((dist - DIST_BASE[ds]) as u64) << (de >> 16)) << cnt;
        cnt += (de >> 16) + DIST_EXTRA[ds];
        flush();
    }
    let eob = t.lit[256];
    buf |= ((eob & 0xffff) as u64) << cnt;
    cnt += eob >> 16;
    flush();
    w.buf = buf;
    w.cnt = cnt;
}

fn write_stored(w: BitWriter&, out: u8[>..]&, raw: const u8[:], last: bool) {
    var at = 0;
    loop {
        let n = min(raw.len - at, 65535);
        let final = last && at + n == raw.len;
        put_bits(w, out, if final { 1 } else { 0 }, 3);
        flush_bits(w, out);
        out.push(n as! u8);
        out.push((n >> 8) as! u8);
        out.push(~n as! u8);
        out.push((~n >> 8) as! u8);
        out.append(raw[at..at + n]);
        at += n;
        if at == raw.len { break; }
    }
}

// Writes one block as dynamic, fixed or stored, whichever takes fewest bits,
// and leaves its dynamic code lengths in `costs` for the next block's parse.
fn write_block(w: BitWriter&, out: u8[>..]&, raw: const u8[:], seqs: const u32[:], f: BlockFreqs&, last: bool,
               costs: Costs&) {
    f.lit[256] = 1;
    var lit_lens: u8[288] = [0; 288];
    var dist_lens: u8[30] = [0; 30];
    code_lengths(f.lit[..286], 15, lit_lens[..286]);
    code_lengths(f.dist, 15, dist_lens);
    learn_costs(costs, lit_lens, dist_lens);

    var extra_bits = 0;
    for s in 29 { extra_bits += (f.lit[257 + s] as i64) * LEN_EXTRA[s]; }
    for s in 30 { extra_bits += (f.dist[s] as i64) * DIST_EXTRA[s]; }

    var nlit = 286;
    while nlit > 257 && lit_lens[nlit - 1] == 0 { nlit--; }
    var ndist = 30;
    while ndist > 1 && dist_lens[ndist - 1] == 0 { ndist--; }
    var all: u8[316] = [0; 316];
    all[..nlit].copy_from(lit_lens[..nlit]);
    all[nlit..nlit + ndist].copy_from(dist_lens[..ndist]);
    var items: u16[>..] = [];
    var cl_freq: u32[19] = [0; 19];
    rle_lengths(all[..nlit + ndist], items, cl_freq);
    var cl_lens: u8[19] = [0; 19];
    code_lengths(cl_freq, 7, cl_lens);
    var ncl = 19;
    while ncl > 4 && cl_lens[CLEN_ORDER[ncl - 1]] == 0 { ncl--; }

    var dynamic_bits = 3 + 5 + 5 + 4 + 3 * ncl + extra_bits;
    var fixed_bits = 3 + extra_bits;
    for it in items {
        let sym = (it & 31) as i64;
        dynamic_bits += cl_lens[sym] + rle_extra_bits(sym);
    }
    for s in 286 {
        let n = f.lit[s] as i64;
        dynamic_bits += n * lit_lens[s];
        fixed_bits += n * fixed_lit_len(s);
    }
    for s in 30 {
        let n = f.dist[s] as i64;
        dynamic_bits += n * dist_lens[s];
        fixed_bits += n * 5;
    }
    let chunks = max(1, (raw.len + 65534) / 65535);
    let stored_bits = (8 - (w.cnt + 3) % 8) % 8 + 5 * (chunks - 1) + chunks * 35 + 8 * raw.len;

    if stored_bits < dynamic_bits && stored_bits < fixed_bits {
        write_stored(w, out, raw, last);
        return;
    }
    let final: u64 = if last { 1 } else { 0 };
    if fixed_bits <= dynamic_bits {
        put_bits(w, out, final | 1 << 1, 3);
        write_symbols(w, out, seqs, FIXED_TABLES);
        return;
    }
    put_bits(w, out, final | 2 << 1, 3);
    put_bits(w, out, (nlit - 257) as u64, 5);
    put_bits(w, out, (ndist - 1) as u64, 5);
    put_bits(w, out, (ncl - 4) as u64, 4);
    for k in ncl { put_bits(w, out, cl_lens[CLEN_ORDER[k]], 3); }
    var cl_codes: u16[19] = [0; 19];
    make_codes(cl_lens, cl_codes);
    for it in items {
        let sym = (it & 31) as i64;
        put_bits(w, out, cl_codes[sym], cl_lens[sym]);
        let extra = rle_extra_bits(sym);
        if extra > 0 { put_bits(w, out, it >> 5, extra); }
    }
    var tables = default<CodeTables>();
    code_tables(lit_lens, dist_lens, tables);
    write_symbols(w, out, seqs, tables);
}

fn fixed_lit_lens() -> u8[288] {
    var t: u8[288] = [0; 288];
    for s in 288 { t[s] = fixed_lit_len(s) as u8; }
    return t;
}

fn fixed_tables() -> CodeTables {
    var t = default<CodeTables>();
    let dist_lens: u8[30] = [5; 30];
    code_tables(FIXED_LIT_LENS, dist_lens, t);
    return t;
}

let FIXED_LIT_LENS: u8[288] = fixed_lit_lens();
let FIXED_TABLES: CodeTables = fixed_tables();

// --- Block boundaries --------------------------------------------------------

// log2(1 + k / 256) in 1/256 bits.
fn make_log2_frac() -> u16[256] {
    var t: u16[256] = [0; 256];
    for k in 256 { t[k] = (log2(1.0 + k / 256.0) * 256.0 + 0.5) as! u16; }
    return t;
}

let LOG2_FRAC: u16[256] = make_log2_frac();

// x * log2(x), in 1/256 bits; most counts are small enough for the table.
fn make_xlog2_small() -> i64[1024] {
    var t: i64[1024] = [0; 1024];
    for x in 1..1024 { t[x] = (x * log2(x as f64) * 256.0 + 0.5) as! i64; }
    return t;
}

let XLOG2_SMALL: i64[1024] = make_xlog2_small();

// log2(x) for x >= 1, in 1/256 bits.
fn log2_fixed(x: u32) -> i64 {
    if x == 0 { return 0; }
    let e = ilog2(x);
    let frac = if e >= 8 { (x >> (e - 8)) & 255 } else { (x << (8 - e)) & 255 };
    return e * 256 + LOG2_FRAC[frac as i64];
}

fn xlog2(x: u32) -> i64 {
    if x < 1024 { return XLOG2_SMALL[x as i64]; }
    let e = ilog2(x);
    return x * (e * 256 + LOG2_FRAC[((x >> (e - 8)) & 255) as i64]);
}

// What an ideal entropy coder would spend on a block's symbols, in 1/256 bits.
fn entropy(f: const BlockFreqs&) -> i64 {
    var lit_total: u32 = 0;
    var dist_total: u32 = 0;
    var sum = 0;
    for c in f.lit { lit_total += c; sum += xlog2(c); }
    for c in f.dist { dist_total += c; sum += xlog2(c); }
    return xlog2(lit_total) + xlog2(dist_total) - sum;
}

// Whether the symbols since the snapshot `before` (whose entropy is
// `before_bits`) code better as a block of their own, the second block's code
// tables included. Also returns the entropy of `all`.
fn split_pays(all: const BlockFreqs&, before: const BlockFreqs&, before_bits: i64) -> bool, i64 {
    let all_bits = entropy(all);
    let after = all - before;
    return before_bits + entropy(after) + SPLIT_BITS * 256 < all_bits, all_bits;
}

fn count_symbol(f: BlockFreqs&, v: u32) {
    if !is_match(v) {
        f.lit[(v & 255) as i64] += 1;
        return;
    }
    f.lit[257 + (LEN_SLOT[(v >> 16) as i64] as i64)] += 1;
    f.dist[dist_slot(v & 0xffff)] += 1;
}

fn symbol_bytes(v: u32) -> i64 { if is_match(v) { v >> 16 } else { 1 } }

// --- Match finding -----------------------------------------------------------

// Chain heads for 4-byte hashes, the latest position for each 3-byte hash,
// and each window position's previous position with the same 4-byte hash.
// u16 offsets keep all three in a few hundred KB, where the cache holds them.
// Globals because they are large; each thread program has its own.
var head4: u16[HASH4_SIZE] = [0; HASH4_SIZE];
var head3: u16[HASH3_SIZE] = [0; HASH3_SIZE];
var chain: u16[WINDOW] = [0; WINDOW];

inline fn load32(d: const u8[:], i: i64) -> u32 {
    let c = d[i..i + 4];
    c[0] | (c[1] as u32) << 8 | (c[2] as u32) << 16 | (c[3] as u32) << 24
}

inline fn load64(d: const u8[:], i: i64) -> u64 {
    let c = d[i..i + 8];
    c[0] | (c[1] as u64) << 8 | (c[2] as u64) << 16 | (c[3] as u64) << 24 |
        (c[4] as u64) << 32 | (c[5] as u64) << 40 | (c[6] as u64) << 48 | (c[7] as u64) << 56
}

inline fn hash4(v: u32) -> i64 { (v * 0x9e3779b1) >> (32 - HASH4_BITS) }

inline fn hash3(v: u32) -> i64 { ((v & 0xffffff) * 0x9e3779b1) >> (32 - HASH3_BITS) }

// Bytes a[k] == b[k] for k from `from` up to at most `limit`.
inline fn match_length(d: const u8[:], a: i64, b: i64, from: i64, limit: i64) -> i64 {
    let x = d[a..a + limit];
    let y = d[b..b + limit];
    var n = from;
    while n + 8 <= x.len && n + 8 <= y.len {
        let diff = load64(x, n) ^ load64(y, n);
        if diff != 0 { return n + ctz(diff) / 8; }
        n += 8;
    }
    while n < x.len && n < y.len && x[n] == y[n] { n++; }
    return n;
}

// The chain heads for position `at`, read one search early so that they are
// in the cache by the time that search needs them.
struct Ahead { at: i64 = -1, head4: i64 = 0, head3: i64 = 0 }

fn literal_bits(d: const u8[:], at: i64, count: i64, costs: const Costs&) -> i64 {
    var bits = 0;
    for k in count { bits += costs.lit[d[at + k] as i64]; }
    return bits;
}

// Adds position `pos` (offset `rel`) to the tables. Needs 4 bytes at pos.
fn insert(d: const u8[:], pos: i64, rel: i64) {
    let v = load32(d, pos);
    let h4 = hash4(v);
    chain[rel & WINDOW_MASK] = head4[h4];
    head4[h4] = rel as! u16;
    head3[hash3(v)] = rel as! u16;
}

// The longest match at `pos` longer than `best_len`, searching `depth`
// chain steps: length and distance, or best_len and 0. Inserts pos. `row` is
// the distance to the byte one row up in an image, 0 for none.
inline fn longest_match(d: const u8[:], pos: i64, base: i64, best_len: i64, max_len: i64, nice: i64, depth: i64,
                        costs: const Costs&, ahead: Ahead&, row: i64) -> i64, i64 {
    let rel = pos - base;
    let v = load32(d, pos);
    let h4 = hash4(v);
    let h3 = hash3(v);
    var cand = if ahead.at == pos { ahead.head4 } else { head4[h4] };
    let cand3 = if ahead.at == pos { ahead.head3 } else { head3[h3] };
    chain[rel & WINDOW_MASK] = cand as u16;
    head4[h4] = rel as! u16;
    head3[h3] = rel as! u16;
    if pos + 5 <= d.len {
        let v1 = load32(d, pos + 1);
        let n4 = hash4(v1);
        let n3 = hash3(v1);
        ahead.at = pos + 1;
        ahead.head4 = head4[n4];
        ahead.head3 = head3[n3];
    }
    if best_len >= max_len { return best_len, 0; }

    let cutoff = max(rel - WINDOW, 0);
    var best = best_len;
    var best_dist = 0;
    var steps = depth;
    while cand > cutoff && steps > 0 {
        let c = base + cand;
        // The bytes ending where a longer match would end, then the first four.
        let tail_ok = if best >= 4 { load32(d, c + best - 3) == load32(d, pos + best - 3) } else { d[c + best] == d[pos + best] };
        if tail_ok && load32(d, c) == v {
            let len = match_length(d, c, pos, 4, max_len);
            // A longer match further back must save more than its extra bytes cost as literals.
            if len > best && (best_dist == 0 ||
                              costs.len[len] + costs.dist[dist_slot(pos - c)] <
                              costs.len[best] + costs.dist[dist_slot(best_dist)] + literal_bits(d, pos + best, len - best, costs)) {
                best = len;
                best_dist = pos - c;
                if len >= nice { break; }
            }
        }
        cand = chain[cand & WINDOW_MASK];
        steps--;
    }
    // In an image, the same spot one row up, whatever the hash chain held.
    if row > 0 && row < rel - cutoff && best < nice {
        let c = pos - row;
        let tail_ok = if best >= 4 { load32(d, c + best - 3) == load32(d, pos + best - 3) } else { d[c + best] == d[pos + best] };
        if tail_ok && load32(d, c) == v {
            let len = match_length(d, c, pos, 4, max_len);
            if len > best && (best_dist == 0 ||
                              costs.len[len] + costs.dist[dist_slot(row)] <
                              costs.len[best] + costs.dist[dist_slot(best_dist)] + literal_bits(d, pos + best, len - best, costs)) {
                best = len;
                best_dist = row;
            }
        }
    }
    // Only when no 4-byte match turned up: the latest 3-byte one. Branch-free,
    // because whether it matches is a coin toss the predictor keeps losing;
    // c3 is always inside the data, a stale entry at worst.
    if best < 3 {
        let c3 = base + cand3;
        let diff = ((load32(d, c3) ^ v) & 0xffffff) as i64;
        let hit = ((cutoff - cand3) >> 63) & ((diff - 1) >> 63);
        best += (3 - best) & hit;
        best_dist = (pos - c3) & hit;
    }
    return best, best_dist;
}

// Moves the base up a window: offsets drop by WINDOW, the ones that would go
// below 1 become 0 (none).
fn slide_tables() {
    let w: u16 = WINDOW;
    for &p in head4 { p = max(p, w) - w; }
    for &p in head3 { p = max(p, w) - w; }
    for &p in chain { p = max(p, w) - w; }
}

// Appends a complete zlib stream holding `data` to `out`. For an image, `row`
// is the length of a row in bytes (a PNG scanline's, filter byte included),
// so the pixel above each one can be tried as a match; 0 for other data.
fn compress(data: const u8[:], out: u8[>..]&, row: i64 = 0) {
    out.push(0x78);
    out.push(0x9c);
    head4 = [0; HASH4_SIZE];
    head3 = [0; HASH3_SIZE];
    chain = [0; WINDOW];

    let n = data.len;
    var w = BitWriter {};
    var seqs: u32[>..] = [];
    var f = default<BlockFreqs>();
    var costs = default<Costs>();
    first_costs(costs, data[..min(n, 65536)]);
    var base = 0;
    var pos = 0;
    var ahead = Ahead {};

    fn add_symbol(v: u32) {
        seqs.push(v);
        count_symbol(f, v);
    }
    // Inserts positions from..from+count-1 that have 4 bytes to hash.
    // The inside of a very long match (a flat area) is left out but for its
    // end, as zlib does past its insert limit: the area's start is in the
    // tables already, and what follows matches its end.
    fn skip(from: i64, count: i64) {
        let end = min(from + count, n - 3);
        let start = if count > LONG_RUN { max(from, end - RUN_TAIL) } else { from };
        for p in start..end { insert(data, p, p - base); }
    }
    // Searchable positions need 4 bytes for the hash; the rest are literals.
    // The row-above candidate is tried while it keeps paying: after ROW_TRIAL
    // tries in a block it stays on only if it gave one match in ROW_RATE.
    var row_on = row > 0;
    var row_tries = 0;
    var row_wins = 0;
    fn search(at: i64, best_len: i64, depth: i64) -> i64, i64 {
        if at + 4 > n { return best_len, 0; }
        let max_len = min(MAX_MATCH, n - at);
        if !row_on { return longest_match(data, at, base, best_len, max_len, min(NICE_LEN, max_len), depth, costs, ahead, 0); }
        let len, dist = longest_match(data, at, base, best_len, max_len, min(NICE_LEN, max_len), depth, costs, ahead, row);
        row_tries++;
        if dist == row { row_wins++; }
        if row_tries == ROW_TRIAL && row_wins * ROW_RATE < row_tries { row_on = false; }
        return len, dist;
    }
    fn match_bits(len: i64, dist: i64) -> i64 { costs.len[len] + costs.dist[dist_slot(dist)] }

    // The block runs from block_start. Every check_every symbols the counts
    // are snapshot; when the symbols since the last snapshot would code
    // better on their own, the block ends at the best cut since the snapshot
    // before it.
    var block_start = 0;
    var snap = default<BlockFreqs>();
    var snap_bits = 0;
    var snap_seqs = 0;
    var snap_pos = 0;
    var earlier = default<BlockFreqs>();
    var earlier_seqs = 0;
    var earlier_pos = 0;
    var check_every = CHECK_EVERY;
    // The cut, in steps of SPLIT_STEP symbols, with the least entropy on
    // both sides: its symbol count and input position, its counts in `head`.
    fn best_cut(head: BlockFreqs&) -> i64, i64 {
        var run = earlier;
        var run_pos = earlier_pos;
        var best_seqs = snap_seqs;
        var best_pos = snap_pos;
        var best_bits = -1;
        head = snap;
        var k = earlier_seqs;
        while k + 2 * SPLIT_STEP <= seqs.len {
            for v in seqs[k..k + SPLIT_STEP] {
                count_symbol(run, v);
                run_pos += symbol_bytes(v);
            }
            k += SPLIT_STEP;
            let rest = f - run;
            let bits = entropy(run) + entropy(rest);
            if best_bits < 0 || bits < best_bits {
                best_bits = bits;
                best_seqs = k;
                best_pos = run_pos;
                head = run;
            }
        }
        return best_seqs, best_pos;
    }
    fn end_block(at_seqs: i64, at_pos: i64, counts: BlockFreqs&, last: bool) {
        write_block(w, out, data[block_start..at_pos], seqs[..at_seqs], counts, last, costs);
        block_start = at_pos;
        row_on = row > 0;
        row_tries = 0;
        row_wins = 0;
    }

    while pos < n {
        if pos - base >= SLIDE_AT {
            slide_tables();
            base += WINDOW;
            ahead.at = -1;
        }
        if seqs.len - snap_seqs >= check_every {
            let split, all_bits = split_pays(f, snap, snap_bits);
            snap_bits = all_bits;
            // Steady data is checked less and less often, down to CHECK_MAX.
            check_every = if split { CHECK_EVERY } else { min(check_every * 2, CHECK_MAX) };
            if split {
                var head = default<BlockFreqs>();
                let cut_seqs, cut_pos = best_cut(head);
                let tail = f - head;
                end_block(cut_seqs, cut_pos, head, false);
                let rest = seqs.len - cut_seqs;
                for k in rest { seqs[k] = seqs[cut_seqs + k]; }
                seqs.resize(rest);
                f = tail;
                snap_bits = entropy(f);
                earlier = default<BlockFreqs>();
                earlier_seqs = 0;
                earlier_pos = cut_pos;
            } else {
                earlier = snap;
                earlier_seqs = snap_seqs;
                earlier_pos = snap_pos;
            }
            snap = f;
            snap_seqs = seqs.len;
            snap_pos = pos;
            count_costs(costs, f);
        }
        if seqs.len >= MAX_BLOCK_SEQS || pos - block_start >= MAX_BLOCK {
            end_block(seqs.len, pos, f, false);
            seqs.clear();
            f = default<BlockFreqs>();
            snap = f;
            snap_bits = 0;
            snap_seqs = 0;
            snap_pos = pos;
            earlier = f;
            earlier_seqs = 0;
            earlier_pos = pos;
        }

        var cur_len, cur_dist = search(pos, 2, SEARCH_DEPTH);
        if cur_len < 3 || (cur_len < PRICED_LEN && match_bits(cur_len, cur_dist) >= literal_bits(data, pos, cur_len, costs)) {
            add_symbol(data[pos]);
            pos++;
            continue;
        }
        pos++;
        // cur_len, cur_dist is a match starting at pos - 1.
        loop {
            if cur_len >= NICE_LEN {
                add_symbol((cur_len << 16 | cur_dist) as u32);
                skip(pos, cur_len - 1);
                pos += cur_len - 1;
                break;
            }
            let next_len, next_dist = search(pos, cur_len - 1, if cur_len >= GOOD_LEN { LAZY_DEPTH / 4 } else { LAZY_DEPTH });
            pos++;
            // At s, the current match against a literal and then the one at s + 1,
            // the bytes only the second covers priced as literals.
            let s = pos - 2;
            if next_dist != 0 && costs.lit[data[s] as i64] + match_bits(next_len, next_dist) <
                                 match_bits(cur_len, cur_dist) + literal_bits(data, s + cur_len, next_len + 1 - cur_len, costs) {
                add_symbol(data[s]);
                cur_len = next_len;
                cur_dist = next_dist;
                continue;
            }
            add_symbol((cur_len << 16 | cur_dist) as u32);
            skip(pos, cur_len - 2);
            pos += cur_len - 2;
            break;
        }
    }
    end_block(seqs.len, n, f, true);
    flush_bits(w, out);
    let a = adler32(data);
    for k in 4 { out.push((a >> (24 - 8 * k)) as! u8); }
}
