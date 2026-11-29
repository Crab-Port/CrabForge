// Output helpers that reproduce the C# format strings: `{x,-n}` and
// `{x,n}` padding, N0, F1, and the parsing rules of int/float.TryParse
// and Enum.TryParse that the commands rely on.

import std;
import os;
import core.netfmt;
import core.index.game_index;
namespace cli;

// `{s,-w}`: left-aligned in a column of w.
fn col(out: u8[>..]&, s: const u8[:], w: i64) {
    out.append(s);
    for i in s.len..w { out.push(' '); }
}

// `{s,w}`: right-aligned in a column of w.
fn rcol(out: u8[>..]&, s: const u8[:], w: i64) {
    for i in s.len..w { out.push(' '); }
    out.append(s);
}

fn n0(n: i64) -> u8[>..] {
    var s: u8[>..] = [];
    index::format_n0(s, n);
    return s;
}

// `{v:F<decimals>}`: ties go to the even digit, as .NET rounds them.
fn f(v: f64, decimals: i64) -> u8[>..] {
    var s: u8[>..] = [];
    netfmt::fixed(s, v, decimals);
    return s;
}

fn hex(v: u64, width: i64 = 0) -> u8[>..] {
    var s: u8[>..] = [];
    format_uint(s, v, 16, width, '0');
    return s;
}

// C# Size(): bytes as B, KB, MB or GB with one decimal.
fn size_text(bytes: u64) -> u8[>..] {
    if bytes >= 1 << 30 { return str(f(bytes / ((1 << 30) as f64), 1), " GB"); }
    if bytes >= 1 << 20 { return str(f(bytes / ((1 << 20) as f64), 1), " MB"); }
    if bytes >= 1 << 10 { return str(f(bytes / 1024.0, 1), " KB"); }
    return str(bytes, " B");
}

fn err_line(s: const u8[:]) { write_stderr(str(s, "\n")); }

fn upper(c: u8) -> u8 { if c >= 'a' && c <= 'z' { c - 32 } else { c } }

fn eq_ci(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for c, i in a { if upper(c) != upper(b[i]) { return false; } }
    return true;
}

fn contains_ci(s: const u8[:], part: const u8[:]) -> bool {
    if part.len == 0 { return true; }
    for i in 0..s.len - part.len + 1 {
        if eq_ci(s[i..i + part.len], part) { return true; }
    }
    return false;
}

// StringComparer.OrdinalIgnoreCase ordering.
fn less_ci(a: const u8[:], b: const u8[:]) -> bool {
    for i in min(a.len, b.len) {
        let x = upper(a[i]);
        let y = upper(b[i]);
        if x != y { return x < y; }
    }
    return a.len < b.len;
}

// int.TryParse: surrounding white space, a sign, within Int32.
fn parse_i32(s: const u8[:]) -> i64, bool {
    let v, ok = parse_int(trim(s));
    if !ok || v < -2147483648 || v > 2147483647 { return 0, false; }
    return v, true;
}

fn enum_name<E>(v: E) -> const u8[:] {
    match v {
        const for <N, V> in variants<E> { V => N, }
    }
}

// The bare file name of a path, either separator.
fn file_name(path: const u8[:]) -> const u8[:] {
    var at = 0;
    for c, i in path { if c == '/' || c == '\\' { at = i + 1; } }
    return path[at..];
}

// Replaces the characters .NET refuses in a file name with '_'. The
// Windows set, so an export works on either system.
fn safe_name(name: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    for c in name {
        let bad = c < 32 || c == '"' || c == '<' || c == '>' || c == '|' || c == ':' || c == '*'
            || c == '?' || c == '\\' || c == '/';
        out.push(if bad { '_' } else { c });
    }
    return out;
}

// Encoding.UTF8.GetString: malformed sequences become U+FFFD.
fn utf8_clean(out: u8[>..]&, data: const u8[:]) {
    each_utf8(data) { push_utf8(out, it); };
}
