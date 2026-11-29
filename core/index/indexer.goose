// Indexing a game: carve every archive, name what was carved, and keep
// one cache file per archive so the next start only re-reads archives
// that changed. Sequential; a threaded variant goes in a file of its own.

import std;
import os;
import vec;
import core.platform;
import core.fsutil;
import core.carve.kind;
import core.carve.carver;
import core.index.asset_category;
import core.index.game_index;
import core.index.naming;
import core.index.cache;
namespace index;

// .NET DateTime ticks (100 ns since 0001-01-01) of a Unix time in ns.
fn ticks_of(mtime_ns: i64) -> i64 { div_euclid(mtime_ns, 100) + 621355968000000000 }

fn synthetic_name(out: u8[>..]&, e: carve::Entry) {
    match e.kind {
        Audio => { out.append("sound_"); format_uint(out, e.offset, 16); out.push('_'); out.append(e.sub); },
        Video => { out.append("video_"); format_uint(out, e.offset, 16); out.push('_'); out.append(e.sub); },
        Resource => { out.append("res_"); format_uint(out, e.offset, 16); out.append("_r"); out.append(e.sub); },
        _ => { out.append(e.ext); out.push('_'); format_uint(out, e.offset, 16); },
    }
}

// Names every resource entry of the scan into `out`, in entry order.
// `P(done, total)` follows the count of resources named.
fn name_all<P>(path: const u8[:], entries: const carve::Entry[:], table: const carve::ZStream[:], out: Naming&) {
    var total = 0;
    for e in entries { if is_resource(e) { total++; } }
    var done = 0;
    for e, i in entries {
        if !is_resource(e) { continue; }
        name_entry(path, i, e, table, out);
        done++;
        P(done, total);
    }
}

fn is_resource(e: carve::Entry) -> bool { e.kind == carve::Kind.Resource || e.kind == carve::Kind.RageObj }

// Carves and names the archive at `path`, appending it to `ix` as
// `relative` with length and stamp 0, and returns its archive row.
// `S(path, entries, table, progress)` scans (carve::scan_archive or its
// parallel twin), `N` names (name_all or its parallel twin), and
// `F(message)` reports progress.
fn index_archive_using<S, N, F>(ix: Index&, path: const u8[:], relative: const u8[:]) -> i64 {
    fn scanned(done: u64, total: u64) {
        var msg: u8[>..] = [];
        msg.append("scanning ");
        format_flt(msg, 100.0 * done / total, 0);
        msg.push('%');
        F(msg);
    }
    fn named(done: i64, total: i64) {
        if done % 5000 != 0 { return; }
        var msg: u8[>..] = [];
        msg.append("naming ");
        format_n0(msg, done);
        msg.push('/');
        format_n0(msg, total);
        F(msg);
    }
    var entries: carve::Entry[>..] = [];
    var table: carve::ZStream[>..] = [];
    S(path, entries, table, scanned);
    var naming = Naming { .. };
    N(path, entries, table, naming, named);
    stable_sort(naming.rows) { a, b => a.entry < b.entry };
    name_placements(naming, entries);
    return add_archive(ix, relative, entries, table, naming);
}

fn index_archive<F>(ix: Index&, path: const u8[:], relative: const u8[:]) -> i64 {
    return index_archive_using(ix, path, relative, carve::scan_archive, name_all, F);
}

// Appends the named scan to `ix` as one archive; returns its row.
fn add_archive(ix: Index&, relative: const u8[:], entries: const carve::Entry[:], table: const carve::ZStream[:],
               naming: Naming&) -> i64 {
    var row_of: i64[>..] = [];
    push_n(row_of, -1, entries.len);
    for r, k in naming.rows { row_of[r.entry] = k; }

    let row = ix.archives.len;
    let path_at, path_len = add_text(ix, relative);
    ix.archives.push(Archive { path_at: path_at, path_len: path_len, length: 0, stamp: 0,
                               first_entry: ix.entries.len, entry_count: entries.len });
    for e, i in entries {
        var x = Entry { archive: row as i32, offset: e.offset, kind: e.kind, sub: e.sub, .. };
        x.size = if e.count == 0 { e.raw_size } else { e.usize };
        var skel = Category.Binary;
        var has_skel = false;
        let k = row_of[i];
        if k >= 0 {
            let r = naming.rows[k];
            x.name_at, x.name_len = add_text(ix, naming.text[r.name_at..r.name_at + r.name_len]);
            x.tag = r.tag;
            skel = r.skel;
            has_skel = r.has_skel;
            if r.placement { x.bounds = r.bounds; }
            x.first_child = ix.children.len;
            x.child_count = r.child_count as i32;
            for c in naming.children[r.first_child..r.first_child + r.child_count] { ix.children.push(c); }
            x.first_arch = ix.archetypes.len;
            x.arch_count = r.arch_count as i32;
            for d in naming.archetypes[r.first_arch..r.first_arch + r.arch_count] { ix.archetypes.push(d); }
        } else {
            var text: u8[>..] = [];
            synthetic_name(text, e);
            x.name_at, x.name_len = add_text(ix, text);
            x.first_child = ix.children.len;
            x.first_arch = ix.archetypes.len;
        }
        x.category = category_of(e.kind, name(ix, x), x.tag, skel, has_skel);
        x.first_stream = ix.streams.len;
        if e.first >= 0 && e.count > 0 && e.first + e.count <= table.len {
            for s in table[e.first..e.first + e.count] { ix.streams.push(s); }
            x.stream_count = e.count as i32;
        }
        ix.entries.push(x);
    }
    return row;
}

// The archive's path below `root`, with '/' separators.
fn relative_to(out: u8[>..]&, root: const u8[:], path: const u8[:]) {
    var rest = path;
    if starts_with(path, root) {
        rest = path[root.len..];
        if rest.len > 0 && (rest[0] == '/' || rest[0] == '\\') { rest = rest[1..]; }
    }
    for c in rest { out.push(if c == '\\' { '/' } else { c }); }
}

struct RpfFile { at: i64, len: i64, size: i64, stamp: i64 }

// Every .rpf under `root` that can be stat'ed, in the order found; `list`
// holds their paths, one per line.
fn find_archives(root: const u8[:], list: u8[>..]&, files: RpfFile[>..]&) {
    fsutil::find_files(root, ".rpf", list);
    var at = 0;
    while at < list.len {
        let nl = at + find(list[at..], "\n");
        let info, ok = platform::stat(list[at..nl]);
        if ok { files.push(RpfFile { at: at, len: nl - at, size: info.size, stamp: ticks_of(info.mtime_ns) }); }
        at = nl + 1;
    }
}

// Replaces `ix` with the whole game under `game_root`, smallest archive
// first. Archives whose cache in `index_dir` matches their length and
// stamp load from it; the rest are indexed and their cache rewritten.
// `F(message)` reports progress, with the C#'s wording. `S` and `N` scan
// and name as in index_archive_using.
fn index_game_using<S, N, F>(ix: Index&, game_root: const u8[:], index_dir: const u8[:]) {
    clear_index(ix);
    make_dirs(index_dir);
    var list: u8[>..] = [];
    var files: RpfFile[>..] = [];
    find_archives(game_root, list, files);
    stable_sort(files) { a, b => a.size < b.size };

    for f, i in files {
        let path = list[f.at..f.at + f.len];
        var rel: u8[>..] = [];
        relative_to(rel, game_root, path);
        var cache: u8[>..] = [];
        cache_path(cache, index_dir, rel);
        if load_cache(ix, cache, f.size, f.stamp) { continue; }

        var prefix: u8[>..] = [];
        format(prefix, "[", i + 1, "/", files.len, "] ", rel, ": ");
        let row = index_archive_using(ix, path, rel, S, N) { msg =>
            var line: u8[>..] = [];
            line.append(prefix);
            line.append(msg);
            F(line);
        };
        ix.archives[row].length = f.size;
        ix.archives[row].stamp = f.stamp;
        save_cache(ix, row, cache);
    }

    var done: u8[>..] = [];
    done.append("Indexed ");
    format_n0(done, ix.entries.len);
    format(done, " entries in ", files.len, " archives.");
    F(done);
}

fn index_game<F>(ix: Index&, game_root: const u8[:], index_dir: const u8[:]) {
    index_game_using(ix, game_root, index_dir, carve::scan_archive, name_all, F);
}

// Replaces `ix` with whatever the caches in `index_dir` still hold for
// the game under `game_root`, without indexing anything.
fn load_cached(ix: Index&, game_root: const u8[:], index_dir: const u8[:]) {
    clear_index(ix);
    if !is_dir(game_root) || !is_dir(index_dir) { return; }
    var list: u8[>..] = [];
    var files: RpfFile[>..] = [];
    find_archives(game_root, list, files);
    for f in files {
        var rel: u8[>..] = [];
        relative_to(rel, game_root, list[f.at..f.at + f.len]);
        var cache: u8[>..] = [];
        cache_path(cache, index_dir, rel);
        load_cache(ix, cache, f.size, f.stamp);
    }
}
