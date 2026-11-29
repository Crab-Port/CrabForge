// The Favorites page (FavoritesViewModel): every favorite as the entry or
// texture it names when that is loaded, filtered by text and type, with
// Open, Rename and Remove.

import std;
import vec;
import gfx;
import ui;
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

fn row(ctx: ui::Context, k: i64, w: f32) {
    let state, r = ui::widget(ctx);
    if state == ui::WIDGET_INVALID { return; }
    let item = items[k];
    let hovered = state == ui::WIDGET_VALID && ui::input_is_mouse_hovering_rect(ctx, r);
    if k == selected { ui::fill_rect(ctx, r, 2.0, theme::with_alpha(theme::pal.accent, 90)); }
    else if hovered { ui::fill_rect(ctx, r, 2.0, theme::pal.hover); }
    let right = r.x + r.w - 14.0;
    let loc_x = right - 200.0;
    let size_x = loc_x - 110.0;
    let type_x = size_x - 220.0;
    var x = r.x + 6.0;
    explorer::glyph_in(ctx, ui::rect(x, r.y, 14.0, r.h), icons::STAR, ui::rgb_hex(explorer::STAR_COLOR));
    x += 21.0;
    explorer::glyph_in(ctx, ui::rect(x, r.y, 16.0, r.h), explorer::row_glyph(item), theme::pal.file_glyph);
    x += 22.0;
    explorer::text_in(ctx, ui::rect(x, r.y, type_x - x - 6.0, r.h), display_of(item), theme::fonts.text, theme::pal.text, false);
    var t: u8[>..] = [];
    explorer::row_type(t, item);
    explorer::text_in(ctx, ui::rect(type_x + 6.0, r.y, 208.0, r.h), t, theme::fonts.text, theme::pal.subtle, false);
    var s: u8[>..] = [];
    explorer::row_size_text(s, item);
    explorer::text_in(ctx, ui::rect(size_x + 6.0, r.y, 98.0, r.h), s, theme::fonts.text, theme::pal.subtle, true);
    var l: u8[>..] = [];
    explorer::row_location(l, item);
    explorer::text_in(ctx, ui::rect(loc_x + 6.0, r.y, 188.0, r.h), l, theme::fonts.text, theme::pal.subtle, false);
    if state != ui::WIDGET_VALID || dialogs::is_open() { return; }
    if hovered && (ui::input_is_mouse_pressed(ctx, ui::BUTTON_LEFT) || ui::input_is_mouse_pressed(ctx, ui::BUTTON_RIGHT)) { selected = k; }
    if ui::input_is_mouse_click_in_rect(ctx, ui::BUTTON_DOUBLE, r) { open_selected(); }
}

fn headers(ctx: ui::Context) {
    ui::layout_row_dynamic(ctx, 24.0, 1);
    let state, r = ui::widget(ctx);
    ui::stroke_line(ctx, r.x, r.y + r.h, r.x + r.w, r.y + r.h, 1.0, theme::pal.border);
    let right = r.x + r.w - 14.0;
    let loc_x = right - 200.0;
    let size_x = loc_x - 110.0;
    let type_x = size_x - 220.0;
    let f = theme::fonts.bold;
    explorer::text_in(ctx, ui::rect(r.x + 10.0, r.y, 100.0, r.h), "Name", f, theme::pal.text, false);
    explorer::text_in(ctx, ui::rect(type_x + 6.0, r.y, 100.0, r.h), "Type", f, theme::pal.text, false);
    explorer::text_in(ctx, ui::rect(size_x + 6.0, r.y, 98.0, r.h), "Size", f, theme::pal.text, true);
    explorer::text_in(ctx, ui::rect(loc_x + 6.0, r.y, 100.0, r.h), "Location", f, theme::pal.text, false);
}

fn context_menu(ctx: ui::Context, area: ui::Rect) {
    if dialogs::is_open() { return; }
    if !ui::contextual_begin(ctx, 0, float2 { 210.0, 120.0 }, area) { return; }
    ui::layout_row_dynamic(ctx, 22.0, 1);
    ui::style_push_font(ctx, theme::fonts.bold);
    let open = ui::contextual_item_label(ctx, "Open", ui::TEXT_LEFT);
    ui::style_pop_font(ctx);
    if open { open_selected(); }
    if ui::contextual_item_label(ctx, "Rename Favorite...", ui::TEXT_LEFT) { rename_selected(); }
    if ui::contextual_item_label(ctx, "Remove from Favorites", ui::TEXT_LEFT) { remove_selected(); }
    if ui::contextual_item_label(ctx, "Copy name", ui::TEXT_LEFT) {
        var r = explorer::Row { kind: -1, ref: -1 };
        if current(r) { gfx::set_clipboard(display_of(r)); }
    }
    ui::contextual_end(ctx);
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

fn draw(ctx: ui::Context, w: f32, h: f32) {
    sync();
    ui::layout_row_begin(ctx, ui::STATIC, 28.0, 6);
    let info_w = ui::text_width(theme::fonts.text, list_info) + 12.0;
    ui::layout_row_push(ctx, max(160.0, w - 140.0 - 3.0 * 84.0 - info_w - 40.0));
    let before = str(search);
    explorer::field_with_placeholder(ctx, search, "Filter favorites by custom name, original name or type...", focus_search, ui::EDIT_FIELD);
    focus_search = false;
    if before != search { dirty = true; }
    ui::layout_row_push(ctx, 140.0);
    // Nuklear's combo arrow is a bright filled triangle; a subtle chevron matches the other controls.
    var st = ui::style(ctx);
    st.combo.button.normal = st.combo.normal;
    st.combo.button.hover = st.combo.hover;
    st.combo.button.active = st.combo.active;
    st.combo.button.text_normal = theme::pal.subtle;
    st.combo.button.text_hover = theme::pal.text;
    st.combo.button.text_active = theme::pal.text;
    st.combo.sym_normal = ui::SYMBOL_CHEVRON_DOWN;
    st.combo.sym_hover = ui::SYMBOL_CHEVRON_DOWN;
    st.combo.sym_active = ui::SYMBOL_CHEVRON_DOWN;
    ui::push_style(ctx, st);
    if ui::combo_begin_label(ctx, FILTERS[filter], float2 { 140.0, 170.0 }) {
        ui::layout_row_dynamic(ctx, 22.0, 1);
        for f, i in FILTERS { if ui::combo_item_label(ctx, f, ui::TEXT_LEFT) && filter != i { filter = i; dirty = true; } }
        ui::combo_end(ctx);
    }
    ui::pop_style(ctx);
    ui::layout_row_push(ctx, 80.0);
    if ui::button_label(ctx, "Open") { open_selected(); }
    ui::layout_row_push(ctx, 80.0);
    if ui::button_label(ctx, "Rename...") { rename_selected(); }
    ui::layout_row_push(ctx, 80.0);
    if ui::button_label(ctx, "Remove") { remove_selected(); }
    ui::layout_row_push(ctx, info_w);
    ui::label_colored(ctx, list_info, ui::TEXT_LEFT, theme::pal.subtle);
    ui::layout_row_end(ctx);
    headers(ctx);
    ui::layout_row_dynamic(ctx, max(40.0, h - 70.0), 1);
    let area = ui::widget_bounds(ctx);
    let view, open = ui::list_view_begin(ctx, "favorites_rows", 0, 22, items.len);
    if open {
        for k in view.begin..view.end {
            ui::layout_row_dynamic(ctx, 22.0, 1);
            row(ctx, k, w);
        }
        ui::list_view_end(ctx);
    }
    context_menu(ctx, area);
}
