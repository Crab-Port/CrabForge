// What every page shares: the open game folder, its index (with the model
// lookup and character library derived from it), the status line, and
// indexing in the background.
//
// The GUI is single-threaded apart from workers, and workers share
// nothing, so this state is plain globals. Indexing runs in a worker that
// writes the per-archive caches and reports progress; when it finishes,
// the main thread loads those caches, which is fast, and the derived
// tables from their snapshot (index::load_game).

import std;
import os;
import core.index.indexer;
import core.index.parallel;
import core.index.game_load;
namespace game;

var ix = index::Index { .. };
var ml = index::ModelLookup { .. };
var peds_lib = peds::PedLibrary { .. };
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

let SCANNED_NOTE = " entries found by scanning (tables of contents are encrypted and not decrypted; names come from resource data or are generated).";

// The index, model lookup and character library of the open folder.
fn load() {
    index::load_game(ix, ml, peds_lib, root, index_dir);
    generation++;
}

struct IndexJob { root: u8[], dir: u8[] }
struct IndexProgress { text: u8[..240], finished: bool, cancelled: bool }

// Index > Cancel Indexing: the worker finishes the archive it is on (its
// cache is saved) and stops; the next Build / Update Index resumes there.
struct CancelIndex { generation: i64 }

thread_fn index_worker(job: IndexJob) {
    var local = index::Index { .. };
    fn cancelled() -> bool {
        let c, got = qpoll<CancelIndex>();
        return got;
    }
    let done = index::index_game_parallel_cancellable(local, job.root, job.dir, cancelled) { msg =>
        var p = IndexProgress { text: [], finished: false, cancelled: false };
        p.text.append(msg[..min(msg.len, 240)]);
        qput(p);
    };
    qput(IndexProgress { text: [], finished: true, cancelled: !done });
}

var worker: i64 = -1;
var indexing_root: u8[>..];

// MainViewModel.LoadIndexAsync.
fn open_folder(path: const u8[:]) {
    root.clear();
    root.append(path);
    if index_dir.len == 0 { index::default_index_dir(index_dir); }
    set_status("Loading index...");
    load();
    if ix.entries.len == 0 {
        set_status("No index for this folder yet. Use Index > Build index (one-time scan, cached per archive).");
    } else {
        var s: u8[>..] = [];
        s.append("Index loaded: ");
        index::format_n0(s, ix.entries.len);
        s.append(SCANNED_NOTE);
        set_status(s);
    }
}

fn cancel_indexing() {
    if !busy { return; }
    qput(CancelIndex { generation: generation });
    set_status("Cancelling after the current archive...");
}

// MainViewModel.BuildIndexAsync.
fn start_indexing() {
    if busy { return; }
    if root.len == 0 || !is_dir(root) { set_status("Open the game folder first."); return; }
    if index_dir.len == 0 { index::default_index_dir(index_dir); }
    // A cancel left over from an earlier run must not stop this one.
    loop { let c, got = qpoll<CancelIndex>(); if !got { break; } }
    busy = true;
    indexing_root.clear();
    indexing_root.append(root);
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
        if p.cancelled {
            // As the C#: the index in memory stays what it was.
            set_status(index::CANCELLED_MESSAGE);
            continue;
        }
        if indexing_root != root { continue; }   // the folder changed while indexing
        load();
        var s: u8[>..] = [];
        s.append("Index ready: ");
        index::format_n0(s, ix.entries.len);
        s.append(SCANNED_NOTE);
        set_status(s);
    }
}
