// The Explorer's tree (MainViewModel's Roots and TreeNode): Categories,
// then Files, the game folder's directories holding its .rpf archives and
// .ttpf texture stores, each archive split by category once indexed.
//
// Nodes live in one array, children before nothing in particular but
// always after their parent, linked as first child / next sibling; the
// rows the tree shows are flattened from it whenever it changes.

import std;
import dictionary;
import core.fsutil;
import core.platform;
import core.world.ordinal;
import core.index.asset_category;
import core.index.game_index;
import gui.game;
import gui.icons;
import gui.stores.textmap;
import gui.stores.favorites;
import gui.stores.settings_stores;
namespace explorer;

let NK_CATEGORIES_ROOT = 0;
let NK_CATEGORY = 1;
let NK_ARCHIVES_ROOT = 2;
let NK_DIRECTORY = 3;
let NK_ARCHIVE = 4;
let NK_ARCHIVE_CATEGORY = 5;
let NK_TEXTURE_STORE = 6;
let NK_SEARCH = 7;

let CATEGORY_COUNT = 19;

struct Node {
    kind: i64,
    name_at: i64,
    name_len: i64,
    parent: i64 = -1,
    first_child: i64 = -1,
    next: i64 = -1,
    depth: i64 = 0,
    category: i64 = -1,       // world::ord of an index::Category
    path_at: i64 = 0,         // an archive's or store's path below the game root ('/')
    path_len: i64 = 0,
    ix_archive: i64 = -1,     // the archive's row in game::ix.archives
    store: i64 = -1,          // row of tex_stores
    file_size: u64 = 0,
    count: i64 = -1,
    expanded: bool = false,
    visible: bool = true,
}

var nodes: Node[>..];
var node_text: u8[>..];
// The visible rows of the tree, top to bottom.
var flat: i64[>..];
var tree_dirty = true;
var tree_filter: u8[..256];
var tree_selected: i64 = -1;
// Directories by their path below the root, lower-cased.
var dir_nodes = dictionary<u64, i64> {};

let CATEGORIES = 0;
let FILES = 1;

fn node_name(n: Node) -> const u8[:] { node_text[n.name_at..n.name_at + n.name_len] }
fn node_rel(n: Node) -> const u8[:] { node_text[n.path_at..n.path_at + n.path_len] }

fn add_text(s: const u8[:]) -> i64 {
    let at = node_text.len;
    node_text.append(s);
    return at;
}

fn new_node(kind: i64, name: const u8[:], parent: i64) -> i64 {
    let at = add_text(name);
    let depth = if parent >= 0 { nodes[parent].depth + 1 } else { 0 };
    nodes.push(Node { kind: kind, name_at: at, name_len: name.len, parent: parent, depth: depth });
    return nodes.len - 1;
}

fn append_child(parent: i64, child: i64) {
    var c = nodes[parent].first_child;
    if c < 0 { nodes[parent].first_child = child; return; }
    while nodes[c].next >= 0 { c = nodes[c].next; }
    nodes[c].next = child;
}

fn clear_children(parent: i64) { nodes[parent].first_child = -1; }

fn has_children(i: i64) -> bool { nodes[i].first_child >= 0 }

// Node.Path: the names from the root down, joined by '\'.
fn node_path(out: u8[>..]&, i: i64) {
    var chain: i64[>..] = [];
    var p = i;
    while p >= 0 { chain.push(p); p = nodes[p].parent; }
    var k = chain.len - 1;
    while k >= 0 {
        out.append(node_name(nodes[chain[k]]));
        if k > 0 { out.push('\\'); }
        k--;
    }
}

fn node_glyph(kind: i64) -> const u8[:] {
    match kind {
        NK_CATEGORIES_ROOT => icons::LAYERS,
        NK_ARCHIVES_ROOT => icons::FOLDER_OPEN,
        NK_TEXTURE_STORE => icons::IMAGE,
        NK_SEARCH => icons::SEARCH,
        NK_ARCHIVE => icons::ARCHIVE,
        _ => icons::FOLDER,
    }
}

// The folder's note when tags show names and folders are enabled; empty otherwise.
fn node_note(i: i64) -> const u8[:] {
    if !stores::show_custom_names || !stores::category_enabled(stores::FOLDERS_CATEGORY_KEY) { return node_text[0..0]; }
    var path: u8[>..] = [];
    node_path(path, i);
    return stores::note_of(path);
}

// TreeNode.Label: "Name  (count)" and the note.
fn node_label(out: u8[>..]&, i: i64) {
    let n = nodes[i];
    out.append(node_name(n));
    if n.count >= 0 { out.append("  ("); index::format_n0(out, n.count); out.push(')'); }
    let note = node_note(i);
    if !stores::is_blank(note) { format(out, "  \xc2\xb7  ", note); }
}

fn lower_key(s: const u8[:]) -> u64 {
    var h: u64 = 14695981039346656037;
    for c in s { h ^= stores::ascii_lower(c); h *= 1099511628211; }
    return h;
}

// DirectoryNode: the directory `rel` below the root, made with its parents;
// directories sit before files, sorted by name ignoring case.
recursive fn directory_node(rel: const u8[:]) -> i64 {
    if rel.len == 0 { return FILES; }
    let key = lower_key(rel);
    let found = dir_nodes.get(key);
    if found { return found; }
    var slash = -1;
    for c, i in rel { if c == '/' { slash = i; } }
    let parent = directory_node(rel[..max(slash, 0)]);
    let name = rel[slash + 1..];
    let node = new_node(NK_DIRECTORY, name, parent);
    var prev = -1;
    var c = nodes[parent].first_child;
    while c >= 0 && nodes[c].kind == NK_DIRECTORY && stores::compare_ci(node_name(nodes[c]), name) < 0 {
        prev = c;
        c = nodes[c].next;
    }
    nodes[node].next = c;
    if prev < 0 { nodes[parent].first_child = node; } else { nodes[prev].next = node; }
    dir_nodes.insert(key, node);
    return node;
}

fn relative(out: u8[>..]&, path: const u8[:]) {
    var rest = path;
    let root = game::root;
    if starts_with(path, root) {
        rest = path[root.len..];
        if rest.len > 0 && (rest[0] == '/' || rest[0] == '\\') { rest = rest[1..]; }
    }
    for c in rest { out.push(if c == '\\' { '/' } else { c }); }
}

// A file node (an archive or a store) for `path`, placed in its directory.
fn add_file_node(kind: i64, path: const u8[:]) -> i64 {
    var rel: u8[>..] = [];
    relative(rel, path);
    var slash = -1;
    for c, i in rel { if c == '/' { slash = i; } }
    let parent = directory_node(rel[..max(slash, 0)]);
    let node = new_node(kind, rel[slash + 1..], parent);
    nodes[node].path_at = add_text(rel);
    nodes[node].path_len = rel.len;
    let info, ok = platform::stat(path);
    if ok { nodes[node].file_size = info.size as u64; }
    append_child(parent, node);
    return node;
}

// InitializeCoreAsync's tree part: the roots and the archives on disk.
fn build_tree() {
    nodes.clear();
    node_text.clear();
    dir_nodes.clear();
    new_node(NK_CATEGORIES_ROOT, "Categories", -1);
    new_node(NK_ARCHIVES_ROOT, "Files", -1);
    tree_selected = -1;
    if game::root.len == 0 || !is_dir(game::root) { tree_dirty = true; return; }
    var listing: u8[>..] = [];
    fsutil::find_files(game::root, ".rpf", listing);
    let files = split(listing, '\n');
    var order: i64[>..] = [];
    for f, i in files { if f.len > 0 { order.push(i); } }
    stable_sort(order) { a, b => stores::compare_ci(files[a], files[b]) < 0 };
    var archives = 0;
    for i in order { add_file_node(NK_ARCHIVE, files[i]); archives++; }
    nodes[FILES].count = archives;
    nodes[FILES].expanded = true;
    tree_dirty = true;
}

fn archive_count() -> i64 { max(nodes[FILES].count, 0) }

// Entries grouped by category, and by archive then category, in index order.
var cat_rows: i64[>..];
var cat_start: i64[20] = [0; 20];
var arc_rows: i64[>..];
var arc_start: i64[>..];

fn group_entries() {
    cat_rows.clear();
    arc_rows.clear();
    arc_start.clear();
    var counts: i64[20] = [0; 20];
    for e in game::ix.entries { counts[world::ord(e.category)] += 1; }
    var at = 0;
    for c in 19 { cat_start[c] = at; at += counts[c]; }
    cat_start[19] = at;
    var fill: i64[20] = [0; 20];
    for c in 20 { fill[c] = cat_start[c]; }
    cat_rows.resize(game::ix.entries.len, 0);
    for e, i in game::ix.entries { let c = world::ord(e.category); cat_rows[fill[c]] = i; fill[c] += 1; }

    let buckets = game::ix.archives.len * CATEGORY_COUNT;
    arc_start.resize(buckets + 1, 0);
    for e in game::ix.entries { arc_start[e.archive as i64 * CATEGORY_COUNT + world::ord(e.category) + 1] += 1; }
    for b in 1..buckets + 1 { arc_start[b] += arc_start[b - 1]; }
    var next: i64[>..] = [];
    next.append(arc_start[..buckets]);
    arc_rows.resize(game::ix.entries.len, 0);
    for e, i in game::ix.entries {
        let b = e.archive as i64 * CATEGORY_COUNT + world::ord(e.category);
        arc_rows[next[b]] = i;
        next[b] += 1;
    }
}

fn category_of(c: i64) -> index::Category {
    let cat, ok = world::from_ord<index::Category>(c as u8);
    return cat;
}

// SetIndexAsync's tree part: categories, and each archive's categories.
fn apply_index() {
    group_entries();
    clear_children(CATEGORIES);
    for c in CATEGORY_COUNT {
        let n = cat_start[c + 1] - cat_start[c];
        if n == 0 { continue; }
        let node = new_node(NK_CATEGORY, index::label(category_of(c)), CATEGORIES);
        nodes[node].category = c;
        nodes[node].count = n;
        append_child(CATEGORIES, node);
    }
    nodes[CATEGORIES].count = if game::ix.entries.len > 0 { game::ix.entries.len } else { -1 };
    nodes[CATEGORIES].expanded = game::ix.entries.len > 0;

    var by_path = dictionary<u64, i64> {};
    for a, i in game::ix.archives { by_path.insert(lower_key(game::ix.names[(a.path_at as i64)..a.path_at as i64 + a.path_len]), i); }
    let total = nodes.len;
    for i in total {
        if nodes[i].kind != NK_ARCHIVE { continue; }
        clear_children(i);
        nodes[i].count = -1;
        let row = by_path.get(lower_key(node_rel(nodes[i])));
        nodes[i].ix_archive = if row { row } else { -1 };
        let a = nodes[i].ix_archive;
        if a < 0 { continue; }
        var sum = 0;
        for c in CATEGORY_COUNT {
            let b = a * CATEGORY_COUNT + c;
            let n = arc_start[b + 1] - arc_start[b];
            if n == 0 { continue; }
            let node = new_node(NK_ARCHIVE_CATEGORY, index::label(category_of(c)), i);
            nodes[node].category = c;
            nodes[node].ix_archive = a;
            nodes[node].count = n;
            append_child(i, node);
            sum += n;
        }
        if sum > 0 { nodes[i].count = sum; }
    }
    apply_tree_filter();
}

// The index entries a node lists (EntriesOf).
fn entries_of(i: i64) -> const i64[:] {
    let n = nodes[i];
    if n.kind == NK_CATEGORY && n.category >= 0 && cat_start[19] == game::ix.entries.len {
        return cat_rows[cat_start[n.category]..cat_start[n.category + 1]];
    }
    if n.kind == NK_ARCHIVE_CATEGORY && n.ix_archive >= 0 && n.category >= 0 {
        let b = n.ix_archive * CATEGORY_COUNT + n.category;
        if b + 1 < arc_start.len { return arc_rows[arc_start[b]..arc_start[b + 1]]; }
    }
    return cat_rows[0..0];
}

// OnTreeFilterChanged: a node shows when its name or note matches or a
// descendant does; matches open their ancestors. Parents come before their
// children in `nodes`, so one pass from the end sees every child first.
fn apply_tree_filter() {
    let q = trim(tree_filter);
    var child_match: bool[>..] = [];
    child_match.resize(nodes.len, false);
    var i = nodes.len - 1;
    while i >= 0 {
        if nodes[i].kind == NK_SEARCH { i--; continue; }
        if q.len == 0 {
            nodes[i].visible = true;
        } else {
            let self_match = stores::contains_ci(node_name(nodes[i]), q) || stores::contains_ci(node_note(i), q);
            nodes[i].visible = nodes[i].parent < 0 || self_match || child_match[i];
            if child_match[i] && has_children(i) { nodes[i].expanded = true; }
            let p = nodes[i].parent;
            if p >= 0 && (self_match || child_match[i]) { child_match[p] = true; }
        }
        i--;
    }
    tree_dirty = true;
}

fn set_all_expanded(on: bool) {
    for &n, i in nodes { if n.first_child >= 0 { n.expanded = on; } }
    tree_dirty = true;
}

fn expand_ancestors(i: i64) {
    var p = nodes[i].parent;
    while p >= 0 { nodes[p].expanded = true; p = nodes[p].parent; }
    tree_dirty = true;
}

fn flatten() {
    flat.clear();
    var stack: i64[>..<] = [];
    stack.push(FILES);
    stack.push(CATEGORIES);
    while stack.len > 0 {
        let i = stack.pop();
        if !nodes[i].visible { continue; }
        flat.push(i);
        if !nodes[i].expanded { continue; }
        var kids: i64[>..] = [];
        var c = nodes[i].first_child;
        while c >= 0 { kids.push(c); c = nodes[c].next; }
        var k = kids.len - 1;
        while k >= 0 { stack.push(kids[k]); k--; }
    }
    tree_dirty = false;
}

// First node (pre-order from `from`) that `F` accepts, or -1.
fn find_node<F>(from: i64) -> i64 {
    var stack: i64[>..<] = [];
    stack.push(from);
    while stack.len > 0 {
        let i = stack.pop();
        if F(i) { return i; }
        var c = nodes[i].first_child;
        while c >= 0 { stack.push(c); c = nodes[c].next; }
    }
    return -1;
}
