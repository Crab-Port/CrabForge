// The viewer (ViewerWindow and PreviewViewModel): one item of the current
// folder in full, with < and > through the folder. gfx has one OS window,
// so it is a large Nuklear window over the main one, drawn by draw() after
// the main window each frame.
//
// The Explorer hands over the folder's items (begin_items, add_entry,
// add_texture, show) or a single entry (open). What an item holds is read
// and decoded by loader.goose's worker; the views are view_*.goose.

import std;
import math;
import os;
import dictionary;
import gfx;
import ui;
import audio;
import core.platform;
import core.netfmt;
import core.carve.carver;
import core.index.game_index;
import core.index.asset_category;
import core.index.model_lookup;
import core.ttpf.texture;
import core.shaders.ps09;
import gui.theme;
import gui.icons;
import gui.game;
import gui.dialog;
import gui.gate;
import gui.dialogs.common;
import gui.dialogs.favorite;
import gui.stores.favorites;
import gui.stores.settings_stores;
import gui.audio.player;
import gui.audio.waveform;
import gui.audio.rows;
import gui.render.gpu;
import gui.render.view;
import gui.render.pointer;
import gui.render.camera;
import gui.render.overlay;
import gui.explorer.rows;
import gui.viewer.logic;
import gui.viewer.loader;
import gui.viewer.view_text;
import gui.viewer.view_image;
import gui.viewer.view_audio;
import gui.viewer.view_shader;
import gui.viewer.view_video;
import gui.viewer.exporting;
import gui.viewer.tools;
import gui.viewer.thumbs;
import gui.viewer.video_pane;
namespace viewer;

let ITEM_ENTRY = 1;
let ITEM_TEXTURE = 2;
let ITEM_TEXT = 3;

// One thing the viewer can show: a row of game::ix.entries (ITEM_ENTRY); a
// texture of the TTPF store whose path is item_text[path_at..][..path_len]
// (ITEM_TEXTURE); or show_text's text, called item_text[path_at..]
// [..path_len] (ITEM_TEXT).
struct Item { kind: i64, row: i64, path_at: i64, path_len: i64, tex: ttpf::TtpfTexture }

var items: Item[>..];
var item_text: u8[>..];
var given_info: u8[>..];            // what show_text was given
var given_text: u8[>..];
var current: i64 = 0;
var shown = false;
// Set when the window was closed with its X, so it is shown again on the next open.
var was_closed = false;

var gen: i64 = 0;
var mode = MODE_NONE;
var info: u8[>..];
var status: u8[>..];
var title: u8[>..];
var body: u8[>..];                  // text, hex dump, video metadata or placement listing
var data: u8[>..];                  // the entry's bytes, for export and later views
var is_placement = false;
var text_view = TextView { id: "viewer-text" };
var has_texture = false;            // a decoded texture (C# _texture), exported as PNG

struct DictTexture { name: u8[..128], width: u32, height: u32, format: u8[..32] }
var dict: DictTexture[>..];
var dict_selected: i64 = -1;
var dict_scroll_to = -1;

// MeshLayerItem: `textured` as loaded (its subtitle), `textured_now` after
// the texture slot chosen; `slot` is -1 for the mesh's own texture, k for
// texture slot k, `slots` for none.
struct MeshLayer { triangles: i64, vertices: i64, shader: u32, slots: i64, textured: bool, textured_now: bool,
                   visible: bool, slot: i64 }
var layers: MeshLayer[>..];
var textured_only = false;
var mesh_panel = false;
var model_view_gen: i64 = 0;
var model_worker_started = false;

struct Worker { gen: i64, id: i64 }
var workers: Worker[>..];

var lookup = index::ModelLookup {};
var lookup_generation: i64 = -1;

let WIN = "viewer";
let TOOLBAR_H: f32 = 30.0;
let BOTTOM_H: f32 = 24.0;
let FAV_PURPOSE: i64 = 7701;
let RENAME_PURPOSE: i64 = 7702;

fn is_open() -> bool { shown }

fn item_path(it: Item) -> const u8[:] { item_text[it.path_at..it.path_at + it.path_len] }

fn begin_items() {
    items.clear();
    item_text.clear();
}

fn add_entry(row: i64) {
    guard row >= 0 && row < game::ix.entries.len else { return; }
    items.push(Item { kind: ITEM_ENTRY, row: row, path_at: 0, path_len: 0, tex: default<ttpf::TtpfTexture>() });
}

// A texture of the store at `store_path`, found there again by its hash.
fn add_texture(store_path: const u8[:], t: ttpf::TtpfTexture) {
    let at = item_text.len;
    item_text.append(store_path);
    items.push(Item { kind: ITEM_TEXTURE, row: -1, path_at: at, path_len: store_path.len, tex: t });
}

// Opens the window on item `i` of the list begun with begin_items.
fn show(i: i64) {
    guard i >= 0 && i < items.len else { return; }
    shown = true;
    current = i;
    reset_for_item();
    start_load();
}

// The viewer on one entry, with nothing to step to.
fn open(row: i64) {
    begin_items();
    add_entry(row);
    show(0);
}

// PreviewViewModel.ShowText: the window on a text of the caller's, titled
// `title` with `info` in the bottom bar (Properties: the archive's name and
// "Archive properties").
fn show_text(title: const u8[:], info_line: const u8[:], text: const u8[:]) {
    begin_items();
    item_text.append(title);
    items.push(Item { kind: ITEM_TEXT, row: -1, path_at: 0, path_len: title.len, tex: default<ttpf::TtpfTexture>() });
    given_info.clear();
    given_info.append(info_line);
    given_text.clear();
    given_text.append(text);
    show(0);
}

fn close_viewer(ctx: ui::Context) {
    shown = false;
    gen++;
    stop_viewer_audio();
    cleanup_video();
    ui::window_close(ctx, WIN);
    was_closed = true;
}

fn item() -> Item { items[current] }
fn is_entry() -> bool { items.len > 0 && item().kind == ITEM_ENTRY }
fn entry() -> index::Entry { game::ix.entries[item().row] }

// IndexEntry.Name, as export names use it.
fn entry_name(out: u8[>..]&) { out.append(index::name(game::ix, entry())); }

// RowItem.Name: the entry's display name, or a texture's hash.
fn item_name(out: u8[>..]&) {
    let it = item();
    if it.kind == ITEM_ENTRY { out.append(index::display(game::ix, entry())); }
    else if it.kind == ITEM_TEXT { out.append(item_path(it)); }
    else { out.append(ttpf::hash_hex(it.tex)); }
}

fn favorite_key(out: u8[>..]&) {
    let it = item();
    if it.kind == ITEM_ENTRY {
        let e = entry();
        stores::key_of_entry(out, index::archive_path(game::ix, e), e.offset);
    } else if it.kind == ITEM_TEXTURE {
        stores::key_of_texture(out, item_path(it), it.tex.hash, game::root);
    }
}

fn can_favorite() -> bool { items.len > 0 && item().kind != ITEM_TEXT }

// UpdateFavoriteState: the title, with a favorite's or custom label.
fn refresh_title() {
    title.clear();
    var name: u8[>..] = [];
    item_name(name);
    var key: u8[>..] = [];
    favorite_key(key);
    let p, fav = stores::favorite(key);
    let label = if fav { stores::fav_field(p, stores::FAV_LABEL) } else { stores::label_of(key) };
    if label.len > 0 && label != name { format(title, label, " [", name, "]"); } else { title.append(name); }
}

fn favorite_label(out: u8[>..]&) {
    var key: u8[>..] = [];
    favorite_key(key);
    let p, fav = stores::favorite(key);
    out.append(if fav { stores::fav_field(p, stores::FAV_LABEL) } else { stores::label_of(key) });
}

fn is_favorite() -> bool {
    var key: u8[>..] = [];
    favorite_key(key);
    return stores::is_favorite(key);
}

// NavigateBy's reset of everything the last item left.
fn reset_for_item() {
    gen++;
    stop_viewer_audio();
    cleanup_video();
    clear_tracks();
    clear_picture();
    reset_channels();
    reset_zoom();
    clear_shaders();
    data.clear();
    body.clear();
    reset_text(text_view);
    dict.clear();
    dict_selected = -1;
    layers.clear();
    textured_only = false;
    has_texture = false;
    is_placement = false;
    status.clear();
    info.clear();
    info.append("Loading...");
    mode = MODE_NONE;
    refresh_title();
}

fn navigate_by(delta: i64) {
    guard items.len > 1 else { return; }
    let next = current + delta;
    guard next >= 0 && next < items.len else { return; }
    current = next;
    reset_for_item();
    start_load();
}

// Model jobs go to the one worker with the texture catalog, the rest to a
// worker of their own.
fn spawn_job(job: LoadJob) {
    if is_model_job(job) {
        if !model_worker_started {
            thread_spawn(model_worker);
            model_worker_started = true;
        }
        qput(copy(job));
        return;
    }
    let id = thread_spawn(load_worker, copy(job));
    workers.push(Worker { gen: job.gen, id: id });
}

// A job for the current entry, carrying the mesh panel's state for a model.
fn entry_job(kind: i64, pick: i64, out: const u8[:]) -> LoadJob {
    let e = entry();
    var path: u8[>..] = [];
    game::archive_file(e, path);
    var job_entry = e;
    job_entry.first_stream = 0;
    var show: u8[>..] = [];
    var slots: i64[>..] = [];
    for l in layers {
        show.push(if l.visible { 1 } else { 0 });
        slots.push(if l.slot >= 0 { l.slot } else { -1 });
    }
    return LoadJob { gen: gen, job: kind, path: path, out: out, entry: job_entry,
                     streams: index::streams_of(game::ix, e), pick: pick, hash: 0, root: copy(game::root),
                     index_generation: game::generation, show: copy(show), slots: copy(slots), textured_only: textured_only };
}

fn start_load() {
    let it = item();
    if it.kind == ITEM_TEXT {
        body.append(given_text);
        info.clear();
        info.append(given_info);
        mode = MODE_TEXT;
        return;
    }
    if it.kind == ITEM_TEXTURE {
        spawn_job(LoadJob { gen: gen, job: JOB_TTPF, path: item_path(it), out: [], entry: index::Entry { .. },
                            streams: [], pick: 0, hash: it.tex.hash, root: [], index_generation: 0, show: [], slots: [],
                            textured_only: false });
        return;
    }
    let e = entry();
    if index::is_model(e.category) {
        // NavigateBy cleared Meshes: the last model is not shown while this one loads.
        render::clear_view(render::VIEW_MODEL);
        model_view_gen = render::begin_generation(render::VIEW_MODEL);
    }
    spawn_job(entry_job(JOB_ENTRY, model_view_gen, ""));
}

fn show_dict_texture(i: i64) {
    guard i >= 0 && i < dict.len && is_entry() else { return; }
    dict_selected = i;
    info.clear();
    format(info, dict.len, " textures    ", dict[i].name, "    decoding...");
    spawn_job(entry_job(JOB_DICT, i, ""));
}

// A worker posts its Loaded last; the rest of a load is in by then.
fn reap(g: i64) {
    for w, i in workers {
        if w.gen == g {
            thread_wait(w.id);
            remove_at(workers, i);
            return;
        }
    }
}

fn ensure_lookup() {
    if lookup_generation == game::generation { return; }
    index::build_model_lookup(lookup, game::ix);
    lookup_generation = game::generation;
}

fn hash8(out: u8[>..]&, h: u32) { out.append("0x"); format_uint(out, h, 16, 8, '0'); }

fn pad_right(out: u8[>..]&, s: const u8[:], n: i64) { out.append(s); for i in max(0, n - s.len) { out.push(' '); } }

// "{v,width:F<decimals>}": right-aligned in `width`.
fn fixed(out: u8[>..]&, v: f32, width: i64, decimals: i64) {
    var s: u8[>..] = [];
    netfmt::fixed(s, v, decimals);
    for i in max(0, width - s.len) { out.push(' '); }
    out.append(s);
}

// DescribePlacement: the summary and the entity table, names from the index.
fn describe_placement(p: const LoadedPlacement&) {
    ensure_lookup();
    var resolved = 0;
    for e in p.entities { if lookup.models.contains(e.archetype) { resolved++; } }
    var summary: u8[>..] = [];
    let interior = p.rooms.len > 0;
    summary.append(if interior { "Interior    " } else { "Map placement    " });
    index::format_n0(summary, p.entities.len);
    summary.append(" objects (");
    index::format_n0(summary, resolved);
    summary.append(" with a known model)");
    if interior { format(summary, "    ", p.rooms.len, " rooms    ", p.portals, " portals    ", p.sets.len, " entity sets"); }
    body.clear();
    format_replaced(body, summary, "    ", "\n");
    body.append("\n\n");
    if interior {
        body.append("Rooms:        ");
        for r, i in p.rooms { if i > 0 { body.append("  "); } hash8(body, r); }
        body.append("\nEntity sets:  ");
        for s, i in p.sets { if i > 0 { body.append("  "); } hash8(body, s); }
        body.append("\n\n");
    }
    body.append("    #  ");
    pad_right(body, "Model", 48);
    body.push(' ');
    pad_right(body, "Position (x, y, z)", 30);
    body.push(' ');
    pad_right(body, "Rotation (x, y, z, w)", 30);
    body.append(" Scale\n");
    var name: u8[>..] = [];
    for e, i in p.entities {
        var num: u8[>..] = [];
        format(num, i);
        for k in max(0, 5 - num.len) { body.push(' '); }
        body.append(num);
        body.append("  ");
        name.clear();
        let m = lookup.models.get(e.archetype);
        if m { index::model_ref_name(name, game::ix, m); } else { hash8(name, e.archetype); }
        pad_right(body, name, 48);
        body.push(' ');
        fixed(body, e.position.x, 9, 2);
        body.push(' ');
        fixed(body, e.position.y, 9, 2);
        body.push(' ');
        fixed(body, e.position.z, 9, 2);
        body.append("   ");
        fixed(body, e.rotation.x, 6, 2);
        body.push(' ');
        fixed(body, e.rotation.y, 6, 2);
        body.push(' ');
        fixed(body, e.rotation.z, 6, 2);
        body.push(' ');
        fixed(body, e.rotation.w, 6, 2);
        body.append("   ");
        netfmt::fixed(body, e.scale_xy, 2);
        body.push('/');
        netfmt::fixed(body, e.scale_z, 2);
        body.push('\n');
    }
    reset_text(text_view);
    is_placement = true;
    mode = MODE_TEXT;
    info.clear();
    info.append(summary);
}

// ApplyMeshFilter's info line.
fn mesh_info() {
    var visible = 0;
    var verts = 0;
    var tris = 0;
    var textured = 0;
    for l in layers {
        if !l.visible || (textured_only && !l.textured_now) { continue; }
        visible++;
        verts += l.vertices;
        tris += l.triangles;
        if l.textured_now { textured++; }
    }
    info.clear();
    format(info, index::label(entry().category), "    ");
    if visible == layers.len { format(info, visible); } else { format(info, visible, "/", layers.len); }
    format(info, " meshes (", textured, " textured)    ");
    index::format_n0(info, verts);
    info.append(" vertices    ");
    index::format_n0(info, tris);
    info.append(" triangles");
}

// ApplyMeshFilter: the model worker re-reads the meshes and sends the 3D
// view those the panel shows, textured as chosen.
fn apply_mesh_filter() {
    mesh_info();
    guard is_entry() else { return; }
    model_view_gen = render::begin_generation(render::VIEW_MODEL);
    spawn_job(entry_job(JOB_MESHES, model_view_gen, ""));
}

// CycleMeshTextureAsync: Default, each texture slot, None, Default again.
fn cycle_slot(l: MeshLayer&) {
    let current = l.slot;
    l.slot = if l.slots == 0 { if current == -1 { 0 } else { -1 } } else if current >= l.slots { -1 } else { current + 1 };
    apply_mesh_filter();
}

fn slot_text(out: u8[>..]&, l: MeshLayer) {
    if l.slot == -1 { out.append("Default"); return; }
    if l.slot >= l.slots { out.append("None"); return; }
    format(out, "#", l.slot + 1, "/", l.slots);
}

fn take_loaded(l: const Loaded&) {
    if l.job == JOB_GLB || l.job == JOB_MESHES {
        if l.text.len > 0 { status.clear(); status.append(l.text); }
        return;
    }
    if l.job == JOB_DICT {
        if l.width > 0 {
            set_picture(l.rgba, l.width, l.height);
            has_texture = true;
        } else {
            clear_picture();
            has_texture = false;
        }
        reset_zoom();
        info.clear();
        info.append(l.info);
        if mode == MODE_NONE { mode = MODE_IMAGE; }
        return;
    }
    info.clear();
    info.append(l.info);
    match l.mode {
        MODE_IMAGE => {
            set_picture(l.rgba, l.width, l.height);
            has_texture = l.job == JOB_TTPF;
            data.clear();
            data.append(l.data);
            reset_zoom();
        },
        MODE_TEXT => {
            body.clear();
            body.append(l.text);
            data.clear();
            data.append(l.data);
            reset_text(text_view);
        },
        MODE_VIDEO => {
            body.clear();
            body.append(l.text);
            data.clear();
            data.append(l.data);
            reset_text(text_view);
            video_loaded();
        },
        MODE_SHADER => {
            data.clear();
            data.append(l.data);
            if !open_shaders(data, info) {
                // Not a cache after all: the hex dump, as the C# fell through to.
                body.clear();
                hex_dump(data, body);
                info.clear();
                info.append("Binary Hex Dump (first ");
                index::format_n0(info, min(data.len, HEX_BYTES));
                info.append(" of ");
                index::format_n0(info, data.len);
                info.append(" bytes)");
                reset_text(text_view);
                mode = MODE_TEXT;
                return;
            }
        },
        MODE_MODEL => {
            mesh_info();
        },
        _ => {},
    }
    mode = l.mode;
}

// Once a frame: what the workers sent for the current load.
fn poll_loads() {
    loop {
        let t, got = qpoll<LoadedTrack>();
        if !got { break; }
        if t.gen == gen { add_track(copy(t)); }
    }
    loop {
        let d, got = qpoll<LoadedDictTexture>();
        if !got { break; }
        if d.gen != gen { continue; }
        dict.push(DictTexture { name: d.name, width: d.width, height: d.height, format: d.format });
        if dict_selected < 0 { dict_selected = 0; }
    }
    var retextured = false;
    loop {
        let m, got = qpoll<LoadedMesh>();
        if !got { break; }
        if m.gen != gen { continue; }
        if m.update {
            if m.index < layers.len { layers[m.index].textured_now = m.textured; }
            retextured = true;
            continue;
        }
        layers.push(MeshLayer { triangles: m.triangles, vertices: m.vertices, shader: m.shader, slots: m.slots,
                                textured: m.textured, textured_now: m.textured, visible: true, slot: -1 });
    }
    // A cycled texture slot changes the textured count once the worker has decoded it.
    if retextured && mode == MODE_MODEL { mesh_info(); }
    loop {
        let p, got = qpoll<LoadedPlacement>();
        if !got { break; }
        reap(p.gen);
        if p.gen == gen { describe_placement(p); }
    }
    loop {
        let l, got = qpoll<Loaded>();
        if !got { break; }
        reap(l.gen);
        if l.gen == gen { take_loaded(l); }
    }
}

// The key of a key-down event is the one bound to `slot` (keybindings.json).
fn bound(slot: i64, key: const u8[:]) -> bool { key == stores::binding_key(slot) }

fn has_sub_list() -> bool { (mode == MODE_IMAGE && dict.len > 0) || (mode == MODE_AUDIO && vt.tracks.len > 0) }

// StepSubItem: the next track or dictionary texture.
fn step_sub_item(delta: i64) {
    if mode == MODE_AUDIO && vt.tracks.len > 1 {
        let cur = max(0, vt_selected);
        let next = clamp(cur + delta, 0, vt.tracks.len - 1);
        if next != cur {
            let was = vt_playing;
            vt_selected = next;
            if was { play_vtrack(); } else { stop_viewer_audio(); }
        }
        dict_scroll_to = next;
        return;
    }
    if mode == MODE_IMAGE && dict.len > 1 {
        let cur = max(0, dict_selected);
        let next = clamp(cur + delta, 0, dict.len - 1);
        if next != cur { show_dict_texture(next); }
        dict_scroll_to = next;
    }
}

fn toggle_audio() { if vt_playing { stop_viewer_audio(); } else { play_vtrack(); } }

fn single_image() -> bool { mode == MODE_IMAGE && dict.len == 0 }

// OnWindowKeyDown, once for each key that went down this frame, in order.
// A held key's repeats come again, as Avalonia's KeyDown did, so holding
// a key goes on stepping through the files, textures or tracks.
fn keys(ctx: ui::Context) {
    if dialogs::is_open() || rad_open || gate::keys_blocked() { return; }
    let typing = ui::wants_keyboard(ctx);
    for e in gfx::events() {
        if e.kind != gfx::EVENT_KEY || !e.down { continue; }
        key_down(ctx, gfx::key_name(e.scancode), e.mods, typing);
        // Escape closed the viewer, or the key opened a dialog over it.
        if !shown || dialogs::is_open() { return; }
    }
}

fn key_down(ctx: ui::Context, key: const u8[:], mods: i32, typing: bool) {
    let ctrl = (mods & gfx::MOD_CTRL) != 0;
    let plain = (mods & (gfx::MOD_CTRL | gfx::MOD_ALT | gfx::MOD_GUI)) == 0;
    if key == "Escape" { close_viewer(ctx); return; }
    if ctrl && key == "S" { begin_export(); return; }
    if ctrl && key == "D" && can_favorite() { edit_favorite(); return; }
    if (key == "F2" || (key == "R" && mods == 0 && !typing)) && can_favorite() {
        rename_current();
        return;
    }
    if typing { return; }
    if plain {
        if bound(stores::BIND_TOGGLE_MUTE, key) && (mode == MODE_AUDIO || mode == MODE_VIDEO) { audioplay::toggle_mute(); return; }
        if bound(stores::BIND_PLAY_PAUSE, key) {
            if mode == MODE_VIDEO { play_video_button(); return; }
            if mode == MODE_AUDIO { toggle_audio(); return; }
        }
        let steps_files = mode == MODE_NONE || mode == MODE_MODEL || mode == MODE_VIDEO || mode == MODE_IMAGE;
        let prev_file = bound(stores::BIND_PREV_FILE, key);
        let next_file = bound(stores::BIND_NEXT_FILE, key);
        if prev_file || key == "Up" {
            if has_sub_list() { step_sub_item(-1); return; }
            if prev_file || steps_files { navigate_by(-1); return; }
        }
        if next_file || key == "Down" {
            if has_sub_list() { step_sub_item(1); return; }
            if next_file || steps_files { navigate_by(1); return; }
        }
        if bound(stores::BIND_PREV_SUB, key) || key == "Left" || key == "PageUp" { navigate_by(-1); return; }
        if bound(stores::BIND_NEXT_SUB, key) || key == "Right" || key == "PageDown" { navigate_by(1); return; }
    }
    if key == "Left" || key == "PageUp" { navigate_by(-1); return; }
    if key == "Right" || key == "PageDown" { navigate_by(1); return; }
    let up_down = mode == MODE_NONE || mode == MODE_MODEL || mode == MODE_VIDEO || single_image();
    if up_down && key == "Up" { navigate_by(-1); }
    if up_down && key == "Down" { navigate_by(1); }
}

fn edit_favorite() {
    var label: u8[>..] = [];
    favorite_label(label);
    var name: u8[>..] = [];
    item_name(name);
    dialogs::open_favorite(FAV_PURPOSE, label, name, is_favorite());
}

fn rename_current() {
    var label: u8[>..] = [];
    favorite_label(label);
    var name: u8[>..] = [];
    item_name(name);
    dialogs::open_rename(RENAME_PURPOSE, label, name, label.len > 0 && label != name);
}

// SetFavorite / RemoveFavorite / SetCustomLabel, from the dialog's answer.
fn take_dialog_answers() {
    let fa, fok = dialogs::take_favorite(FAV_PURPOSE);
    var key: u8[>..] = [];
    var name: u8[>..] = [];
    if fok {
        favorite_key(key);
        item_name(name);
        if fa == dialogs::FAV_SAVE {
            let label = if trim(dialogs::fav_label).len == 0 { name[..] } else { trim(dialogs::fav_label) };
            var kind: u8[>..] = [];
            var location: u8[>..] = [];
            var size: u64 = 0;
            if is_entry() {
                explorer::type_of(kind, entry());
                location.append(index::archive_path(game::ix, entry()));
                size = entry().size;
            } else {
                kind.append(ttpf::format_name(item().tex));
                location.append(item_path(item()));
                size = item().tex.size;
            }
            stores::set_favorite(key, label, name, kind, size, location);
            status.clear();
            format(status, "Saved favorite: ", label);
        } else if fa == dialogs::FAV_REMOVE {
            if stores::remove_favorite(key) { status.clear(); status.append("Removed from Favorites."); }
        }
        refresh_title();
    }
    let ra, rok = dialogs::take_favorite(RENAME_PURPOSE);
    if rok {
        key.clear();
        name.clear();
        favorite_key(key);
        item_name(name);
        let wanted = if ra == dialogs::FAV_SAVE { trim(dialogs::fav_label) } else { "" };
        let clean = if wanted.len == 0 || wanted == name { "" } else { wanted };
        if ra != dialogs::FAV_CANCEL {
            stores::set_label(key, clean);
            status.clear();
            if clean.len == 0 { format(status, "Cleared custom name for ", name); } else { format(status, "Renamed -> ", clean); }
        }
        refresh_title();
    }
}

// A toolbar button with a glyph and text; `on` draws it latched.
fn tool(ctx: ui::Context, w: f32, glyph: const u8[:], text: const u8[:], tip: const u8[:], enabled: bool) -> bool {
    ui::layout_row_push(ctx, w);
    if !enabled { theme::disable_begin(ctx); }
    if tip.len > 0 && ui::widget_is_hovered(ctx) { ui::tooltip(ctx, tip); }
    let label = if text.len > 0 { str(glyph, "  ", text) } else { str(glyph) };
    let hit = ui::button_label(ctx, label);
    if !enabled { theme::disable_end(ctx); }
    return hit && enabled;
}

fn toggle(ctx: ui::Context, w: f32, text: const u8[:], on: bool&, tip: const u8[:]) -> bool {
    ui::layout_row_push(ctx, w);
    if tip.len > 0 && ui::widget_is_hovered(ctx) { ui::tooltip(ctx, tip); }
    let before = on;
    ui::selectable_label(ctx, text, ui::TEXT_CENTERED, on);
    return before != on;
}

fn check(ctx: ui::Context, w: f32, text: const u8[:], on: bool&, tip: const u8[:]) -> bool {
    ui::layout_row_push(ctx, w);
    if tip.len > 0 && ui::widget_is_hovered(ctx) { ui::tooltip(ctx, tip); }
    let before = on;
    ui::checkbox_label(ctx, text, on);
    return before != on;
}

fn text_cell(ctx: ui::Context, w: f32, text: const u8[:], color: ui::Color, mono: bool) {
    ui::layout_row_push(ctx, w);
    if mono { ui::style_push_font(ctx, theme::fonts.mono); }
    ui::label_colored(ctx, text, ui::TEXT_LEFT, color);
    if mono { ui::style_pop_font(ctx); }
}

fn gap(ctx: ui::Context, w: f32) { ui::layout_row_push(ctx, w); ui::spacer(ctx); }

fn volume_controls(ctx: ui::Context) {
    gap(ctx, 8.0);
    let silent = audioplay::muted || audioplay::volume_percent < 0.5;
    if tool(ctx, 28.0, if silent { icons::VOLUME_X } else { icons::VOLUME_2 }, "", "Mute / Unmute (M)", true) {
        audioplay::toggle_mute();
    }
    ui::layout_row_push(ctx, 96.0);
    var v = audioplay::volume_percent;
    if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, "Volume"); }
    if ui::slider_float(ctx, 0.0, v, 100.0, 1.0) { audioplay::set_volume_percent(v); }
    var t: u8[>..] = [];
    audioplay::volume_text(t);
    text_cell(ctx, 40.0, t, theme::pal.subtle, true);
}

fn toolbar(ctx: ui::Context, w: f32) {
    ui::layout_row_begin(ctx, ui::STATIC, TOOLBAR_H - 6.0, 32);
    if tool(ctx, 96.0, icons::DOWNLOAD, "Export...", "Export (Ctrl+S)", mode != MODE_NONE) { begin_export(); }
    if can_favorite() {
        let fav = is_favorite();
        var label: u8[>..] = [];
        if fav { favorite_label(label); }
        var tip: u8[>..] = [];
        if fav { format(tip, "Favorite: ", label, " (click or Ctrl+D to edit)"); } else { tip.append("Add to Favorites (Ctrl+D)"); }
        let font = ui::font(ctx);
        let lw = if fav { min(180.0, ui::text_width(font, label)) + 12.0 } else { 0.0 };
        ui::layout_row_push(ctx, 30.0 + lw);
        if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, tip); }
        var s: u8[>..] = [];
        audioplay::fit(s, font, label, 180.0);
        let glyph_color = audioplay::color_of(audioplay::AMBER, if fav { 255 } else { 160 });
        let state, r = ui::widget(ctx);
        if state != ui::WIDGET_INVALID {
            let over = state == ui::WIDGET_VALID && gate::hovering(ctx, r);
            if over { ui::fill_rect(ctx, r, 3.0, theme::pal.hover); }
            text_at(ctx, r, r.x + 8.0, icons::STAR, font, glyph_color);
            if fav { text_at(ctx, r, r.x + 28.0, s, font, theme::pal.text); }
            if over && gate::click_in(ctx, ui::BUTTON_LEFT, r) { edit_favorite(); }
        }
    }
    if items.len > 1 {
        if tool(ctx, 28.0, icons::CHEVRON_LEFT, "", "Previous file (Left / PageUp)", current > 0) { navigate_by(-1); }
        var pos: u8[>..] = [];
        index::format_n0(pos, current + 1);
        pos.append(" / ");
        index::format_n0(pos, items.len);
        text_cell(ctx, ui::text_width(theme::fonts.mono, pos) + 10.0, pos, theme::pal.subtle, true);
        if tool(ctx, 28.0, icons::CHEVRON_RIGHT, "", "Next file (Right / PageDown)", current < items.len - 1) { navigate_by(1); }
    }
    gap(ctx, 8.0);
    match mode {
        MODE_MODEL => {
            let v .= render::views[render::VIEW_MODEL];
            if tool(ctx, 104.0, icons::ROTATE_CCW, "Reset View", "Reset camera to default (double-click)", true) {
                render::reset_view(v.cam, true);
                status.clear();
                status.append("Reset 3D camera to default.");
            }
            check(ctx, 104.0, "Lock Camera", v.cam.lock_camera, "Keep current camera rotation & zoom when switching 3D assets");
            check(ctx, 92.0, "Wireframe", v.wireframe, "Toggle wireframe mesh view");
            ui::layout_row_push(ctx, 104.0);
            render::speed_combo(ctx);
            var meshes: u8[>..] = [];
            if layers.len > 0 { format(meshes, "Meshes (", layers.len, ")"); } else { meshes.append("Meshes"); }
            toggle(ctx, 100.0, meshes, mesh_panel, "Filter sub-meshes");
        },
        MODE_IMAGE => {
            var z: u8[>..] = [];
            zoom_text(z, zoomed, zoom);
            if tool(ctx, 72.0, icons::MAXIMIZE_2, z, "Reset zoom (double-click)", true) { reset_zoom(); }
            gap(ctx, 6.0);
            let names = ["R", "G", "B", "A"];
            let tips = ["Toggle Red Channel", "Toggle Green Channel", "Toggle Blue Channel", "Toggle Alpha Channel"];
            for n, i in names {
                var on = chan[i];
                if toggle(ctx, 28.0, n, on, tips[i]) { chan[i] = on; upload_view(); }
            }
            if tool(ctx, 56.0, "", "Reset", "Reset all RGBA channels", has_channel_filter()) {
                reset_channels();
                upload_view();
            }
        },
        MODE_AUDIO => {
            if tool(ctx, 72.0, icons::PLAY, "Play", "", true) { play_vtrack(); }
            if tool(ctx, 72.0, icons::SQUARE, "Stop", "", vt_playing) { stop_viewer_audio(); }
            volume_controls(ctx);
        },
        MODE_VIDEO => {
            video_toolbar(ctx);
            volume_controls(ctx);
        },
        MODE_SHADER => {
            if check(ctx, 110.0, "Pseudo-HLSL", show_hlsl, "") { update_shader_text(); }
        },
        _ => {},
    }
    ui::layout_row_end(ctx);
}

fn bottom_bar(ctx: ui::Context, w: f32) {
    ui::layout_row_dynamic(ctx, BOTTOM_H - 4.0, 1);
    let state, r = ui::widget(ctx);
    guard state != ui::WIDGET_INVALID else { return; }
    ui::fill_rect(ctx, ui::rect(r.x - 4.0, r.y - 2.0, r.w + 8.0, r.h + 4.0), 0.0, theme::pal.chrome);
    let font = ui::font(ctx);
    let sw = min(r.w * 0.5, ui::text_width(font, status) + 12.0);
    audioplay::cell(ctx, r, r.x, r.w - sw, info, theme::pal.text, false);
    audioplay::cell(ctx, r, r.x + r.w - sw - 6.0, sw, status, theme::pal.subtle, true);
}

var spinner: f32 = 0.0;

// The C# indeterminate ProgressBar, 200 by 4, while an item loads.
fn loading_view(ctx: ui::Context, h: f32) {
    ui::layout_row_dynamic(ctx, h, 1);
    let state, r = ui::widget(ctx);
    guard state != ui::WIDGET_INVALID else { return; }
    spinner = (spinner + 0.012) % 1.0;
    let x = r.x + (r.w - 200.0) * 0.5;
    let y = r.y + r.h * 0.5 - 2.0;
    ui::fill_rect(ctx, ui::rect(x, y, 200.0, 4.0), 2.0, theme::pal.border);
    ui::fill_rect(ctx, ui::rect(x + spinner * 150.0, y, 50.0, 4.0), 2.0, theme::pal.accent);
}

fn mesh_panel_view(ctx: ui::Context, h: f32) {
    guard ui::group_begin(ctx, "viewer-meshes", ui::WINDOW_BORDER) else { return; }
    ui::layout_row_begin(ctx, ui::STATIC, 24.0, 3);
    ui::layout_row_push(ctx, 120.0);
    ui::style_push_font(ctx, theme::fonts.bold);
    ui::label(ctx, "Sub-Meshes", ui::TEXT_LEFT);
    ui::style_pop_font(ctx);
    ui::layout_row_push(ctx, 48.0);
    var changed = false;
    if ui::button_label(ctx, "All") {
        textured_only = false;
        for &l in layers { l.visible = true; }
        changed = true;
    }
    ui::layout_row_push(ctx, 48.0);
    if ui::button_label(ctx, "None") {
        for &l in layers { l.visible = false; }
        changed = true;
    }
    ui::layout_row_end(ctx);
    ui::layout_row_dynamic(ctx, 22.0, 1);
    if ui::checkbox_label(ctx, "Textured meshes only", textured_only) { changed = true; }
    var cycled = -1;
    for &l, i in layers {
        ui::layout_row_begin(ctx, ui::STATIC, 20.0, 2);
        ui::layout_row_push(ctx, 160.0);
        var label: u8[>..] = [];
        format(label, "#", i + 1, " \xc2\xb7 ");
        index::format_n0(label, l.triangles);
        label.append(" tris");
        if ui::checkbox_label(ctx, label, l.visible) { changed = true; }
        ui::layout_row_push(ctx, 64.0);
        var st: u8[>..] = [];
        slot_text(st, l);
        if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, "Cycle texture slots / maps for this sub-mesh"); }
        if ui::button_label(ctx, st) { cycled = i; }
        ui::layout_row_end(ctx);
        var sub: u8[>..] = [];
        if l.shader != 0 { sub.append("0x"); let at = sub.len; format_uint(sub, l.shader, 16, 8, '0'); to_upper(sub[at..]); } else { sub.append("default"); }
        sub.append(if l.textured { " \xc2\xb7 textured" } else { " \xc2\xb7 untextured" });
        ui::layout_row_begin(ctx, ui::STATIC, 16.0, 2);
        ui::layout_row_push(ctx, 22.0);
        ui::spacer(ctx);
        ui::layout_row_push(ctx, 196.0);
        ui::style_push_font(ctx, theme::fonts.small);
        ui::label_colored(ctx, sub, ui::TEXT_LEFT, theme::pal.subtle);
        ui::style_pop_font(ctx);
        ui::layout_row_end(ctx);
    }
    ui::group_end(ctx);
    if cycled >= 0 { cycle_slot(layers[cycled]); } else if changed { apply_mesh_filter(); }
}

// The movement keys the viewer steps with in a model: its four bound
// slots and the arrows. The C# window handled them before its viewport saw
// them, so they step files and only the rest (Z, Q, E, C, Space) fly.
fn model_taken_keys() -> u32 {
    var bits: u32 = 0;
    for slot in [stores::BIND_PREV_FILE, stores::BIND_NEXT_FILE, stores::BIND_PREV_SUB, stores::BIND_NEXT_SUB] {
        bits |= render::taken_bit(stores::binding_key(slot));
    }
    for k in ["Up", "Down", "Left", "Right"] { bits |= render::taken_bit(k); }
    return bits;
}

fn model_view(ctx: ui::Context, w: f32, h: f32) {
    let panel_w: f32 = if mesh_panel { 265.0 } else { 0.0 };
    ui::layout_row_begin(ctx, ui::STATIC, h, if mesh_panel { 2 } else { 1 });
    if mesh_panel {
        ui::layout_row_push(ctx, panel_w);
        mesh_panel_view(ctx, h);
    }
    ui::layout_row_push(ctx, w - panel_w - (if mesh_panel { 4.0 } else { 0.0 }));
    render::views[render::VIEW_MODEL].taken_keys = model_taken_keys();
    let r = render::view_widget(ctx, render::VIEW_MODEL);
    ui::layout_row_end(ctx);
    if r.w > 0.0 {
        hint_text(ctx, r, "Left drag: rotate \xc2\xb7 Right drag: pan \xc2\xb7 Wheel: zoom \xc2\xb7 WASD: move \xc2\xb7 Shift/Ctrl: faster/slower \xc2\xb7 Speed: move speed \xc2\xb7 Double-click: reset");
    }
}

fn dict_list(ctx: ui::Context, h: f32) {
    guard ui::group_begin(ctx, "viewer-dict", 0) else { return; }
    ui::style_push_font(ctx, theme::fonts.mono);
    let lh: f32 = 18.0;
    if dict_scroll_to >= 0 {
        let s = ui::group_get_scroll(ctx, "viewer-dict");
        let top = dict_scroll_to * (lh + 4.0);
        if top < s.y || top > s.y + h - 40.0 { ui::group_set_scroll(ctx, "viewer-dict", 0, max(0, (top - h * 0.5) as! i64)); }
        dict_scroll_to = -1;
    }
    for d, i in dict {
        ui::layout_row_dynamic(ctx, lh, 1);
        var s: u8[>..] = [];
        format(s, d.name, "    ", d.width, "x", d.height, "    ", d.format);
        var sel = i == dict_selected;
        if ui::selectable_label(ctx, s, ui::TEXT_LEFT, sel) && i != dict_selected { show_dict_texture(i); }
    }
    ui::style_pop_font(ctx);
    ui::group_end(ctx);
}

fn image_view(ctx: ui::Context, w: f32, h: f32) {
    let list_w: f32 = if dict.len > 0 { 320.0 } else { 0.0 };
    ui::layout_row_begin(ctx, ui::STATIC, h, if dict.len > 0 { 2 } else { 1 });
    if dict.len > 0 {
        ui::layout_row_push(ctx, list_w);
        dict_list(ctx, h);
    }
    ui::layout_row_push(ctx, w - list_w - (if dict.len > 0 { 4.0 } else { 0.0 }));
    let state, r = ui::widget(ctx);
    if state != ui::WIDGET_INVALID {
        image_host(ctx, r, state == ui::WIDGET_VALID, "Wheel: zoom \xc2\xb7 Drag: pan \xc2\xb7 Double-click: fit");
    }
    ui::layout_row_end(ctx);
}

fn audio_view(ctx: ui::Context, w: f32, h: f32) {
    let dur = if has_vtrack() { vtrack_seconds(vt.tracks[vt_selected]) } else { 0.0 };
    let pos = viewer_position();
    let progress = if dur > 0.0 && pos >= 0.0 { pos / dur } else { 0.0 };
    let ratio, ended = audioplay::waveform(ctx, vtrack_bins(), progress, 88.0, audioplay::SCRUB_VIEWER_WAVE);
    if ratio >= 0.0 && ended && dur > 0.0 && has_vtrack() {
        if !vt_playing { play_vtrack(); }
        if v_voice.id != 0 { audio::seek(v_voice, ratio * dur); }
    }
    ui::layout_row_dynamic(ctx, max(40.0, h - 96.0), 1);
    guard ui::group_begin(ctx, "viewer-tracks", 0) else { return; }
    if dict_scroll_to >= 0 && mode == MODE_AUDIO {
        ui::group_set_scroll(ctx, "viewer-tracks", 0, max(0, (dict_scroll_to - 3) * 26));
        dict_scroll_to = -1;
    }
    for t, i in vt.tracks {
        let state, r = audioplay::row(ctx);
        audioplay::paint_row(ctx, state, r, i == vt_selected, 0, false);
        audioplay::cell(ctx, r, r.x, 30.0, icons::FILE_AUDIO, theme::pal.file_glyph, false);
        var s: u8[>..] = [];
        track_display(s, t.index, "", "", t.channels, t.rate, vtrack_seconds(t));
        ui::style_push_font(ctx, theme::fonts.mono);
        audioplay::cell(ctx, r, r.x + 20.0, r.w - 20.0, s, theme::pal.text, false);
        ui::style_pop_font(ctx);
        let k = audioplay::hit(ctx, state, r);
        if k.clicked && i != vt_selected {
            vt_selected = i;
            if vt_playing { play_vtrack(); }
        }
        if k.double { vt_selected = i; play_vtrack(); }
    }
    ui::group_end(ctx);
}

fn body_view(ctx: ui::Context, w: f32, h: f32) {
    match mode {
        MODE_NONE => loading_view(ctx, h),
        MODE_MODEL => model_view(ctx, w, h),
        MODE_IMAGE => image_view(ctx, w, h),
        MODE_AUDIO => audio_view(ctx, w, h),
        MODE_VIDEO => video_view(ctx, w, h),
        MODE_SHADER => shader_view(ctx, w, h),
        _ => text_box(ctx, text_view, body, w, h, 10.0, 8.0, theme::pal.surface),
    }
}

// The window's place: large, over the main window, a margin all round.
fn window_rect(sw: f32, sh: f32) -> ui::Rect {
    let m: f32 = 28.0;
    return ui::rect(m, m, max(480.0, sw - 2.0 * m), max(320.0, sh - 2.0 * m));
}

// Once a frame, after the main window: the viewer when it is open, the
// RAD Video Tools setup over it, and the work that goes on while neither
// is (thumbnails, exports).
fn draw(ctx: ui::Context) {
    poll_loads();
    poll_exports();
    tick_viewer_audio();
    tick_video();
    poll_thumbs();
    if shown {
        let outer = gate::enter(gate::FLOATING);
        draw_window(ctx);
        gate::leave(outer);
    }
    draw_rad_setup(ctx);
}

// The viewer window: a floating window over the main one, covering its
// place at the gate's FLOATING layer. While a modal dialog is open it takes
// no input, as the C# viewer could not while one of its dialogs was up.
fn draw_window(ctx: ui::Context) {
    take_dialog_answers();
    let px = gfx::screen_size();
    let scale = ui::scale(ctx);
    let sw = px.x / scale;
    let sh = px.y / scale;
    if was_closed {
        ui::window_show(ctx, WIN, ui::SHOWN);
        ui::window_set_bounds(ctx, WIN, window_rect(sw, sh));
        was_closed = false;
    }
    var wt: u8[>..] = [];
    format(wt, title, " - CrabForge");
    let modal = dialogs::is_open() || rad_open;
    let flags = ui::WINDOW_BORDER | ui::WINDOW_MOVABLE | ui::WINDOW_SCALABLE | ui::WINDOW_CLOSABLE | ui::WINDOW_TITLE |
                ui::WINDOW_NO_SCROLLBAR | (if modal { ui::WINDOW_NO_INPUT } else { 0 });
    if !ui::begin_titled(ctx, WIN, wt, window_rect(sw, sh), flags) {
        ui::end(ctx);
        shown = false;
        gen++;
        stop_viewer_audio();
        cleanup_video();
        was_closed = true;
        return;
    }
    gate::cover(ui::window_get_bounds(ctx));
    let region = ui::window_get_content_region(ctx);
    let w = region.w;
    let body_h = max(40.0, region.h - TOOLBAR_H - BOTTOM_H - 12.0);
    keys(ctx);
    toolbar(ctx, w);
    body_view(ctx, w, body_h);
    bottom_bar(ctx, w);
    ui::end(ctx);
}

// At exit: the video decoder stopped and its temp folder removed, as the
// C# viewer's Dispose did when its window closed.
fn shutdown() {
    stop_viewer_audio();
    cleanup_video();
}

