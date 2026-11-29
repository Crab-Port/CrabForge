// The text the audio and radio views show for sizes, times and keys, and
// the ordinal-ignore-case comparisons their filters and sorts use (ASCII
// folding: game names are ASCII).

import std;
import core.netfmt;
import core.index.game_index;
namespace audioplay;

// RowItem.FormatSize: "F2" and "F1", .NET's ties-to-even rounding.
fn format_size(out: u8[>..]&, b: u64) {
    if b >= (1 << 30) { netfmt::fixed(out, b / ((1 << 30) as f64), 2); out.append(" GB"); return; }
    if b >= (1 << 20) { netfmt::fixed(out, b / ((1 << 20) as f64), 1); out.append(" MB"); return; }
    if b >= (1 << 10) { netfmt::fixed(out, b / 1024.0, 1); out.append(" KB"); return; }
    format(out, b, " B");
}

fn size_text(b: u64) -> u8[>..] {
    var s: u8[>..] = [];
    format_size(s, b);
    return s;
}

// The custom format "0.0": "0.#" rounding, its one decimal always shown.
fn one_decimal(out: u8[>..]&, v: f64) {
    let at = out.len;
    netfmt::optional(out, v, 1);
    if find(out[at..], ".") < 0 { out.append(".0"); }
}

fn two(out: u8[>..]&, v: i64) { format_uint(out, v as u64, 10, 2, '0'); }

// TimeSpan.FromSeconds: whole ticks of 100 ns, cut toward zero; its whole seconds.
fn whole_seconds(seconds: f64) -> i64 { (seconds * 10000000.0) as! i64 / 10000000 }

// "H:MM:SS" from an hour on, else "M:SS": TimeSpan's whole parts.
fn clock_text(out: u8[>..]&, total: i64) {
    let hours = total / 3600;
    if hours >= 1 {
        format(out, hours, ":");
        two(out, (total / 60) % 60);
    } else {
        format(out, total / 60);
    }
    out.push(':');
    two(out, total % 60);
}

// A row's Length column: "-" when unknown, "4.2s" under ten seconds.
fn duration_text(seconds: f32) -> u8[>..] {
    var s: u8[>..] = [];
    if seconds <= 0.0 { s.push('-'); return s; }
    if seconds < 10.0 { one_decimal(s, seconds); s.push('s'); return s; }
    clock_text(s, whole_seconds(seconds));
    return s;
}

// TimeSpan.FromMilliseconds(int) is exact: its whole seconds.
fn ms_text(ms: i64) -> u8[>..] {
    var s: u8[>..] = [];
    if ms <= 0 { s.push('-'); return s; }
    clock_text(s, ms / 1000);
    return s;
}

// The preview's "mm:ss / mm:ss" halves.
fn time_text(out: u8[>..]&, seconds: f64) {
    if seconds != seconds || seconds <= 0.0 { out.append("00:00"); return; }
    let total = whole_seconds(seconds);
    if total >= 3600 {
        format(out, total / 3600, ":");
        two(out, (total / 60) % 60);
    } else {
        two(out, total / 60);
    }
    out.push(':');
    two(out, total % 60);
}

fn n0(n: i64) -> u8[>..] {
    var s: u8[>..] = [];
    index::format_n0(s, n);
    return s;
}

// FavoritesStore.KeyOf(IndexEntry): "archive@0xoffset".
fn key_of(out: u8[>..]&, archive: const u8[:], offset: u64) {
    out.append(archive);
    out.append("@0x");
    format_uint(out, offset, 16);
}

fn offset_text(out: u8[>..]&, offset: u64) {
    out.append("0x");
    format_uint(out, offset, 16);
}

fn fold(c: u8) -> u8 { if c >= 'a' && c <= 'z' { c - 32 } else { c } }

fn ci_equal(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len { if fold(a[i]) != fold(b[i]) { return false; } }
    return true;
}

fn ci_contains(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if needle.len > hay.len { return false; }
    for start in hay.len - needle.len + 1 {
        var i = 0;
        while i < needle.len && fold(hay[start + i]) == fold(needle[i]) { i++; }
        if i == needle.len { return true; }
    }
    return false;
}

fn ci_compare(a: const u8[:], b: const u8[:]) -> i64 {
    let n = min(a.len, b.len);
    for i in n {
        let x = fold(a[i]);
        let y = fold(b[i]);
        if x != y { return if x < y { -1 } else { 1 }; }
    }
    if a.len == b.len { return 0; }
    return if a.len < b.len { -1 } else { 1 };
}

// The file name of a '/'-separated archive path.
fn file_name(path: const u8[:]) -> const u8[:] {
    var at = path.len;
    while at > 0 && path[at - 1] != '/' && path[at - 1] != '\\' { at--; }
    return path[at..];
}

// Path.GetInvalidFileNameChars on Windows, the strictest set, replaced by '_'.
fn safe_stem(out: u8[>..]&, name: const u8[:]) {
    for c in name {
        let bad = c < 32 || c == '"' || c == '<' || c == '>' || c == '|' || c == ':' || c == '*' ||
                  c == '?' || c == '\\' || c == '/';
        out.push(if bad { '_' } else { c });
    }
}
