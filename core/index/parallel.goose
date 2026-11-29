// Indexing on every core: the parallel carver scans, and workers name the
// carved resources in chunks. Workers share nothing: each reads the
// archive itself and sends its rows back as flat values, which are merged
// and sorted by entry, so the index (and its cache file) comes out exactly
// as the sequential indexer makes it.
//
// Threads need `goose build`: only the CLI and GUI import this file.

import std;
import core.carve.carver;
import core.carve.parallel;
import core.world.archetype_defs;
import core.index.game_index;
import core.index.naming;
import core.index.indexer;
namespace index;

let NAME_CHUNK = 256;

// A run of resource entries, their streams copied into a table of their own.
struct NameJob { first: i64, path: u8[], ids: i64[], entries: carve::Entry[], table: carve::ZStream[] }

struct NameDone {
    count: i64,
    rows: Named[],
    text: u8[],
    refs: u32[],
    children: Child[],
    archetypes: world::ArchetypeDef[],
}

thread_fn name_worker() {
    loop {
        let job = qget<NameJob>();
        guard job.first >= 0 else { break; }
        var out = Naming { .. };
        for e, k in job.entries { name_entry(job.path, job.ids[k], e, job.table, out); }
        qput(NameDone { count: job.entries.len, rows: copy(out.rows), text: copy(out.text), refs: copy(out.refs),
                        children: copy(out.children), archetypes: copy(out.archetypes) });
    }
}

fn merge_named(out: Naming&, d: const NameDone&) {
    for r in d.rows {
        var x = r;
        x.name_at += out.text.len;
        x.first_ref += out.refs.len;
        x.first_child += out.children.len;
        x.first_arch += out.archetypes.len;
        out.rows.push(x);
    }
    out.text.append(d.text);
    out.refs.append(d.refs);
    out.children.append(d.children);
    out.archetypes.append(d.archetypes);
}

// name_all on hardware_threads() workers. Rows arrive in any order;
// index_archive_using sorts them by entry.
fn name_all_parallel<P>(path: const u8[:], entries: const carve::Entry[:], table: const carve::ZStream[:], out: Naming&) {
    var total = 0;
    for e in entries { if is_resource(e) { total++; } }
    if total == 0 { return; }

    var jobs = 0;
    var ids: i64[>..] = [];
    var chunk: carve::Entry[>..] = [];
    var rows: carve::ZStream[>..] = [];
    for e, i in entries {
        if is_resource(e) && e.first >= 0 && e.count >= 0 && e.first + e.count <= table.len {
            var local = e;
            local.first = rows.len;
            rows.append(table[e.first..e.first + e.count]);
            ids.push(i);
            chunk.push(local);
        }
        if chunk.len > 0 && (chunk.len == NAME_CHUNK || i == entries.len - 1) {
            qput(NameJob { first: jobs, path: path, ids: copy(ids), entries: copy(chunk), table: copy(rows) });
            jobs++;
            ids.clear();
            chunk.clear();
            rows.clear();
        }
    }
    let workers = min(jobs, max(1, hardware_threads()));
    for i in workers { qput(NameJob { first: -1, path: "", ids: [], entries: [], table: [] }); }
    var threads: i64[>..] = [];
    for i in workers { threads.push(thread_spawn(name_worker)); }

    var done = 0;
    for j in jobs {
        let d = qget<NameDone>();
        merge_named(out, d);
        for k in done + 1..done + d.count + 1 { P(k, total); }
        done += d.count;
    }
    for t in threads { thread_wait(t); }
}

fn index_archive_parallel<F>(ix: Index&, path: const u8[:], relative: const u8[:]) -> i64 {
    return index_archive_using(ix, path, relative, carve::scan_archive_parallel, name_all_parallel, F);
}

fn index_game_parallel<F>(ix: Index&, game_root: const u8[:], index_dir: const u8[:]) {
    index_game_using(ix, game_root, index_dir, carve::scan_archive_parallel, name_all_parallel, F);
}

// index_game_parallel that stops between archives when `C()` says so; see
// index_game_cancellable_using. False when cancelled.
fn index_game_parallel_cancellable<C, F>(ix: Index&, game_root: const u8[:], index_dir: const u8[:]) -> bool {
    return index_game_cancellable_using(ix, game_root, index_dir, carve::scan_archive_parallel, name_all_parallel, C, F);
}
