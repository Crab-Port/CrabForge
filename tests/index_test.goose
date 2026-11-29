import std;
import os;
import vec;
import core.carve.kind;
import core.carve.carver;
import core.index.asset_category;
import core.index.game_index;
import core.index.query;
import core.index.cache;
import core.index.game_files;
import core.index.indexer;
import core.index.model_lookup;
import core.index.snapshot;
import core.index.game_load;
import core.platform;
import core.world.archetype_defs;
import core.peds.ped_library;
import tests.check;
import tests.fixtures;
namespace index_test;

fn upper(c: u8) -> u8 { if c >= 'a' && c <= 'z' { c - 32 } else { c } }

fn eq_ci(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for c, i in a { if upper(c) != upper(b[i]) { return false; } }
    return true;
}

fn contains_ci(s: const u8[:], part: const u8[:]) -> bool {
    if part.len == 0 { return true; }
    if part.len > s.len { return false; }
    for i in 0..s.len - part.len + 1 { if eq_ci(s[i..i + part.len], part) { return true; } }
    return false;
}

// The C# CLI's Find, a linear scan in three passes.
fn oracle_lookup(ix: index::Index&, text: const u8[:]) -> i64 {
    for e, i in ix.entries { if eq_ci(index::display(ix, e), text) { return i; } }
    for e, i in ix.entries { if eq_ci(index::name(ix, e), text) && index::is_model(e.category) { return i; } }
    for e, i in ix.entries { if eq_ci(index::name(ix, e), text) { return i; } }
    return -1;
}

fn oracle_search(ix: index::Index&, text: const u8[:], out: i64[>..]&) {
    for e, i in ix.entries { if contains_ci(index::name(ix, e), text) { out.push(i); } }
}

let SYLLABLES = ["prop", "_", "v", "a", "b", "_int", "lod", "01", "x", ".", "#", "dr", "A", "Prop", "_00"];
let TAGS = ["", "dr", "ft", "mp", "td", "it", "a"];

struct Rng { s: u64 }
fn next(r: Rng&) -> u64 {
    r.s += 0x9e3779b97f4a7c15;
    var z = r.s;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}
fn below(r: Rng&, n: i64) -> i64 { (next(r) % (n as u64)) as i64 }

// An index of `n` entries over two archives, with names drawn from a few
// syllables so that names, displays and substrings repeat.
fn random_index(ix: index::Index&, r: Rng&, n: i64) {
    index::clear_index(ix);
    for a in 2 {
        let at, len = index::add_text(ix, if a == 0 { "x64/a.rpf" } else { "update/b.rpf" });
        ix.archives.push(index::Archive { path_at: at, path_len: len, length: 0, stamp: 0, first_entry: ix.entries.len, entry_count: n / 2 });
        for k in n / 2 {
            var text: u8[>..] = [];
            for s in 1 + below(r, 4) { text.append(SYLLABLES[below(r, SYLLABLES.len)]); }
            var e = index::Entry { archive: a as i32, kind: carve::Kind.Resource, .. };
            e.name_at, e.name_len = index::add_text(ix, text);
            e.tag.append(TAGS[below(r, TAGS.len)]);
            e.category = if below(r, 2) == 0 { index::Category.Props } else { index::Category.Audio };
            ix.entries.push(e);
        }
    }
}

// `text` with random letters flipped in case, or a random cut of it.
fn variant(r: Rng&, text: const u8[:], cut: bool) -> u8[>..] {
    var s: u8[>..] = [];
    var a = 0;
    var b = text.len;
    if cut && text.len > 0 {
        a = below(r, text.len);
        b = a + 1 + below(r, text.len - a);
    }
    for c in text[a..b] {
        let flip = below(r, 2) == 0;
        s.push(if flip && c >= 'a' && c <= 'z' { c - 32 } else if flip && c >= 'A' && c <= 'Z' { c + 32 } else { c });
    }
    return s;
}

fn check_queries(ix: index::Index&, r: Rng&, what: const u8[:]) {
    var lookups_ok = 0;
    var searches_ok = 0;
    let rounds = 300;
    for k in rounds {
        let e = ix.entries[below(r, ix.entries.len)];
        let q = match k % 4 {
            0 => variant(r, index::display(ix, e), false),
            1 => variant(r, index::name(ix, e), false),
            2 => variant(r, index::display(ix, e), true),
            _ => str("nope", k),
        };
        let want_row = oracle_lookup(ix, q);
        if index::lookup(ix, q) == want_row && index::scan_lookup(ix, q) == want_row { lookups_ok++; }
        else { print("  lookup '", q, "': got ", index::lookup(ix, q), ", want ", oracle_lookup(ix, q)); }

        let part = if k % 5 == 0 { str("") } else { variant(r, index::name(ix, e), true) };
        var want: i64[>..] = [];
        oracle_search(ix, part, want);
        var got: i64[>..] = [];
        let count = index::search(ix, part) { row => got.push(row); };
        if count == want.len && got == want { searches_ok++; }
        else { print("  search '", part, "': got ", count, " ", got.len, ", want ", want.len); }
    }
    check::eq(lookups_ok, rounds, str(what, ": lookups equal the linear scan"));
    check::eq(searches_ok, rounds, str(what, ": searches equal the linear scan"));
}

fn test_queries() {
    var r = Rng { s: 7 };
    var ix = index::Index { .. };
    random_index(ix, r, 4000);
    check_queries(ix, r, "index query");
    check::that(index::query_bytes(ix) > 0 && ix.built.ordered, "query tables built in name order");

    // Reordered rows: name_at no longer grows with the row.
    let n = ix.entries.len;
    for i in n / 2 { swap(ix.entries[i], ix.entries[n - 1 - i]); }
    index::touch(ix);
    check_queries(ix, r, "index query, rows reordered");
    check::that(!ix.built.ordered && ix.by_offset.len == n, "reordered rows get an offset table");

    // A rebuilt index invalidates the tables.
    random_index(ix, r, 1000);
    check_queries(ix, r, "index query, rebuilt");

    var empty = index::Index { .. };
    check::eq(index::lookup(empty, "x"), -1, "empty index lookup");
    check::eq(index::search(empty, "x") { row => }, 0, "empty index search");
    check::eq(index::search(empty, "") { row => }, 0, "empty index empty search");
}


// A small game as the indexer leaves it: .rpf stubs and their RFIX
// caches, with drawables (ped pieces among them), a dictionary and
// archetype definitions, so the lookup and the ped library have content.
fn cached_game(root: const u8[:], r: Rng&) {
    let game = str(root, "/game");
    let index_dir = str(root, "/index");
    assert(index::make_dirs(str(game, "/x64")) && index::make_dirs(index_dir));
    var ix = index::Index { .. };
    for a in 3 {
        let rel = str("x64/a", a, ".rpf");
        let path = str(game, "/", rel);
        var stub: u8[>..] = [];
        stub.append("9FPR");
        push_n(stub, 0, 100 + a);
        assert(write_file(path, stub));
        let info, ok = platform::stat(path);
        index::clear_index(ix);
        let pat, plen = index::add_text(ix, rel);
        ix.archives.push(index::Archive { path_at: pat, path_len: plen, length: info.size, stamp: index::ticks_of(info.mtime_ns),
                                          first_entry: 0, entry_count: 40 });
        for k in 40 {
            var text: u8[>..] = [];
            var tag = "dr";
            match k % 8 {
                0 => format(text, "cs_guy", a, "_head_mr1_lat_000_m_full"),
                1 => format(text, "cs_guy", a, "_shirtcasual_mr1_000_full"),
                2 => text.append(if a == 0 { "hand_mr1_000_nude_cull" } else { "feet_mr1_000_nude_cull" }),
                3 => { format(text, "drawables_", k); tag = "dd"; },
                4 => { format(text, "archetypes_", k); tag = "at"; },
                5 => { format(text, "prop_box_", a, "_", k); tag = "ft"; },
                _ => format(text, "prop_crate_", below(r, 30)),
            }
            var e = index::Entry { archive: 0, offset: (0x1000 * k) as u64, size: 20000, kind: carve::Kind.Resource, .. };
            e.name_at, e.name_len = index::add_text(ix, text);
            e.tag.append(tag);
            e.category = index::category_of(e.kind, text, e.tag, index::Category.Binary, false);
            e.first_stream = ix.streams.len;
            e.first_child = ix.children.len;
            e.first_arch = ix.archetypes.len;
            if tag == "dd" {
                for c in 3 { ix.children.push(index::Child { hash: (next(r) & 0xffff) as u32, drawable: (0x100 * c) as i32 }); }
                e.child_count = 3;
            }
            if tag == "at" {
                for c in 4 { ix.archetypes.push(world::ArchetypeDef { name: (next(r) & 0xffff) as u32, lod_distance: 100.0, radius: 5.0 }); }
                e.arch_count = 4;
            }
            ix.entries.push(e);
        }
        var cache: u8[>..] = [];
        index::cache_path(cache, index_dir, rel);
        assert(index::save_cache(ix, 0, cache));
    }
}

fn same_lookup(a: index::ModelLookup&, b: index::ModelLookup&) -> bool {
    if a.models.count != b.models.count || a.archetypes.count != b.archetypes.count { return false; }
    var same = true;
    a.models.each() { h, m => let o = b.models.get(h); if !o || o != m { same = false; } };
    a.archetypes.each() { h, d => let o = b.archetypes.get(h); if !o || o != d { same = false; } };
    return same;
}

fn test_snapshot() {
    let root = check::tmp("crabforge_index_test");
    fixtures::remove_tree(root);
    var r = Rng { s: 11 };
    cached_game(root, r);
    let game = str(root, "/game");
    let index_dir = str(root, "/index");

    var ix = index::Index { .. };
    index::load_cached(ix, game, index_dir);
    check::eq(ix.entries.len, 120, "snapshot game entries");
    var ml = index::ModelLookup { .. };
    var lib = peds::PedLibrary { .. };
    index::build_model_lookup(ml, ix);
    peds::build_peds(lib, ix);
    check::that(ml.models.count > 0 && ml.archetypes.count > 0 && lib.characters.len == 3, "snapshot game has models and peds");

    var ml2 = index::ModelLookup { .. };
    var lib2 = peds::PedLibrary { .. };
    check::that(!index::load_snapshot(ix, ml2, lib2, game, index_dir), "no snapshot yet");
    check::that(index::save_snapshot(ix, ml, lib, game, index_dir), "snapshot written");
    check::that(index::load_snapshot(ix, ml2, lib2, game, index_dir), "snapshot read back");
    check::that(same_lookup(ml, ml2), "snapshot keeps the model lookup");
    check::that(lib2.characters == lib.characters && lib2.pieces == lib.pieces && lib2.names == lib.names, "snapshot keeps the ped library");

    var ix3 = index::Index { .. };
    var ml3 = index::ModelLookup { .. };
    var lib3 = peds::PedLibrary { .. };
    index::load_game(ix3, ml3, lib3, game, index_dir);
    check::that(ix3.entries == ix.entries && same_lookup(ml, ml3) && lib3.characters == lib.characters, "load_game from the snapshot");

    // Damage anywhere in the file means rebuilding, never a wrong answer.
    var path: u8[>..] = [];
    index::snapshot_path(path, index_dir, game);
    var good: u8[>..] = [];
    assert(read_file(path, good));
    var rejected = 0;
    var tries = 0;
    for at in [0, 5, 13, 17, 40, good.len / 3, good.len / 2, good.len - 1] {
        var bad = copy(good);
        bad[at] ^= 0x41;
        assert(write_file(path, bad));
        tries++;
        if !index::load_snapshot(ix, ml2, lib2, game, index_dir) && ml2.models.count == 0 && lib2.characters.len == 0 { rejected++; }
    }
    check::eq(rejected, tries, "every damaged snapshot is rejected");
    assert(write_file(path, good[..good.len - 9]));
    check::that(!index::load_snapshot(ix, ml2, lib2, game, index_dir), "a truncated snapshot is rejected");
    assert(write_file(path, good));
    check::that(index::load_snapshot(ix, ml2, lib2, game, index_dir), "the restored snapshot loads");

    // A snapshot made for other archives or caches is stale.
    assert(append_file(str(game, "/x64/a1.rpf"), "more"));
    check::that(!index::load_snapshot(ix, ml2, lib2, game, index_dir), "a changed archive makes the snapshot stale");
    var ix4 = index::Index { .. };
    var ml4 = index::ModelLookup { .. };
    var lib4 = peds::PedLibrary { .. };
    index::load_game(ix4, ml4, lib4, game, index_dir);
    check::eq(ix4.entries.len, 80, "the stale archive's cache no longer counts");
    var built = index::ModelLookup { .. };
    index::build_model_lookup(built, ix4);
    check::that(same_lookup(built, ml4), "load_game rebuilt the lookup for the new index");
    check::that(index::load_snapshot(ix4, ml2, lib2, game, index_dir), "load_game wrote a fresh snapshot");
    check::that(!index::load_snapshot(ix, ml2, lib2, game, index_dir), "a snapshot for another index size is not used");
    fixtures::remove_tree(root);
}


fn test_cancel() {
    let root = check::tmp("crabforge_index_cancel");
    fixtures::remove_tree(root);
    let game = str(root, "/game");
    let index_dir = str(root, "/index");
    assert(index::make_dirs(game));
    // Three archives of one, two and three drawables: indexed smallest first.
    for a in 3 {
        var file: u8[>..] = [];
        fixtures::rpf_begin(file);
        for k in a + 1 {
            var sys: u8[>..] = [];
            var gfx: u8[>..] = [];
            fixtures::named_drawable(sys, gfx, str("xa_box_", a, "_", k));
            fixtures::rpf_add(file, sys, gfx);
        }
        assert(write_file(str(game, "/a", a, ".rpf"), file));
    }

    var asked = 0;
    fn stop_after_one() -> bool { asked++; return asked > 1; }
    var log: u8[>..] = [];
    var ix = index::Index { .. };
    let finished = index::index_game_cancellable(ix, game, index_dir, stop_after_one) { msg => log.append(msg); log.push('\n'); };
    check::that(!finished, "a cancelled index_game says so");
    check::that(ends_with(log, "Indexing cancelled. Finished archives stay cached.\n") && find(log, "Indexed ") < 0,
                str("cancelling reports the C# message, log:\n", log));
    check::that(find(log, "a0.rpf") >= 0 && find(log, "a1.rpf") < 0, "cancelling stops before the next archive");
    check::eq(ix.archives.len, 1, "the finished archive is in the index");
    check::that(file_exists(str(index_dir, "/a0.rpf.rfx")) && !file_exists(str(index_dir, "/a1.rpf.rfx"))
                && !file_exists(str(index_dir, "/a2.rpf.rfx")), "the finished archive's cache stays, no other is written");

    log.clear();
    check::that(index::index_game_cancellable(ix, game, index_dir, index::never_cancelled) { msg => log.append(msg); log.push('\n'); },
                "an uncancelled index_game finishes");
    check::that(find(log, "a0.rpf: scanning") < 0 && find(log, "a1.rpf: scanning") >= 0 && find(log, "a2.rpf: scanning") >= 0,
                "the next run reuses the cached archive and indexes the rest");
    check::that(ix.archives.len == 3 && ix.entries.len == 6 && ends_with(log, "Indexed 6 entries in 3 archives.\n"), "the whole game is indexed");
    fixtures::remove_tree(root);
}

fn ::test_index() {
    index_test::test_queries();
    index_test::test_snapshot();
    index_test::test_cancel();
}
