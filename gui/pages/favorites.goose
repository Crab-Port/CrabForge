// The Favorites page (FavoritesViewModel): every favorite as the entry or
// texture it names when that is loaded, filtered by text and type, with
// Open, Rename and Remove.

import std;
import vec;
import gfx;
import ui;
import gui.gate;
import gui.theme;
import gui.icons;
import gui.game;
import core.carve.kind;
import core.index.asset_category;
import core.index.game_index;
import gui.stores.textmap;
import gui.stores.favorites;
import gui.dialogs.common;
import gui.explorer.widgets;
import gui.explorer.tree;
import gui.explorer.textures;
import gui.explorer.rows;
import gui.explorer.state;
import gui.explorer.actions;
namespace favview;

let FILTERS = ["All", "Audio", "Video", "Models", "Textures", "Other"];
let EMPTY_TEXT = "No favorites yet. Right-click any item or click the star in the viewer.";

var items: explorer::Row[>..];
var selected: i64 = -1;
var search: u8[..256];
var filter: i64 = 0;
var list_info: u8[>..];
var seen: i64 = -1;
var seen_generation: i64 = -1;
var seen_stores: i64 = -1;
var dirty = true;
var focus_search = false;
// Where the type filter box was drawn last (for the GUI tests).
var filter_box: ui::Rect;

fn matches_type(r: explorer::Row) -> bool {
    var t: u8[>..] = [];
    explorer::row_type(t, r);
    let is_entry = r.kind == explorer::RK_ENTRY;
    let k = if is_entry { explorer::entry(r.ref).kind } else { carve::Kind.Bin };
    let model = is_entry && index::is_model(explorer::entry(r.ref).category);
    let td = is_entry && explorer::entry(r.ref).tag == "td";
    return match filter {
        1 => (is_entry && k == carve::Kind.Audio) || stores::contains_ci(t, "Audio"),
        2 => (is_entry && k == carve::Kind.Video) || stores::contains_ci(t, "Video"),
        3 => model,
        4 => r.kind == explorer::RK_TEXTURE || td || stores::contains_ci(t, "Texture"),
        5 => !(is_entry && (k == carve::Kind.Audio || k == carve::Kind.Video)) && !model && r.kind != explorer::RK_TEXTURE && !td,
        _ => true,
    };
}

fn display_of(r: explorer::Row) -> u8[>..] {
    var d: u8[>..] = [];
    let t = explorer::row_tags(r);
    explorer::row_display(d, r, t);
    return d;
}

// Refresh: BuildRows with the search and type filter, sorted by display name.
fn refresh() {
    items.clear();
    let q = trim(search);
    for it, i in stores::favorites.items {
        if !it.live { continue; }
        let r = explorer::favorite_row(i);
        if !matches_type(r) { continue; }
        if q.len > 0 {
            var name: u8[>..] = [];
            explorer::row_name(name, r);
            var t: u8[>..] = [];
            explorer::row_type(t, r);
            let label = stores::fav_field(stores::item_value(stores::favorites, it), stores::FAV_LABEL);
            if !stores::contains_ci(name, q) && !stores::contains_ci(label, q) && !stores::contains_ci(t, q) { continue; }
        }
        items.push(r);
    }
    stable_sort(items) { a, b => stores::compare_ci(display_of(a), display_of(b)) < 0 };
    list_info.clear();
    if stores::fav_count() == 0 { list_info.append(EMPTY_TEXT); }
    else {
        index::format_n0(list_info, items.len);
        list_info.append(" of ");
        index::format_n0(list_info, stores::fav_count());
        list_info.append(" favorites");
    }
    if selected >= items.len { selected = -1; }
    dirty = false;
}

fn current(out: explorer::Row&) -> bool {
    if selected < 0 || selected >= items.len { return false; }
    out = items[selected];
    return true;
}

// Opens in the viewer with the page's other favorites as its list.
fn open_selected() {
    var r = explorer::Row { kind: -1, ref: -1 };
    if current(r) { explorer::open_row_in(r, items); }
}

fn rename_selected() {
    var r = explorer::Row { kind: -1, ref: -1 };
    if current(r) { explorer::favorite_row(r); }
}

fn remove_selected() {
    var r = explorer::Row { kind: -1, ref: -1 };
    if current(r) { explorer::remove_favorite(r); }
}

fn sync() {
    if seen != stores::tags_version || seen_generation != game::generation || seen_stores != explorer::tex_stores.len {
        seen = stores::tags_version;
        seen_generation = game::generation;
        seen_stores = explorer::tex_stores.len;
        dirty = true;
    }
    if dirty { refresh(); }
}

// The columns (Grid "*,220,110,200") of a row or of the header, `r` wide.
struct Cols { type_x: f32, size_x: f32, loc_x: f32, right: f32 }

fn cols(r: ui::Rect) -> Cols {
    let right = r.x + r.w;
    return Cols { type_x: right - 530.0, size_x: right - 310.0, loc_x: right - 200.0, right: right };
}

// A row: the star (12 px) and the glyph 7 apart from 6 px in, the name 7
// after them, then Type, Size (right-aligned) and Location 6 px in each.
fn row(ctx: ui::Context, k: i64) {
    let state, r = ui::widget(ctx);
    if state == ui::WIDGET_INVALID { return; }
    let item = items[k];
    let hovered = state == ui::WIDGET_VALID && gate::hovering(ctx, r);
    theme::row_fill(ctx, r, k == selected, hovered, false);
    let c = cols(r);
    var x = r.x + 6.0;
    theme::icon_at(ctx, x - 0.5, r, icons::STAR, ui::rgb_hex(explorer::STAR_COLOR));
    x += 12.0 + 7.0;
    theme::icon_at(ctx, x, r, explorer::row_glyph(item), theme::pal.file_glyph);
    x += theme::ICON_BOX + 7.0;
    explorer::text_in(ctx, ui::rect(x, r.y, c.type_x - x - 6.0, r.h), display_of(item), theme::fonts.text, theme::pal.text, false);
    var t: u8[>..] = [];
    explorer::row_type(t, item);
    explorer::text_in(ctx, ui::rect(c.type_x + 6.0, r.y, 208.0, r.h), t, theme::fonts.text, theme::pal.subtle, false);
    var s: u8[>..] = [];
    explorer::row_size_text(s, item);
    explorer::text_in(ctx, ui::rect(c.size_x + 6.0, r.y, 98.0, r.h), s, theme::fonts.text, theme::pal.subtle, true);
    var l: u8[>..] = [];
    explorer::row_location(l, item);
    explorer::text_in(ctx, ui::rect(c.loc_x + 6.0, r.y, 188.0, r.h), l, theme::fonts.text, theme::pal.subtle, false);
    if state != ui::WIDGET_VALID { return; }
    if hovered && (gate::pressed(ctx, ui::BUTTON_LEFT) || gate::pressed(ctx, ui::BUTTON_RIGHT)) { selected = k; }
    if gate::click_in(ctx, ui::BUTTON_DOUBLE, r) { open_selected(); }
}

// The header: semibold names 6 px down (Name 10 in, the rest 6), 14 px
// short of the right edge, on the surface with a 1 px border under it.
fn headers(ctx: ui::Context) {
    ui::layout_row_dynamic(ctx, 28.0, 1);
    let state, r0 = ui::widget(ctx);
    if state == ui::WIDGET_INVALID { return; }
    ui::fill_rect(ctx, ui::rect(r0.x, r0.y + 27.0, r0.w, 1.0), 0.0, theme::pal.border);
    let r = ui::rect(r0.x, r0.y, r0.w - 14.0, 27.0);
    let c = cols(r);
    let f = theme::fonts.bold;
    explorer::text_in(ctx, ui::rect(r.x + 10.0, r.y, 100.0, r.h), "Name", f, theme::pal.text, false);
    explorer::text_in(ctx, ui::rect(c.type_x + 6.0, r.y, 100.0, r.h), "Type", f, theme::pal.text, false);
    explorer::text_in(ctx, ui::rect(c.size_x + 6.0, r.y, 98.0, r.h), "Size", f, theme::pal.text, true);
    explorer::text_in(ctx, ui::rect(c.loc_x + 6.0, r.y, 100.0, r.h), "Location", f, theme::pal.text, false);
}

let MENU_ITEMS = ["Open", "Rename Favorite...", "Remove from Favorites", "Copy name"];

// The list's ContextMenu (Fluent's 14 px text, Open semibold).
fn context_menu(ctx: ui::Context, area: ui::Rect) {
    let size = float2 { theme::menu_w(theme::widest(MENU_ITEMS, true), 0.0, false, false),
                        theme::menu_h(4.0 * theme::CONTEXT_ITEM_H + theme::MENU_SEPARATOR_H) };
    if !theme::context_menu(ctx, size, area, false) { return; }
    if theme::menu_item_in(ctx, "Open", "", false, theme::fonts.menu_bold) { open_selected(); }
    if theme::menu_item(ctx, "Rename Favorite...", "", false) { rename_selected(); }
    if theme::menu_item(ctx, "Remove from Favorites", "", false) { remove_selected(); }
    theme::menu_separator(ctx);
    if theme::menu_item(ctx, "Copy name", "", false) {
        var r = explorer::Row { kind: -1, ref: -1 };
        if current(r) { gfx::set_clipboard(display_of(r)); }
    }
    theme::context_menu_end(ctx);
}

// Enter opens, Delete removes, F2 renames; Ctrl+F focuses the search box.
fn keys(ctx: ui::Context, typing: bool) {
    if explorer::ctrl_down() && gfx::key_pressed("F") { focus_search = true; return; }
    if explorer::ctrl_down() && gfx::key_pressed("D") { rename_selected(); return; }
    if typing || !explorer::no_mods() { return; }
    if gfx::key_pressed("Return") { open_selected(); }
    else if gfx::key_pressed("Delete") { remove_selected(); }
    else if gfx::key_pressed("F2") { rename_selected(); }
    else if gfx::key_pressed("R") {
        // R renames the item's custom label (RenameRowAsync); F2 edits the favorite.
        var r = explorer::Row { kind: -1, ref: -1 };
        if current(r) { explorer::rename_row(r); }
    }
    else if gfx::key_pressed("Up") && items.len > 0 { selected = max(0, selected - 1); }
    else if gfx::key_pressed("Down") && items.len > 0 { selected = min(items.len - 1, selected + 1); }
}

// The C#'s top strip (chrome, 8 px in and 6 down, a 1 px border under it):
// the search box filling what the rest leaves, the 124 px filter box 8 px
// either side, Open / Rename... / Remove (Button.tool, 4 apart, 8 before the
// count), then the header and the rows.
fn draw(ctx: ui::Context, w: f32, h: f32) {
    sync();
    // Its bars and list sit flush, as the C#'s DockPanel put them.
    var flat = ui::style(ctx);
    flat.window.spacing = float2 { 0.0, 0.0 };
    ui::push_style(ctx, flat);
    let b = theme::space_row(ctx, 41.0, 6);
    ui::fill_rect(ctx, ui::rect(b.x, b.y, b.w, 40.0), 0.0, theme::pal.chrome);
    ui::fill_rect(ctx, ui::rect(b.x, b.y + 40.0, b.w, 1.0), 0.0, theme::pal.border);
    let info_w = ui::text_width(theme::fonts.text, list_info);
    let labels = ["Open", "Rename...", "Remove"];
    var buttons_w: f32 = 0.0;
    for l in labels { buttons_w += theme::button_w(theme::TOOL, "", l) + 4.0; }
    var x = max(160.0, w - 8.0 - info_w - 4.0 - buttons_w - 140.0);
    ui::layout_space_push(ctx, ui::rect(8.0, 6.0, x - 8.0, 28.0));
    let before = str(search);
    theme::field(ctx, search, "Filter favorites by custom name, original name or type...", focus_search, ui::EDIT_FIELD);
    focus_search = false;
    if before != search { dirty = true; }
    ui::layout_space_push(ctx, ui::rect(x + 8.0, 6.0, 124.0, 24.0));
    filter_box = ui::widget_bounds(ctx);
    if theme::combo_box(ctx, FILTERS, filter, "") { dirty = true; }
    x += 140.0;
    for l, i in labels {
        let bw = theme::button_w(theme::TOOL, "", l);
        ui::layout_space_push(ctx, ui::rect(x, 6.0, bw, 28.0));
        if theme::tool(ctx, "", l, "", true) {
            if i == 0 { open_selected(); } else if i == 1 { rename_selected(); } else { remove_selected(); }
        }
        x += bw + (if i == 2 { 8.0 } else { 4.0 });
    }
    ui::layout_space_push(ctx, ui::rect(x, 6.0, info_w + 1.0, 28.0));
    let ir = ui::widget_bounds(ctx);
    ui::spacing(ctx, 1);
    theme::text_at(ctx, ir.x, ir, list_info, theme::fonts.text, theme::pal.subtle);
    ui::layout_space_end(ctx);
    headers(ctx);
    ui::layout_row_dynamic(ctx, max(40.0, h - 41.0 - 28.0), 1);
    let area = ui::widget_bounds(ctx);
    let view, open = theme::list_begin(ctx, "favorites_rows", items.len);
    if open {
        for k in view.begin..view.end {
            ui::layout_row_dynamic(ctx, theme::ROW_H, 1);
            row(ctx, k);
        }
        theme::list_end(ctx);
    }
    context_menu(ctx, area);
    ui::pop_style(ctx);
}
