// The benchmarked operations, one per process run so that the peak RSS
// (/proc/self/status VmHWM) belongs to that operation. Each prints one
// line per repetition: the operation, wall time, peak RSS and a result
// that does not depend on archive order, to compare with the C# bench.

import std;
import os;
import core.platform;
import core.hashing.joaat;
import core.world.ordinal;
import core.index.asset_category;
import core.index.game_index;
import core.index.indexer;
import core.index.snapshot;
import core.index.game_load;
import core.index.query;
import core.index.model_lookup;
import core.peds.ped_library;
namespace bench;

// A field of /proc/self/status in MB, 0 where there is none.
fn proc_mb(field: const u8[:]) -> f64 {
    var text: u8[>..] = [];
    if !read_file("/proc/self/status", text) { return 0.0; }
    var kb = 0;
    each_split(text, '\n') {
        if starts_with(it, field) {
            let v, ok = parse_int(trim(it[field.len..it.len - 2]));
            if ok { kb = v; }
        }
    };
    return kb / 1024.0;
}

fn peak_mb() -> f64 { proc_mb("VmHWM:") }

fn report(op: const u8[:], run: i64, seconds: f64, result: const u8[:]) {
    var line: u8[>..] = [];
    format(line, "goose ", op, " run=", run, " ms=");
    format_flt(line, seconds * 1000.0, 1);
    line.append(" peak_mb=");
    format_flt(line, peak_mb(), 0);
    format(line, " result=", result);
    print(line);
}

fn load_queries(root: const u8[:], lookups: u8[>..]&, searches: u8[>..]&) {
    var text: u8[>..] = [];
    read_file(str(root, "/queries.txt"), text);
    each_split(text, '\n') {
        if starts_with(it, "lookup ") { lookups.append(it[7..]); lookups.push('\n'); }
        if starts_with(it, "search ") { searches.append(it[7..]); searches.push('\n'); }
    };
}

fn run_op(root: const u8[:], op: const u8[:], reps: i64) -> i32 {
    let game = str(root, "/game");
    let index_dir = str(root, "/index");
    var ix = index::Index { .. };

    if op == "load_cached" {
        for k in reps {
            let t = clock();
            index::load_cached(ix, game, index_dir);
            report(op, k, clock() - t, str(ix.entries.len, " entries"));
        }
        return 0;
    }
    if op == "load_game" {
        for k in reps {
            var ml = index::ModelLookup { .. };
            var lib = peds::PedLibrary { .. };
            let t = clock();
            index::load_game(ix, ml, lib, game, index_dir);
            report(op, k, clock() - t, str(ix.entries.len, " entries, ", ml.models.count, " models, ", lib.characters.len, " characters"));
        }
        return 0;
    }
    if op == "snapshot_write" {
        index::load_cached(ix, game, index_dir);
        var ml = index::ModelLookup { .. };
        var lib = peds::PedLibrary { .. };
        index::build_model_lookup(ml, ix);
        peds::build_peds(lib, ix);
        for k in reps {
            let t = clock();
            let ok = index::save_snapshot(ix, ml, lib, game, index_dir);
            var path: u8[>..] = [];
            index::snapshot_path(path, index_dir, game);
            let info, found = platform::stat(path);
            report(op, k, clock() - t, str(if ok { "written " } else { "FAILED " }, info.size / (1 << 20), " MB"));
        }
        return 0;
    }

    index::load_cached(ix, game, index_dir);
    if ix.entries.len == 0 { print("no index under ", root); return 1; }
    var lookups: u8[>..] = [];
    var searches: u8[>..] = [];
    load_queries(root, lookups, searches);

    // The C# bench lists its index in this archive order, so first-match answers compare.
    var order: u8[>..] = [];
    for a in ix.archives {
        order.append(ix.names[(a.path_at as i64)..a.path_at as i64 + a.path_len]);
        order.push('\n');
    }
    write_file(str(root, "/archives.txt"), order);

    for k in reps {
        let t = clock();
        var result: u8[>..] = [];
        if op == "query_build" {
            index::touch(ix);
            index::pool_ready(ix);
            let pool_s = clock() - t;
            let pool_mb = index::query_bytes(ix) / (1 << 20);
            index::tables_ready(ix);
            result.append("pool ");
            format_flt(result, pool_s * 1000.0, 1);
            format(result, " ms ", pool_mb, " MB, all ", index::query_bytes(ix) / (1 << 20), " MB");
        } else if op == "lookup" {
            var found = 0;
            var sum: u64 = 0;
            each_split(lookups, '\n') {
                let row = if it.len > 0 { index::lookup(ix, it) } else { -1 };
                if row >= 0 {
                    found++;
                    var d = index::display(ix, ix.entries[row]);
                    to_lower(d);
                    sum += hashing::joaat(d);
                }
            };
            format(result, found, " found, sum ", sum);
        } else if op == "lookup_check" {
            // Every lookup against the C#'s three linear passes.
            fn upper(c: u8) -> u8 { if c >= 'a' && c <= 'z' { c - 32 } else { c } }
            fn eq_ci(a: const u8[:], b: const u8[:]) -> bool {
                if a.len != b.len { return false; }
                for c, i in a { if upper(c) != upper(b[i]) { return false; } }
                return true;
            }
            var bad = 0;
            each_split(lookups, '\n') {
                if it.len > 0 {
                    fn display_is(e: index::Entry, q: const u8[:]) -> bool {
                        let n = index::name(ix, e);
                        if e.tag.len == 0 { return eq_ci(n, q); }
                        return q.len == n.len + 2 + e.tag.len && eq_ci(n, q[..n.len]) && q[n.len] == '.' && q[n.len + 1] == '#'
                            && eq_ci(e.tag, q[n.len + 2..]);
                    }
                    var want = -1;
                    for e, i in ix.entries { if display_is(e, it) { want = i; break; } }
                    if want < 0 { for e, i in ix.entries { if eq_ci(index::name(ix, e), it) && index::is_model(e.category) { want = i; break; } } }
                    if want < 0 { for e, i in ix.entries { if eq_ci(index::name(ix, e), it) { want = i; break; } } }
                    let got = index::lookup(ix, it);
                    if got != want { bad++; print("  ", it, ": got ", got, ", want ", want); }
                }
            };
            format(result, bad, " mismatches");
        } else if op == "search" {
            each_split(searches, '\n') {
                if it.len > 0 {
                    let n = index::search(ix, it) { row => };
                    format(result, n, ",");
                }
            };
        } else if op == "categories" {
            var counts: i64[32] = [0; 32];
            for e in ix.entries { counts[world::ord(e.category)] += 1; }
            for c in 19 { format(result, counts[c], ","); }
        } else if op == "model_lookup" {
            var ml = index::ModelLookup { .. };
            index::build_model_lookup(ml, ix);
            format(result, ml.models.count, " models, ", ml.archetypes.count, " archetypes");
        } else if op == "peds" {
            var lib = peds::PedLibrary { .. };
            peds::build_peds(lib, ix);
            format(result, lib.characters.len, " characters, ", lib.pieces.len, " pieces");
        } else {
            print("unknown operation ", op);
            return 1;
        }
        report(op, k, clock() - t, result);
    }
    return 0;
}
