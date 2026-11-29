// Indexing a game: carve every archive, name what was carved, and keep
// one cache file per archive so the next start only re-reads archives
// that changed. Sequential; a threaded variant goes in a file of its own.

import std;
import os;
import vec;
import core.platform;
import core.fsutil;
import core.netfmt;
import core.carve.kind;
import core.carve.carver;
import core.index.asset_category;
import core.index.game_index;
import core.index.naming;
import core.index.cache;
import core.index.game_files;
namespace index;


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
        netfmt::fixed(msg, 100.0 * done / total, 0);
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

let CANCELLED_MESSAGE = "Indexing cancelled. Finished archives stay cached.";

fn never_cancelled() -> bool { false }

// Replaces `ix` with the whole game under `game_root`, smallest archive
// first. Archives whose cache in `index_dir` matches their length and
// stamp load from it; the rest are indexed and their cache rewritten.
// `F(message)` reports progress, with the C#'s wording. `S` and `N` scan
// and name as in index_archive_using.
//
// `C()` is asked before each archive, so after the previous one's cache
// is saved and never during a scan or naming pass. When it says stop,
// F reports the C# GUI's "Indexing cancelled. Finished archives stay
// cached." and the result is false; `ix` then holds only the archives
// done so far, which the C# threw away too.
fn index_game_cancellable_using<S, N, C, F>(ix: Index&, game_root: const u8[:], index_dir: const u8[:]) -> bool {
    clear_index(ix);
    make_dirs(index_dir);
    var list: u8[>..] = [];
    var files: RpfFile[>..] = [];
    find_archives(game_root, list, files);
    stable_sort(files) { a, b => a.size < b.size };

    for f, i in files {
        if C() {
            F(CANCELLED_MESSAGE);
            return false;
        }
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
    return true;
}

fn index_game_using<S, N, F>(ix: Index&, game_root: const u8[:], index_dir: const u8[:]) {
    index_game_cancellable_using(ix, game_root, index_dir, S, N, never_cancelled, F);
}

fn index_game<F>(ix: Index&, game_root: const u8[:], index_dir: const u8[:]) {
    index_game_using(ix, game_root, index_dir, carve::scan_archive, name_all, F);
}

fn index_game_cancellable<C, F>(ix: Index&, game_root: const u8[:], index_dir: const u8[:]) -> bool {
    return index_game_cancellable_using(ix, game_root, index_dir, carve::scan_archive, name_all, C, F);
}

// Replaces `ix` with whatever the caches in `index_dir` still hold for
// the game under `game_root`, without indexing anything.
fn load_cached(ix: Index&, game_root: const u8[:], index_dir: const u8[:]) { load_rfix(ix, game_root, index_dir); }

// load_cached from the RFIX caches alone, one archive at a time.
fn load_rfix(ix: Index&, game_root: const u8[:], index_dir: const u8[:]) {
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
