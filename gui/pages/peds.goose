// The Peds page (PedsViewModel.cs and the Peds part of MainWindow.axaml):
// characters and animals found by name in the index, assembled in a worker
// from their pieces with face and skin textures, shown in 3D and exported
// as .glb.

import std;
import vec;
import math;
import gfx;
import ui;
import gui.theme;
import gui.icons;
import gui.game;
import gui.dialog;
import core.carve.kind;
import core.index.game_index;
import core.peds.ped_library;
import core.peds.face_presets;
import gui.render.gpu;
import gui.render.view;
import gui.render.jobs;
import gui.render.overlay;
import gui.gate;
namespace pedsview;

let V = render::VIEW_PEDS;
let FILTERS = ["All", "People", "Animals"];
let KIND_LABELS = ["Cutscene", "Story", "Unique", "Special", "Player", "World ped", "Animal"];
let SIDE_W: f32 = 300.0;
let ROW_H: f32 = 26.0;
let SEARCH_DEBOUNCE: f64 = 0.18;
let HELP = "Left drag: rotate · Right drag: pan · Wheel: zoom · WASD: move · Shift/Ctrl: faster/slower · Speed: move speed · Double-click: reset";

var lib_generation = -1;               // game::generation the list was shown for
var faces = peds::FacePresets {};
var faces_generation = -1;             // game::generation the face presets were read for
var faces_requested = -1;
var pending: i64 = -1;                 // a character waiting for the face presets
var shown_source: u8[>..] = [];        // the head lending the shown character its face
var search: u8[..256] = "";
var filter = 0;
var items: i64[>..] = [];              // character indices shown
var selected: i64 = -1;
var list_info: u8[>..] = [];
var listed_search: u8[..256] = "";
var listed_filter = -1;
var search_changed_at: f64 = 0.0;
var info: u8[>..] = [];
var info_set = false;
var loading = false;
var generation: i64 = 0;
var shown: i64 = -1;                   // the character the view shows
var has_meshes = false;
var exporting = false;                 // the save dialog is open

fn upper(c: u8) -> u8 { if c >= 'a' && c <= 'z' { c - 32 } else { c } }

fn contains_ci(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len > hay.len { return false; }
    for i in hay.len - needle.len + 1 {
        var j = 0;
        while j < needle.len && upper(hay[i + j]) == upper(needle[j]) { j++; }
        if j == needle.len { return true; }
    }
    return false;
}

fn set_info(text: const u8[:]) {
    info.clear();
    info.append(text);
}

fn name_of(i: i64) -> const u8[:] { peds::character_name(game::peds_lib, game::peds_lib.characters[i]) }

// PedsViewModel.RefreshAsync over the character library that comes with
// the index (game::peds_lib, from its snapshot).
fn refresh() {
    if lib_generation != game::generation {
        lib_generation = game::generation;
        selected = -1;
        shown = -1;
        pending = -1;
    }
    let q = trim(search);
    items.clear();
    for c, i in game::peds_lib.characters {
        let animal = c.kind == peds::PedKind.Animal;
        if filter != 0 && (filter == 2) != animal { continue; }
        if q.len > 0 && !contains_ci(peds::character_name(game::peds_lib, c), q) { continue; }
        items.push(i);
    }
    list_info.clear();
    if game::ix.entries.len == 0 {
        list_info.append("Open a game folder and load its index first.");
    } else {
        index::format_n0(list_info, items.len);
        list_info.append(" characters");
    }
    listed_search.clear();
    listed_search.append(search);
    listed_filter = filter;
    listed_generation = game::generation;
    listed_library = lib_generation;
}

var listed_generation = -1;
var listed_library = -1;

fn refresh_if_needed() {
    let stale = listed_generation != game::generation || listed_library != lib_generation || listed_filter != filter;
    if !stale && listed_search == search { return; }
    if !stale && gfx::time() - search_changed_at < SEARCH_DEBOUNCE { return; }
    refresh();
}

// FacePresets.Load: a worker reads the face preset resources, in the order
// load_face_presets takes them (archive by archive, as they first appear);
// the links come back to be matched with the index's heads here.
fn request_faces() {
    if faces_requested == game::generation { return; }
    faces_requested = game::generation;
    let ix .= game::ix;
    var archives: i64[>..] = [];
    for e in ix.entries {
        if is_face_resource(e) && !contains(archives, e.archive) { archives.push(e.archive); }
    }
    var rows: i64[>..] = [];
    for a in archives {
        for e, i in ix.entries { if e.archive == a && is_face_resource(e) { rows.push(i); } }
    }
    var j = render::resource_job(render::JOB_FACES, rows);
    j.generation = generation;
    render::send_job(j);
}

fn is_face_resource(e: index::Entry) -> bool {
    e.tag.len == 0 && e.sub == peds::FACE_RESOURCE_SUB && e.kind == carve::Kind.Resource
}

fn take_faces() {
    loop {
        let m, got = qpoll<render::FacesMsg>();
        if !got { return; }
        if m.index_generation != game::generation { continue; }
        faces.by_drawable.clear();
        for l in m.links { if !faces.by_drawable.contains(l.drawable) { faces.by_drawable.insert(l.drawable, l.textures); } }
        peds::link_donors(faces, game::ix);
        faces_generation = m.index_generation;
        if pending >= 0 {
            let i = pending;
            pending = -1;
            assemble(i);
        }
    }
}

// The job for character i: its pieces, and the face its head wears.
fn job(kind: i64, i: i64) -> render::Job {
    let c = game::peds_lib.characters[i];
    var j = render::ped_job(kind, game::peds_lib, c);
    j.generation = generation;
    j.key = render::SINGLE_KEY;
    shown_source.clear();
    let head, has_head = peds::head_of(game::peds_lib, c);
    if has_head && head.entry >= 0 && head.entry < game::ix.entries.len && faces_generation == game::generation {
        let head_name = index::name(game::ix, game::ix.entries[head.entry]);
        let face, found = peds::face_for(faces, head_name, shown_source);
        if found {
            j.head.append(head_name[..min(head_name.len, j.head.cap)]);
            j.face = face;
            j.has_face = true;
        }
    }
    return j;
}

fn assemble(i: i64) {
    let j = job(render::JOB_PED, i);
    render::send_job(j);
}

// PedsViewModel.ShowAsync: a character with a head waits for the face
// presets; the worker assembles it; the view shows it when it arrives.
fn show(i: i64) {
    generation = render::begin_generation(V);
    shown = i;
    loading = true;
    let name = name_of(i);
    set_info(str("Assembling ", name, "..."));
    game::set_status(str("Peds: assembling ", name, " (", game::peds_lib.characters[i].piece_count, " pieces)..."));
    let head, has_head = peds::head_of(game::peds_lib, game::peds_lib.characters[i]);
    if has_head && faces_generation != game::generation {
        pending = i;
        request_faces();
        return;
    }
    pending = -1;
    assemble(i);
}

fn piece_names(c: peds::PedCharacter) -> u8[>..] {
    var out: u8[>..] = [];
    for p, k in peds::pieces_of(game::peds_lib, c) {
        if k > 0 { out.append(", "); }
        if p.entry >= 0 && p.entry < game::ix.entries.len { out.append(index::name(game::ix, game::ix.entries[p.entry])); }
    }
    return out;
}

fn assembled(d: render::PedDone) {
    loading = false;
    if shown < 0 || shown >= game::peds_lib.characters.len { return; }
    let c = game::peds_lib.characters[shown];
    let name = name_of(shown);
    if !d.ok {
        set_info(str(name, ": the character could not be assembled."));
        has_meshes = false;
        return;
    }
    has_meshes = d.meshes > 0;
    var s: u8[>..] = [];
    format(s, name, "    ", peds::kind_label(c.kind), "    ", c.piece_count, " pieces    ", d.meshes, " meshes (", d.textured,
           " textured)    ");
    index::format_n0(s, d.vertices);
    s.append(" vertices");
    let head, has_head = peds::head_of(game::peds_lib, c);
    if shown_source.len > 0 {
        let head_name = if has_head && head.entry >= 0 { index::name(game::ix, game::ix.entries[head.entry]) } else { "" };
        if shown_source != head_name { format(s, "    face borrowed from ", shown_source); }
    }
    set_info(s);
    game::set_status(str("Peds: ", name, ": ", piece_names(c)));
}

var export_path: u8[>..] = [];

fn exported(d: render::PedDone) {
    if d.ok { game::set_status(str("Peds: exported to ", export_path)); }
    else { game::set_status(str("Peds export failed: ", d.error)); }
}

fn poll_results() {
    take_faces();
    if render::poll() { return; }
    loop {
        let d, got = qpoll<render::PedDone>();
        if !got { break; }
        if d.exported { exported(d); continue; }
        if d.generation == generation { assembled(d); }
    }
}

// PedsViewModel.SuggestedExportName.
fn suggested_name() -> u8[>..] {
    var stem: u8[>..] = [];
    stem.append(if selected >= 0 && selected < game::peds_lib.characters.len { name_of(selected) } else { "ped" });
    for &c in stem { if c == '/' || c == '\\' || c == ':' || c == '*' || c == '?' || c == '"' || c == '<' || c == '>' || c == '|' || c < 32 { c = '_'; } }
    stem.append(".glb");
    return stem;
}

fn poll_dialog() {
    if !exporting { return; }
    var path: u8[>..] = [];
    let r = dialog::poll(path);
    if r == 0 { return; }
    exporting = false;
    if r < 0 || shown < 0 || shown >= game::peds_lib.characters.len { return; }
    export_path.clear();
    export_path.append(path);
    var j = job(render::JOB_EXPORT, shown);
    j.path.append(path[..min(path.len, j.path.cap)]);
    render::send_job(j);
}

fn side(ctx: ui::Context, h: f32) {
    ui::layout_row_dynamic(ctx, ROW_H, 1);
    if render::search_field(ctx, search, "Search characters by name...") { search_changed_at = gfx::time(); }
    ui::layout_row_dynamic(ctx, ROW_H, 2);
    let over_filter = ui::widget_is_hovered(ctx);
    filter = gate::combo(ctx, FILTERS, filter, 22, float2 { 140.0, 100.0 });
    render::combo_tip(ctx, over_filter, "Show people, animals or both");
    render::speed_combo(ctx);
    ui::layout_row_dynamic(ctx, ROW_H, 1);
    let can_export = has_meshes && !exporting;
    if !can_export { ui::widget_disable_begin(ctx); }
    if ui::button_label(ctx, "Export .glb") {
        exporting = dialog::save_file(suggested_name(), "glTF binary", "glb");
    }
    if !can_export { ui::widget_disable_end(ctx); }

    let list_h = max(40.0, h - 3.0 * ROW_H - 20.0 - 4.0 * 4.0 - 12.0);
    ui::layout_row_dynamic(ctx, list_h, 1);
    let lv, open = ui::list_view_begin(ctx, "ped_list", 0, render::list_row_height(), items.len);
    if open {
        let kind_w = render::kind_width(KIND_LABELS);
        let avail = ui::window_get_content_region(ctx).w;
        for k in lv.begin..lv.end {
            let i = items[k];
            let c = game::peds_lib.characters[i];
            let animal = c.kind == peds::PedKind.Animal;
            let picked, twice = render::list_row(ctx, avail, kind_w, if animal { icons::DOG } else { icons::USERS },
                                                 peds::character_name(game::peds_lib, c), peds::kind_label(c.kind), i == selected);
            if picked && i != selected {
                selected = i;
                show(i);
            }
        }
        ui::list_view_end(ctx);
    }
    ui::layout_row_dynamic(ctx, 20.0, 1);
    ui::label_colored(ctx, list_info, ui::TEXT_LEFT, theme::pal.subtle);
}

fn draw(ctx: ui::Context, w: f32, h: f32) {
    if !info_set { set_info("Pick a character to assemble it."); info_set = true; }
    refresh_if_needed();
    poll_results();
    poll_dialog();
    render::views[V].world = false;

    let row_h = max(1.0, h - 10.0);
    ui::layout_row_begin(ctx, ui::STATIC, row_h, 2);
    ui::layout_row_push(ctx, SIDE_W);
    if ui::group_begin(ctx, "peds_side", ui::WINDOW_NO_SCROLLBAR) {
        side(ctx, row_h);
        ui::group_end(ctx);
    }
    ui::layout_row_push(ctx, max(1.0, w - SIDE_W - 16.0));
    let r = render::view_widget(ctx, V);
    ui::layout_row_end(ctx);
    if loading { render::busy_bar(ctx, r); }
    render::info_bar(ctx, r, info, HELP);
}
