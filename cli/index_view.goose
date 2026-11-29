// Loading the index and finding entries in it, as the C# Load / Find /
// Enum.TryParse<AssetCategory> did.

import std;
import os;
import core.world.ordinal;
import core.index.asset_category;
import core.index.game_index;
import core.index.cache;
import core.index.indexer;
import cli.text;
namespace cli;

let CATEGORY_COUNT = 19;

fn index_dir() -> u8[>..] {
    var d: u8[>..] = [];
    index::default_index_dir(d);
    return d;
}

// The cached index of the game under `root`; complains when there is none.
fn load(ix: index::Index&, root: const u8[:]) {
    index::load_cached(ix, root, index_dir());
    if ix.entries.len == 0 { err_line(str("No index for '", root, "'. Run 'crabforge index ", root, "' first.")); }
}

fn cat_of(c: u8) -> index::Category { let v, ok = world::from_ord<index::Category>(c); v }

fn category_names() -> u8[>..] {
    var s: u8[>..] = [];
    const for <N, V> in variants<index::Category> {
        if s.len > 0 { s.append(", "); }
        s.append(N);
    }
    return s;
}

// Enum.TryParse(text, ignoreCase: true): a name, or any number (a number
// outside the enum names no category, as the C# value would match nothing).
fn parse_category(text: const u8[:]) -> i64, bool {
    let t = trim(text);
    var k = 0;
    const for <N, V> in variants<index::Category> {
        if eq_ci(t, N) { return k, true; }
        k++;
    }
    let v, ok = parse_i32(t);
    return v, ok;
}

// What the C# printed for a parsed category: its name, or the bare number.
fn category_text(c: i64) -> u8[>..] {
    if c >= 0 && c < CATEGORY_COUNT { return str(enum_name(cat_of(c as u8))); }
    return str(c);
}

fn has_category(e: index::Entry, c: i64) -> bool { world::ord(e.category) == c }

// The entry `name` means: its display name, else a model of that name,
// else anything of that name; -1, with a hint, when there is none.
fn find_entry(ix: index::Index&, name: const u8[:]) -> i64 {
    for e, i in ix.entries { if eq_ci(index::display(ix, e), name) { return i; } }
    for e, i in ix.entries { if eq_ci(index::name(ix, e), name) && index::is_model(e.category) { return i; } }
    for e, i in ix.entries { if eq_ci(index::name(ix, e), name) { return i; } }
    err_line(str("'", name, "' is not in the index. Try 'crabforge search'."));
    return -1;
}

fn archive_file(ix: index::Index&, root: const u8[:], e: index::Entry) -> u8[>..] {
    var p: u8[>..] = [];
    fsutil::join(p, root, index::archive_path(ix, e));
    return p;
}
