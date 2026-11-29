// What every page shares: the open game folder, its index, the status
// line, and indexing in the background.
//
// The GUI is single-threaded apart from workers, and workers share
// nothing, so this state is plain globals. Indexing runs in a worker that
// writes the per-archive caches and reports progress; when it finishes,
// the main thread loads those caches, which is fast.

import std;
import os;
import core.index.indexer;
import core.index.parallel;
namespace game;

var ix = index::Index { .. };
var root: u8[>..];
var index_dir: u8[>..];
var status: u8[>..];
var busy = false;
// Bumped whenever ix is replaced, so pages can rebuild what they derived from it.
var generation = 0;

fn set_status(text: const u8[:]) {
    status.clear();
    status.append(text);
}

fn archive_file(e: index::Entry, out: u8[>..]&) {
    out.clear();
    fsutil::join(out, root, index::archive_path(ix, e));
}

struct IndexJob { root: u8[], dir: u8[] }
struct IndexProgress { text: u8[..240], finished: bool }

thread_fn index_worker(job: IndexJob) {
    var local = index::Index { .. };
    index::index_game_parallel(local, job.root, job.dir) { msg =>
        var p = IndexProgress { text: [], finished: false };
        p.text.append(msg[..min(msg.len, 240)]);
        qput(p);
    };
    qput(IndexProgress { text: [], finished: true });
}

var worker: i64 = -1;

fn open_folder(path: const u8[:]) {
    root.clear();
    root.append(path);
    if index_dir.len == 0 { index::default_index_dir(index_dir); }
    index::load_cached(ix, root, index_dir);
    generation++;
    if ix.entries.len > 0 {
        var s: u8[>..] = [];
        index::format_n0(s, ix.entries.len);
        s.append(" entries loaded from the index");
        set_status(s);
    } else {
        set_status("No index for this folder yet. Use Index > Build index (one-time scan, cached per archive).");
    }
}

// Index > Cancel Indexing: the worker finishes the archive it is on (its
// cache is saved) and stops; the next Build / Update Index resumes there.
struct CancelIndex { generation: i64 }

fn cancel_indexing() {
    if !busy { return; }
    qput(CancelIndex { generation: generation });
    set_status("Cancelling after the current archive...");
}

fn start_indexing() {
    if busy || root.len == 0 { return; }
    if index_dir.len == 0 { index::default_index_dir(index_dir); }
    busy = true;
    set_status("Indexing...");
    worker = thread_spawn(index_worker, IndexJob { root: copy(root), dir: copy(index_dir) });
}

// Called once per frame: takes the worker's progress, and the finished index.
fn poll() {
    loop {
        let p, got = qpoll<IndexProgress>();
        if !got { break; }
        if !p.finished { set_status(p.text); continue; }
        thread_wait(worker);
        worker = -1;
        busy = false;
        index::load_cached(ix, root, index_dir);
        generation++;
        var s: u8[>..] = [];
        index::format_n0(s, ix.entries.len);
        s.append(" entries indexed");
        set_status(s);
    }
}
