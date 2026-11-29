// What the Explorer's menus, context menu and keys do to rows: open,
// reveal, rename, color, presets, favorites, notes, copy, properties,
// extract and export, and the Tools menu's file-based commands.

import std;
import os;
import dictionary;
import gfx;
import core.platform;
import core.fsutil;
import core.rpf9.header;
import core.carve.kind;
import core.index.asset_category;
import core.world.ordinal;
import core.index.game_index;
import core.ttpf.texture;
import gui.game;
import gui.dialog;
import gui.app_hooks;
import gui.viewer.viewer;
import gui.stores.textmap;
import gui.stores.favorites;
import gui.stores.presets;
import gui.stores.hashnames;
import gui.stores.tagpack;
import gui.stores.settings_stores;
import gui.dialogs.common;
import gui.dialogs.favorite;
import gui.dialogs.tagpack;
import gui.dialogs.index_prompt;
import gui.explorer.tree;
import gui.explorer.textures;
import gui.explorer.rows;
import gui.explorer.state;
import gui.explorer.exporting;
namespace explorer;

// Who opened the favorite dialog.
let P_RENAME = 1;
let P_BATCH_RENAME = 2;
let P_FAVORITE = 3;
let P_NOTE = 4;

// What the open file or folder picker is for.
let PICK_NONE = 0;
let PICK_EXTRACT = 1;
let PICK_BATCH_EXPORT = 2;
let PICK_EXPORT_TEXTURES = 3;
let PICK_HASH_NAMES = 4;
let PICK_TAG_EXPORT = 5;
let PICK_TAG_IMPORT = 6;
let PICK_RAD_VIDEO = 7;

var pending: Row[>..];
var pending_node: i64 = -1;
var picking: i64 = 0;
var pick_rows: Row[>..];
let no_rows: Row[0] = [];
// Set when an action needs another mode: Reveal in Archive needs the
// Explorer (0), Open in World needs World (1); -1 for none. app.goose
// switches and clears it.
var want_mode: i64 = -1;

fn row_key_text(r: Row) -> u8[>..] {
    var k: u8[>..] = [];
    row_key(k, r);
    return k;
}

fn row_name_text(r: Row) -> u8[>..] {
    var n: u8[>..] = [];
    row_name(n, r);
    return n;
}


// Adds a file row to the viewer's list; false for folders and favorites
// that are not loaded.
fn add_viewer_item(x: Row) -> bool {
    if x.kind == RK_ENTRY { viewer::add_entry(x.ref); return true; }
    if x.kind != RK_TEXTURE { return false; }
    let s = store_of_texture(x.ref);
    if s < 0 { return false; }
    viewer::add_texture(store_path(tex_stores[s]), textures[x.ref]);
    return true;
}

// Open: a folder navigates; a file opens in the viewer, which steps through
// the other files of `list` (the C# siblings).
fn open_row_in(r: Row, list: const Row[:]) {
    if r.kind == RK_FOLDER { navigate(r.ref, true); return; }
    if r.kind == RK_FAVORITE {
        status("Load the index or open the matching game folder to preview this favorite.");
        return;
    }
    if r.kind == RK_ENTRY && entry(r.ref).kind == carve::Kind.Audio { hooks::stop_preview(); }
    viewer::begin_items();
    var at = -1;
    var n = 0;
    for x in list {
        if same_row(x, r) { at = n; }
        if add_viewer_item(x) { n++; }
    }
    if at < 0 {
        viewer::begin_items();
        add_viewer_item(r);
        at = 0;
    }
    viewer::show(at);
}

fn open_row(r: Row) { open_row_in(r, rows); }

// A double-click in the list or the gallery, opened once the loop drawing
// the rows is done: opening a folder replaces `rows` under that loop.
var open_after = Row { kind: -1, ref: -1 };

fn open_later(r: Row) { open_after = r; }

fn open_pending() {
    if open_after.kind < 0 { return; }
    let r = open_after;
    open_after = Row { kind: -1, ref: -1 };
    open_row(r);
}

fn open_current() {
    var r = Row { kind: -1, ref: -1 };
    if current_row(r) { open_row(r); }
}

// OpenByName (the --open argument): the first model of that name, else
// the first entry of that name, ignoring case.
fn open_by_name(name: const u8[:]) {
    var hit = -1;
    for e, i in game::ix.entries {
        if !stores::eq_ci(index::name(game::ix, e), name) { continue; }
        if index::is_model(e.category) { hit = i; break; }
        if hit < 0 { hit = i; }
    }
    if hit < 0 { status(str("'", name, "' is not in the index.")); return; }
    open_row(Row { kind: RK_ENTRY, ref: hit });
}

// PathOf: what Copy Path copies.
fn path_of(out: u8[>..]&, r: Row) {
    if r.kind == RK_ENTRY {
        let e = entry(r.ref);
        format(out, index::archive_path(game::ix, e), "@");
        hex_offset(out, e.offset);
        format(out, "/", index::display(game::ix, e));
        return;
    }
    if r.kind == RK_TEXTURE {
        let s = store_of_texture(r.ref);
        if s >= 0 { relative(out, store_path(tex_stores[s])); out.push('/'); }
        row_name(out, r);
        return;
    }
    if r.kind == RK_FOLDER { node_path(out, r.ref); return; }
    row_name(out, r);
}

fn copy_rows(paths: bool) {
    let sel = selected_rows();
    if sel.len == 0 { return; }
    var text: u8[>..] = [];
    for r, i in sel {
        if i > 0 { text.append(if platform::is_windows() { "\r\n" } else { "\n" }); }
        if paths { path_of(text, r); } else { row_name(text, r); }
    }
    gfx::set_clipboard(text);
}

// --- notes, labels, favorites ---

fn edit_note(node: i64) {
    if node < 0 { return; }
    pending_node = node;
    var path: u8[>..] = [];
    node_path(path, node);
    dialogs::open_note(P_NOTE, stores::note_of(path), node_name(nodes[node]));
}

fn set_node_note(node: i64, note: const u8[:]) {
    var path: u8[>..] = [];
    node_path(path, node);
    stores::set_note(path, note);
    let name = node_name(nodes[node]);
    let text: u8[>..] = if stores::is_blank(note) { str("Cleared note for ", name) } else { str("Saved note for ", name) };
    status(text);
}

// RenameSelectedAsync: several rows rename as a batch.
fn rename_selected(rows_in: const Row[:]) {
    if rows_in.len > 1 {
        pending.clear();
        pending.append(rows_in);
        var n: u8[>..] = [];
        index::format_n0(n, rows_in.len);
        dialogs::open_batch_rename(P_BATCH_RENAME, rows_in.len, n);
        return;
    }
    if rows_in.len == 1 { rename_row(rows_in[0]); }
}

fn rename_row(r: Row) {
    if r.kind == RK_FOLDER { edit_note(r.ref); return; }
    let key = row_key_text(r);
    if key.len == 0 { return; }
    let p, fav = stores::favorite(key);
    let current = if fav { stores::fav_field(p, stores::FAV_LABEL) } else { stores::label_of(key) };
    let name = row_name_text(r);
    let has_custom = !stores::is_blank(current) && current != name;
    pending.clear();
    pending.push(r);
    dialogs::open_rename(P_RENAME, current, name, has_custom);
}

// FavoriteRowAsync.
fn favorite_row(r: Row) {
    if r.kind == RK_FOLDER { edit_note(r.ref); return; }
    let key = row_key_text(r);
    if key.len == 0 { return; }
    let p, fav = stores::favorite(key);
    let name = row_name_text(r);
    let label = stores::label_of(key);
    let initial = if fav { stores::fav_field(p, stores::FAV_LABEL) } else if label.len > 0 { label } else { name[..] };
    pending.clear();
    pending.push(r);
    dialogs::open_favorite(P_FAVORITE, initial, name, fav);
}

fn set_favorite(r: Row, label: const u8[:]) {
    let key = row_key_text(r);
    if key.len == 0 { return; }
    let name = row_name_text(r);
    let final_label = if stores::is_blank(label) { name[..] } else { trim(label) };
    var kind: u8[>..] = [];
    row_type(kind, r);
    var loc: u8[>..] = [];
    row_location(loc, r);
    stores::set_favorite(key, final_label, name, kind, row_size(r), loc);
    status(str("Saved favorite: ", final_label));
}

fn remove_favorite(r: Row) {
    if r.kind == RK_FOLDER { return; }
    let key = row_key_text(r);
    let p, fav = stores::favorite(key);
    let shown = if fav { str(stores::fav_field(p, stores::FAV_LABEL)) } else { row_name_text(r) };
    if stores::remove_favorite(key) { status(str("Removed favorite: ", shown)); }
}

fn label_update(key: const u8[:], value: const u8[:]) -> stores::TagUpdate { stores::TagUpdate { key: str(key), value: str(value) } }

// SetCustomLabel: a label equal to the name clears it; a repeated label
// continues the "(n)" numbering.
fn set_custom_label(r: Row, label: const u8[:]) {
    let key = row_key_text(r);
    if key.len == 0 { return; }
    let name = row_name_text(r);
    var clean: u8[>..] = [];
    if !stores::is_blank(label) && trim(label) != name {
        clean.append(trim(label));
        let ex: const u8[:][1] = [key];
        let next = stores::next_number_for_base(clean, ex);
        if next > 1 { format(clean, " (", next, ")"); }
    }
    var updates: stores::TagUpdate[>..] = [];
    updates.push(label_update(key, clean));
    let none: stores::TagUpdate[>..] = [];
    stores::set_labels_and_colors(updates, none);
    let text: u8[>..] = if clean.len == 0 { str("Cleared custom name for ", name) } else { str("Renamed ", name, " -> ", clean) };
    status(text);
}

// BuildRenameUpdates: labels for rows in list order, numbered from where
// the base's numbering left off; folders get notes. Returns how many rows
// it covered and the first number.
fn rename_updates(rows_in: const Row[:], base: const u8[:], out: stores::TagUpdate[>..]&) -> i64, i64 {
    let clean = trim(base);
    var exclude: u8[>..] = [];
    var spans: i64[>..] = [];
    for r in rows_in {
        let at = exclude.len;
        row_key(exclude, r);
        spans.push(at);
        spans.push(exclude.len);
    }
    var keys: (const u8[:])[>..] = [];
    for k in rows_in.len { if spans[2 * k + 1] > spans[2 * k] { keys.push(exclude[spans[2 * k]..spans[2 * k + 1]]); } }
    let start = if clean.len == 0 { 1 } else { stores::next_number_for_base(clean, keys) };
    var count = 0;
    for r, k in rows_in {
        let num = start + count;
        var target: u8[>..] = [];
        if clean.len > 0 {
            if rows_in.len == 1 && num == 1 { target.append(clean); } else { format(target, clean, " (", num, ")"); }
        }
        let key = exclude[spans[2 * k]..spans[2 * k + 1]];
        if r.kind == RK_FOLDER {
            count++;
            stores::set_note(key, target);
            continue;
        }
        if key.len == 0 { continue; }
        count++;
        out.push(label_update(key, target));
    }
    return count, start;
}

fn batch_rename(rows_in: const Row[:], base: const u8[:]) {
    if rows_in.len == 0 { return; }
    var updates: stores::TagUpdate[>..] = [];
    let count, start = rename_updates(rows_in, base, updates);
    if count == 0 { return; }
    let none: stores::TagUpdate[>..] = [];
    stores::set_labels_and_colors(updates, none);
    let clean = trim(base);
    var s: u8[>..] = [];
    if clean.len == 0 { s.append("Cleared custom names for "); index::format_n0(s, count); s.append(" items."); }
    else if count == 1 && start == 1 { format(s, "Renamed -> ", clean); }
    else { s.append("Renamed "); index::format_n0(s, count); format(s, " items as '", clean, " (", start, "..", start + count - 1, ")'."); }
    status(s);
}

fn color_updates(rows_in: const Row[:], hex: const u8[:], out: stores::TagUpdate[>..]&) {
    for r in rows_in {
        let key = row_key_text(r);
        if key.len > 0 { out.push(label_update(key, hex)); }
    }
}

// BatchSetColor: an empty color clears it.
fn set_color(rows_in: const Row[:], hex: const u8[:]) {
    if rows_in.len == 0 { return; }
    var updates: stores::TagUpdate[>..] = [];
    color_updates(rows_in, trim(hex), updates);
    if updates.len == 0 { return; }
    let none: stores::TagUpdate[>..] = [];
    stores::set_labels_and_colors(none, updates);
    var s: u8[>..] = [];
    s.append(if trim(hex).len == 0 { "Cleared color on " } else { "Applied color to " });
    index::format_n0(s, updates.len);
    s.append(" item(s).");
    status(s);
}

fn apply_preset(rows_in: const Row[:], p: stores::Preset) {
    if rows_in.len == 0 {
        status(str("Select one or more items first to apply '", p.name, "'."));
        return;
    }
    var labels: stores::TagUpdate[>..] = [];
    var colors: stores::TagUpdate[>..] = [];
    if !stores::is_blank(p.rename) { rename_updates(rows_in, p.rename, labels); }
    if p.color == stores::CLEAR_COLOR_TOKEN { color_updates(rows_in, "", colors); }
    else if p.color.len > 0 { color_updates(rows_in, p.color, colors); }
    stores::set_labels_and_colors(labels, colors);
    status(str("Applied preset '", p.name, "' to ", rows_in.len, " item(s)."));
}

// The favorite dialog's answer, for whichever action opened it.
fn take_dialog_answers() {
    let a, got = dialogs::take_favorite(P_RENAME);
    if got && pending.len == 1 {
        if a == dialogs::FAV_SAVE { set_custom_label(pending[0], dialogs::fav_label); }
        else if a == dialogs::FAV_REMOVE { set_custom_label(pending[0], ""); }
    }
    let b, got_b = dialogs::take_favorite(P_BATCH_RENAME);
    if got_b {
        if b == dialogs::FAV_SAVE { batch_rename(pending, dialogs::fav_label); }
        else if b == dialogs::FAV_REMOVE { batch_rename(pending, ""); }
    }
    let f, got_f = dialogs::take_favorite(P_FAVORITE);
    if got_f && pending.len == 1 {
        if f == dialogs::FAV_SAVE { set_favorite(pending[0], dialogs::fav_label); }
        else if f == dialogs::FAV_REMOVE { remove_favorite(pending[0]); }
    }
    let n, got_n = dialogs::take_favorite(P_NOTE);
    if got_n && pending_node >= 0 && pending_node < nodes.len {
        if n == dialogs::FAV_SAVE { set_node_note(pending_node, dialogs::fav_label); }
        else if n == dialogs::FAV_REMOVE { set_node_note(pending_node, ""); }
    }
    let tp_done, tp_ok = dialogs::take_tag_pack();
    if tp_done && tp_ok {
        if dialogs::tp_import { import_tag_pack(); } else { export_tag_pack(); }
    }
}

// --- reveal ---

// RevealInArchiveAsync: the row's archive category (or archive, or texture
// store) in the tree, with the row selected in it.
fn reveal(r: Row) {
    if r.kind != RK_ENTRY && r.kind != RK_TEXTURE { return; }
    var target = -1;
    if r.kind == RK_ENTRY {
        let e = entry(r.ref);
        let path = index::archive_path(game::ix, e);
        let arc = find_node(FILES) { i => nodes[i].kind == NK_ARCHIVE && stores::eq_ci(node_rel(nodes[i]), path) };
        if arc >= 0 {
            target = arc;
            var c = nodes[arc].first_child;
            while c >= 0 {
                if nodes[c].kind == NK_ARCHIVE_CATEGORY && nodes[c].category == world::ord(e.category) { target = c; break; }
                c = nodes[c].next;
            }
        }
    } else {
        let s = store_of_texture(r.ref);
        if s >= 0 { target = tex_stores[s].node; }
    }
    if target < 0 { status("Could not locate this item in the archive tree."); return; }
    let key = row_key_text(r);
    want_mode = 0;
    navigate(target, true);
    for x, i in rows {
        if same_row(x, r) || row_key_text(x) == key {
            select_only(i);
            let n = nodes[target];
            let where = if n.kind == NK_ARCHIVE_CATEGORY { str(node_rel(nodes[n.parent])) } else { str(node_name(n)) };
            var s: u8[>..] = [];
            format(s, "Revealed in ", where, " (showing all ");
            index::format_n0(s, rows.len);
            s.append(" items).");
            status(s);
            return;
        }
    }
}

// --- properties ---

fn yes_no(b: bool) -> const u8[:] { if b { "True" } else { "False" } }

// ShowProperties: an archive's header, as text in the viewer.
fn show_properties(r: Row) {
    if r.kind != RK_FOLDER || nodes[r.ref].kind != NK_ARCHIVE { return; }
    let n = nodes[r.ref];
    var full: u8[>..] = [];
    fsutil::join(full, game::root, node_rel(n));
    var head: u8[>..] = [];
    let got = read_file(full, 0, rpf9::HEADER_SIZE, head);
    if got < rpf9::HEADER_SIZE {
        let text: u8[>..] = if got < 0 { str("Cannot read archive header: cannot open ", full) } else { str("Cannot read archive header: File too small to contain an RPF9 header.") };
        status(text);
        return;
    }
    let h, ok = rpf9::read_header(head);
    if !ok { status("Cannot read archive header: not an RPF9 archive."); return; }
    let info, has_info = platform::stat(full);
    var t: u8[>..] = [];
    format(t, "Archive        ", node_rel(n), "\n");
    t.append("Size           "); format_size(t, if has_info { info.size as u64 } else { 0 }); t.push('\n');
    t.append("Entries (TOC)  "); index::format_n0(t, h.count); t.push('\n');
    t.append("Indexed        "); if n.count >= 0 { index::format_n0(t, n.count); } else { t.append("not indexed"); } t.push('\n');
    format(t, "Shape          ", if rpf9::shape(h) == 2 { "hierarchical" } else { "flat" }, "\n");
    t.append("Key id         "); format_uint(t, h.key_id, 16, 8, '0'); t.push('\n');
    format(t, "TOC hash       ", rpf9::toc_hash_hex(h), "\n");
    t.append("TOC end        0x"); format_uint(t, h.toc_end, 16); t.push('\n');
    t.append("Names size     "); index::format_n0(t, h.names_size); t.push('\n');
    format(t, "Layout ok      ", yes_no(rpf9::constants_match(h)), "\n");
    t.append("TOC            encrypted");
    let rel = node_rel(n);
    var cut = rel.len;
    while cut > 0 && rel[cut - 1] != '/' { cut--; }
    hooks::show_text(rel[cut..], "Archive properties", t);
}

fn properties() {
    var r = Row { kind: -1, ref: -1 };
    if current_row(r) { show_properties(r); return; }
    if current >= 0 { show_properties(Row { kind: RK_FOLDER, ref: current }); }
}

// --- extract and export ---

fn export_item(r: Row, converted: bool) -> ExportItem {
    if r.kind == RK_TEXTURE {
        let t = textures[r.ref];
        let s = store_of_texture(r.ref);
        var name: u8[>..] = [];
        format_uint(name, t.hash, 16, 16, '0');
        if converted {
            let resolved = stores::hash_name(name);
            if resolved.len > 0 { name.clear(); name.append(resolved); }
        }
        return ExportItem { texture: true, model: false, kind: carve::Kind.Bin, hash: t.hash, entry: default<carve::Entry>(),
                            path: str(store_path(tex_stores[s])), name: copy(name), streams: [] };
    }
    let e = entry(r.ref);
    var full: u8[>..] = [];
    game::archive_file(e, full);
    var streams: carve::ZStream[>..] = [];
    streams.append(index::streams_of(game::ix, e));
    return ExportItem { texture: false, model: index::is_model(e.category), kind: e.kind, hash: 0, entry: index::to_carved(e),
                        path: copy(full), name: index::display(game::ix, e), streams: copy(streams) };
}

fn begin_pick(purpose: i64, rows_in: const Row[:], folder: bool, name: const u8[:], pattern: const u8[:], save: bool) {
    if picking != PICK_NONE { return; }
    pick_rows.clear();
    pick_rows.append(rows_in);
    let start = str(game::root);
    let opened = if folder { dialog::open_folder(start) } else if save { dialog::save_file(start, name, pattern) } else { dialog::open_file(start, name, pattern) };
    if opened { picking = purpose; }
}

fn files_only(rows_in: const Row[:]) -> Row[>..] {
    var out: Row[>..] = [];
    for r in rows_in { if r.kind == RK_ENTRY || r.kind == RK_TEXTURE { out.push(r); } }
    return out;
}

fn extract(rows_in: const Row[:]) {
    if exporting { return; }
    if rows_in.len == 0 { return; }
    if files_only(rows_in).len == 0 { status("Select one or more files to extract."); return; }
    begin_pick(PICK_EXTRACT, rows_in, true, "", "", false);
}

fn batch_export(rows_in: const Row[:]) {
    if exporting { return; }
    if files_only(rows_in).len == 0 { status("Select one or more files to export."); return; }
    begin_pick(PICK_BATCH_EXPORT, rows_in, true, "", "", false);
}

fn run_export(mode: i64, dir: const u8[:]) {
    let files = files_only(pick_rows);
    var items: ExportItem[>..] = [];
    for r in files { items.push(export_item(r, mode == EXPORT_CONVERTED)); }
    start_export(ExportJob { mode: mode, root: str(game::root), out_dir: str(dir), items: copy(items) });
}

fn export_all_textures() {
    if exporting { return; }
    begin_pick(PICK_EXPORT_TEXTURES, no_rows, true, "", "", false);
}

fn load_hash_names() { begin_pick(PICK_HASH_NAMES, no_rows, false, "", "txt;csv;list;json", false); }

fn locate_rad_video() { begin_pick(PICK_RAD_VIDEO, no_rows, false, "radvideo64.exe", "exe", false); }

// --- tag packs ---

var allowed_keys = dictionary<u64, bool> {};

// GetKeysForCategory, as hashes of the keys.
fn collect_allowed(category: const u8[:]) {
    allowed_keys.clear();
    if stores::eq_ci(category, stores::TEXTURES_CATEGORY_KEY) {
        for s in tex_stores {
            for t in store_textures(s) {
                var k: u8[>..] = [];
                stores::key_of_texture(k, store_path(s), t.hash, game::root);
                allowed_keys.insert(stores::fnv64(k), true);
            }
        }
        return;
    }
    if stores::eq_ci(category, stores::FOLDERS_CATEGORY_KEY) {
        for i in nodes.len {
            if nodes[i].kind == NK_SEARCH { continue; }
            var k: u8[>..] = [];
            node_path(k, i);
            allowed_keys.insert(stores::fnv64(k), true);
        }
        return;
    }
    let slot = stores::category_slot(category);
    for e in game::ix.entries {
        if world::ord(e.category) != slot { continue; }
        var k: u8[>..] = [];
        stores::key_of_entry(k, index::archive_path(game::ix, e), e.offset);
        allowed_keys.insert(stores::fnv64(k), true);
    }
}

fn export_tag_pack() {
    let cat = str(dialogs::category_key());
    let cat_label = str(dialogs::category_label());
    let all = cat.len == 0;
    if !all { collect_allowed(cat); }
    stores::build_pack(dialogs::tp_labels, dialogs::tp_colors, dialogs::tp_notes, dialogs::tp_presets,
                       if all { cat_label[0..0] } else { cat_label[..] }) { k => all || allowed_keys.contains(stores::fnv64(k)) };
    if stores::pack_total() == 0 { status("Nothing matching the selected options to export."); return; }
    var name: u8[>..] = [];
    name.append("crabforge-tags");
    if !all { name.push('-'); for c in cat { name.push(stores::ascii_lower(c)); } }
    name.append(".json");
    begin_pick(PICK_TAG_EXPORT, no_rows, false, name, "json", true);
}

fn import_tag_pack() {
    let c = stores::apply_pack(dialogs::tp_overwrite, dialogs::tp_labels, dialogs::tp_colors, dialogs::tp_notes, dialogs::tp_presets);
    status(str("Imported ", c.labels, " label(s), ", c.colors, " color(s), ", c.notes, " note(s), ", c.presets, " preset(s)."));
}

fn start_tag_import() { begin_pick(PICK_TAG_IMPORT, no_rows, false, "", "json", false); }

// Each frame: the picker's answer and the export worker's progress.
fn poll_actions() {
    take_dialog_answers();
    if exporting {
        var s: u8[>..] = [];
        poll_export(s);
        if s.len > 0 { status(s); }
    }
    if dialogs::ip_locate_requested { dialogs::ip_locate_requested = false; locate_rad_video(); }
    if picking == PICK_NONE { return; }
    var path: u8[>..] = [];
    let r = dialog::poll(path);
    if r == 0 { return; }
    let purpose = picking;
    picking = PICK_NONE;
    if r < 0 { return; }
    match purpose {
        PICK_EXTRACT => run_export(EXPORT_RAW, path),
        PICK_BATCH_EXPORT => run_export(EXPORT_CONVERTED, path),
        PICK_EXPORT_TEXTURES => start_export(ExportJob { mode: EXPORT_ALL_TEXTURES, root: str(game::root), out_dir: copy(path), items: [] }),
        PICK_HASH_NAMES => {
            let added, total, ok = stores::import_hash_names(path);
            if !ok { status(str("Failed to load hash names: cannot read ", file_name(path))); }
            else {
                var s: u8[>..] = [];
                s.append("Loaded ");
                index::format_n0(s, added);
                format(s, " hash name(s) from ", file_name(path), " (");
                index::format_n0(s, total);
                s.append(" total).");
                status(s);
            }
        },
        PICK_TAG_EXPORT => {
            if stores::save_pack(path) {
                status(str("Exported ", stores::pack_labels.count, " label(s), ", stores::pack_colors.count, " color(s), ",
                           stores::pack_notes.count, " note(s), ", stores::pack_presets.len, " preset(s)."));
            } else {
                status(str("Export failed: cannot write ", path));
            }
        },
        PICK_TAG_IMPORT => {
            if !stores::load_pack(path) { status("Selected file is not a valid CrabForge tag pack."); }
            else { dialogs::open_tag_import(file_name(path)); }
        },
        PICK_RAD_VIDEO => dialogs::rad_video_located(path),
        _ => {},
    }
}
