// AudioLibraryViewModel.cs: every indexed .awc, grouped by what its header
// says (awc::classify over the meta cache), filtered and sorted for the
// Audio page. The page itself is gui/pages/audio.goose.

import std;
import os;
import core.index.game_index;
import core.index.asset_category;
import core.awc.file;
import core.world.ordinal;
import gui.game;
import gui.icons;
import gui.audio.text;
import gui.audio.tags;
import gui.audio.meta_cache;
namespace audiolib;

struct Item {
    row: i64,                     // index row
    meta: audioplay::Meta,
    tags: audioplay::Tags,
    disp_at: i64,                 // DisplayName: text[disp_at..disp_at + disp_len]
    disp_len: i64,
    mark: bool,                   // one of the selected rows
}

let SORT_OPTIONS = ["Offset (Clusters)", "Longest Track", "Size (Largest)", "Tracks (Most)", "Name"];
let SORT_OFFSET = 0;
let SORT_LONGEST = 1;
let SORT_SIZE = 2;
let SORT_TRACKS = 3;
let SORT_NAME = 4;

// Group nodes: 0 is All Audio, node i the AudioGroup of ordinal i - 1.
let GROUP_NODES = 9;

var items: Item[>..];
var text: u8[>..];
var filtered: i64[>..];          // rows of `items`, in list order
var counts: i64[9] = [0; 9];
var group: i64 = 0;
var selected: i64 = -1;          // the current item, a row of `items`
var anchor: i64 = -1;

var search: u8[..256] = [];
var search_applied: u8[..256] = [];
var search_due = 0.0;
var only_untagged = false;
var only_streams = false;
var sort_by = SORT_OFFSET;

var list_info: u8[>..];
var scan_status: u8[>..];
var loaded_generation = -1;
var tags_seen: i64 = -1;
var meta_seen = 0;
var pending_scan = false;

fn is_audio(e: index::Entry) -> bool { match e.category { Audio => true, _ => false } }

fn group_of_node(node: i64) -> awc::AudioGroup {
    let g, ok = world::from_ord<awc::AudioGroup>((node - 1) as u8);
    return g;
}

fn group_name(node: i64) -> const u8[:] { if node == 0 { "All Audio" } else { awc::label(group_of_node(node)) } }

fn group_tip(node: i64) -> const u8[:] {
    if node == 0 { "Every indexed .awc audio file" } else { awc::description(group_of_node(node)) }
}

// Lucide stand-ins for the Segoe glyphs AudioClassifier.Glyph names.
fn group_glyph(node: i64) -> const u8[:] {
    match node {
        0 => icons::HEADPHONES,
        1 => icons::MUSIC,
        2 => icons::LAYERS,
        3 => icons::CAR,
        4 => icons::MIC,
        5 => icons::BOXES,
        6 => icons::BOX,
        7 => icons::FILE_AUDIO,
        _ => icons::INFO,
    }
}

fn entry(it: Item) -> index::Entry { game::ix.entries[it.row] }
fn display(it: Item) -> const u8[:] { text[it.disp_at..it.disp_at + it.disp_len] }

fn has_flag(m: audioplay::Meta, f: u8) -> bool { (m.features & f) != 0 }

fn group_label(m: audioplay::Meta) -> const u8[:] {
    if m.stream_count > 0 || world::ord(m.group) != world::ord(awc::AudioGroup.Unknown) { awc::label(m.group) } else { "Pending Scan" }
}

fn tracks_text(m: audioplay::Meta) -> u8[>..] {
    if m.stream_count > 0 { return audioplay::n0(m.stream_count); }
    var s: u8[>..] = [];
    s.push('-');
    return s;
}

// FormatText: "Stream · 48kHz · Granular", or "AWC" before a scan.
fn format_text(m: audioplay::Meta) -> u8[>..] {
    var s: u8[>..] = [];
    if m.stream_count == 0 && m.sample_rate == 0 { s.append("AWC"); return s; }
    s.append(if has_flag(m, awc::FEATURE_MULTICHANNEL) { "Stream" } else { "Bank" });
    if m.sample_rate > 0 { format(s, " \xc2\xb7 ", m.sample_rate / 1000, "kHz"); }
    if has_flag(m, awc::FEATURE_GRANULAR) { s.append(" \xc2\xb7 Granular"); }
    else if has_flag(m, awc::FEATURE_MARKERS) { s.append(" \xc2\xb7 Markers"); }
    return s;
}

// Activate: called whenever the page is shown.
fn activate() {
    if game::ix.entries.len == 0 {
        items.clear();
        text.clear();
        filtered.clear();
        update_group_counts();
        selected = -1;
        list_info.clear();
        list_info.append("No indexed entries loaded yet.");
        return;
    }
    audioplay::ensure_meta();
    if loaded_generation != game::generation {
        build_all_items();
        loaded_generation = game::generation;
        meta_seen = audioplay::meta_version;
        update_group_counts();
        apply_filter();
    }
    if !audioplay::scanning && count_uncached() > 0 { scan_missing(false); }
}

fn audio_rows(out: i64[>..]&) { for it in items { out.push(it.row); } }

fn count_uncached() -> i64 {
    var rows: i64[>..] = [];
    audio_rows(rows);
    return audioplay::count_uncached(rows);
}

fn build_all_items() {
    items.clear();
    text.clear();
    selected = -1;
    anchor = -1;
    var key: u8[>..] = [];
    for e, r in game::ix.entries {
        if !is_audio(e) { continue; }
        key.clear();
        audioplay::entry_key(key, e);
        let m, ok = audioplay::meta_get(key, e.size);
        items.push(Item { row: r, meta: m, tags: audioplay::Tags { .. }, disp_at: 0, disp_len: 0, mark: false });
    }
    sync_all_tags();
}

fn sync_all_tags() {
    text.clear();
    var key: u8[>..] = [];
    var shown: u8[>..] = [];
    var raw: u8[>..] = [];
    for &it in items {
        let e = entry(it);
        key.clear();
        audioplay::entry_key(key, e);
        let name = index::display(game::ix, e);
        it.tags = audioplay::sync_tags(key, name, shown, raw);
        it.disp_at = text.len;
        it.disp_len = shown.len;
        text.append(shown);
    }
    tags_seen = audioplay::tags_stamp();
}

// RefreshTagsInPlace: names and colors change in place; the filter runs
// again only when it hides tagged rows.
fn refresh_tags_in_place() {
    if items.len == 0 { tags_seen = audioplay::tags_stamp(); return; }
    sync_all_tags();
    if only_untagged { apply_filter(); }
}

fn scan_missing(force: bool) {
    guard game::root.len > 0 && items.len > 0 else { return; }
    var rows: i64[>..] = [];
    audio_rows(rows);
    let total = rows.len;
    if audioplay::scan_start(rows, force, audioplay::SCAN_AUDIO) {
        scan_status.clear();
        format(scan_status, "Scanning headers for ", audioplay::n0(total), " audio files...");
        game::set_status(scan_status);
    }
}

fn rescan() { if !audioplay::scanning { scan_missing(true); } }

fn update_group_counts() {
    for &c in counts { c = 0; }
    for it in items { counts[1 + world::ord(it.meta.group)]++; }
    counts[0] = items.len;
}

// Called every frame the page is drawn: scan progress and results, tag
// changes, and the search box's 120 ms debounce.
fn tick() {
    if audioplay::scanning && audioplay::scan_owner == audioplay::SCAN_AUDIO {
        scan_status.clear();
        format(scan_status, "Analyzing AWC headers: ", audioplay::n0(audioplay::scan_done), " / ", audioplay::n0(audioplay::scan_total));
    }
    if audioplay::ev_scan_finished && audioplay::scan_owner == audioplay::SCAN_AUDIO {
        scan_status.clear();
        if audioplay::scan_cancelled {
            scan_status.append("Audio header scan cancelled.");
        } else {
            format(scan_status, "Classified ", audioplay::n0(audioplay::scan_count), " audio headers.");
        }
        game::set_status(scan_status);
    }
    if meta_seen != audioplay::meta_version {
        meta_seen = audioplay::meta_version;
        var key: u8[>..] = [];
        for &it in items {
            key.clear();
            audioplay::entry_key(key, entry(it));
            let m, ok = audioplay::meta_get(key, entry(it).size);
            if ok { it.meta = m; }
        }
        update_group_counts();
        apply_filter();
    }
    if tags_seen != audioplay::tags_stamp() { refresh_tags_in_place(); }
    if search != search_applied && clock() >= search_due {
        search_applied.clear();
        search_applied.append(search);
        apply_filter();
    }
}

fn search_edited() { search_due = clock() + 0.12; }

fn matches(it: Item, needle: const u8[:]) -> bool {
    let e = entry(it);
    var off: u8[>..] = [];
    audioplay::offset_text(off, e.offset);
    return audioplay::ci_contains(display(it), needle) || audioplay::ci_contains(index::name(game::ix, e), needle) ||
           audioplay::ci_contains(index::archive_path(game::ix, e), needle) || audioplay::ci_contains(off, needle) ||
           audioplay::ci_contains(group_label(it.meta), needle);
}

fn compare(a: Item, b: Item) -> i64 {
    let ea = entry(a);
    let eb = entry(b);
    match sort_by {
        SORT_LONGEST => {
            if a.meta.max_track_seconds != b.meta.max_track_seconds { return if b.meta.max_track_seconds < a.meta.max_track_seconds { -1 } else { 1 }; }
            return cmp_u64(eb.size, ea.size);
        },
        SORT_SIZE => cmp_u64(eb.size, ea.size),
        SORT_TRACKS => {
            if a.meta.stream_count != b.meta.stream_count { return if b.meta.stream_count < a.meta.stream_count { -1 } else { 1 }; }
            return cmp_u64(eb.size, ea.size);
        },
        SORT_NAME => audioplay::ci_compare(display(a), display(b)),
        _ => {
            let c = audioplay::ci_compare(index::archive_path(game::ix, ea), index::archive_path(game::ix, eb));
            if c != 0 { return c; }
            return cmp_u64(ea.offset, eb.offset);
        },
    }
}

fn cmp_u64(a: u64, b: u64) -> i64 { if a < b { -1 } else if b < a { 1 } else { 0 } }

fn apply_filter() {
    filtered.clear();
    list_info.clear();
    if items.len == 0 { list_info.append("0 items"); return; }
    let needle = trim(search_applied);
    let has_search = needle.len > 0;
    let unknown_ord = world::ord(awc::AudioGroup.Unknown);
    for it, i in items {
        if group > 0 && world::ord(it.meta.group) + 1 != group { continue; }
        if only_untagged && it.tags.custom { continue; }
        if only_streams && !has_flag(it.meta, awc::FEATURE_MULTICHANNEL) { continue; }
        if has_search && !matches(it, needle) { continue; }
        filtered.push(i);
    }
    stable_sort(filtered) { x, y => compare(items[x], items[y]) < 0 };
    var still = false;
    for i in filtered { if i == selected { still = true; } }
    if !still { selected = -1; }
    if filtered.len == items.len {
        format(list_info, audioplay::n0(filtered.len), " audio entries");
    } else {
        format(list_info, audioplay::n0(filtered.len), " of ", audioplay::n0(items.len), " audio entries");
    }
}

fn set_group(node: i64) { if node != group { group = node; apply_filter(); } }
fn set_sort(s: i64) { if s != sort_by { sort_by = s; apply_filter(); } }

// The selected rows of `items` (marked ones, else the current one).
fn selected_items(out: i64[>..]&) {
    for i in filtered { if items[i].mark { out.push(i); } }
    if out.len == 0 && selected >= 0 { out.push(selected); }
}
