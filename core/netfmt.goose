// .NET's number formats where they round differently from format_flt (which
// rounds ties half up). The standard "F<n>" rounds the exact binary value
// with ties to even: 0.125 "F2" is 0.12, 2.5 "F0" is 2. A custom format such
// as "0.##" first cuts the value to 15 significant digits (ties to even) and
// then rounds half away from zero, so 0.125 "0.##" is 0.13 and 2.675 is 2.68.
// A negative value keeps its sign when it rounds to zero ("-0.0"), as .NET
// Core 3.0 and later print it.

import std;
import math;
namespace netfmt;

// Every double of magnitude 2^-60 and up ends its decimal expansion within
// 112 places; anything smaller rounds to zero at the places used here.
let EXACT_PLACES = 130;

// The exact decimal digits of v, integer part first; the sign and how many
// of the digits are the integer part.
fn expand(v: f64, digits: u8[>..]&) -> bool, i64 {
    var s: u8[>..] = [];
    format_flt(s, v, EXACT_PLACES);
    var neg = false;
    var int_len = 0;
    var point = false;
    for c, i in s {
        if i == 0 && c == '-' { neg = true; continue; }
        if c == '.' { point = true; continue; }
        digits.push(c);
        if !point { int_len++; }
    }
    return neg, int_len;
}

// Whether cutting `d` to its first `keep` digits rounds up.
fn rounds_up(d: const u8[:], keep: i64, ties_even: bool) -> bool {
    if keep >= d.len { return false; }
    if d[keep] != '5' { return d[keep] > '5'; }
    for c in d[keep + 1..] { if c != '0' { return true; } }
    if !ties_even { return true; }
    return keep > 0 && (d[keep - 1] - '0') % 2 == 1;
}

// Cuts `d` to `keep` digits (zeros past them), rounding; returns the new
// integer length, one more when a carry ran off the front.
fn round_to(d: u8[>..]&, keep: i64, int_len: i64, ties_even: bool) -> i64 {
    let up = rounds_up(d, keep, ties_even);
    for i in max(keep, 0)..d.len { d[i] = '0'; }
    if !up { return int_len; }
    var i = keep - 1;
    while i >= 0 && d[i] == '9' { d[i] = '0'; i--; }
    if i >= 0 { d[i] += 1; return int_len; }
    insert_at(d, 0, '1' as u8);
    return int_len + 1;
}

fn put(out: u8[>..]&, neg: bool, d: const u8[:], int_len: i64, decimals: i64) {
    if neg { out.push('-'); }
    var lead = 0;
    while lead < int_len - 1 && d[lead] == '0' { lead++; }
    out.append(d[lead..int_len]);
    if decimals > 0 {
        out.push('.');
        out.append(d[int_len..int_len + decimals]);
    }
}

// The invariant culture's names for the values that are no number.
fn special(out: u8[>..]&, v: f64) {
    out.append(if is_nan(v) { "NaN" } else if v > 0.0 { "Infinity" } else { "-Infinity" });
}

// v.ToString("F<decimals>", InvariantCulture).
fn fixed(out: u8[>..]&, v: f64, decimals: i64) {
    if !is_finite(v) { special(out, v); return; }
    var d: u8[>..] = [];
    let neg, int_len = expand(v, d);
    let n = round_to(d, int_len + decimals, int_len, true);
    put(out, neg, d, n, decimals);
}

// v.ToString("0.#...#", InvariantCulture) with `places` optional digits.
fn optional(out: u8[>..]&, v: f64, places: i64) {
    if !is_finite(v) { special(out, v); return; }
    var d: u8[>..] = [];
    let neg, int_len = expand(v, d);
    var first = 0;
    while first < d.len && d[first] == '0' { first++; }
    var n = int_len;
    if first < d.len { n = round_to(d, first + 15, int_len, true); }
    n = round_to(d, n + places, n, false);
    var shown = places;
    while shown > 0 && d[n + shown - 1] == '0' { shown--; }
    put(out, neg, d, n, shown);
}
