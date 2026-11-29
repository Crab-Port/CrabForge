// The Explorer page: the tree on the left (Expand / Collapse, a filter),
// the file list on the right (extension chips, Find in List, sortable and
// resizable Type / Size / Location columns, only the rows in view drawn),
// their context menus and keys. The toolbar row sits in the main window's
// mode strip (toolbar below).

import std;
import vec;
import gfx;
import ui;
import gui.gate;
import gui.theme;
import gui.icons;
import gui.game;
import gui.app_hooks;
import gui.stores.textmap;
import gui.stores.presets;
import gui.stores.settings_stores;
import gui.dialogs.common;
import gui.dialogs.presets;
import gui.explorer.widgets;
import gui.explorer.tree;
import gui.explorer.textures;
import gui.explorer.rows;
import gui.explorer.state;
import gui.explorer.actions;
import gui.explorer.gallery;
import gui.viewer.viewer;
import gui.viewer.video_pane;
import gui.audio.rows;
import gui.audio.player;
import gui.audio.pane;
import gui.audio.actions;
namespace explorer;

let TREE_W: f32 = 290.0;
// The preview column, as wide as the original opened it.
let PANE_W: f32 = 340.0;
let ROW_H: f32 = 22.0;
let PANE_LIST = 0;
let PANE_TREE = 1;

var focus_pane: i64 = 0;
var focus_search = false;
var focus_find = false;
var last_find: u8[..256];
// A column edge being dragged: 1 Type, 2 Size, 3 Location; the start.
var drag_column: i64 = 0;
var drag_x: f32 = 0.0;
var drag_w: f64 = 0.0;
var tree_scroll_to: i64 = -1;
// The audio row the preview pane last showed: it stays while the pane is
// open, whatever is selected (ShowAudioPreviewPane).
var last_pane_row: i64 = -1;

fn row_pitch(ctx: ui::Context) -> f32 { ROW_H + ui::style(ctx).window.spacing.y }

// --- the toolbar row (in the mode strip) ---

fn toolbar(ctx: ui::Context, width: f32) {
    if tool_button(ctx, icons::ARROW_LEFT, "Back (Alt+Left)", can_back()) { go_back(); }
    ui::layout_row_push(ctx, 30.0);
    if tool_button(ctx, icons::ARROW_RIGHT, "Forward (Alt+Right)", can_forward()) { go_forward(); }
    ui::layout_row_push(ctx, 30.0);
    if tool_button(ctx, icons::ARROW_UP, "Up (Alt+Up)", current >= 0 && nodes[current].parent >= 0) { go_up(); }
    ui::layout_row_push(ctx, 30.0);
    if tool_button(ctx, icons::REFRESH_CW, "Refresh (F5)", true) { refresh(); }
    ui::layout_row_push(ctx, max(80.0, width - 30.0 * 4.0 - 20.0 - 260.0 - 96.0 - 30.0));
    var location: u8[>..] = [];
    if current >= 0 { node_path(location, current); }
    let lr = ui::widget_bounds(ctx);
    ui::fill_rect(ctx, lr, 3.0, theme::pal.card);
    ui::stroke_rect(ctx, lr, 3.0, 1.0, theme::pal.border);
    ui::spacing(ctx, 1);
    text_in(ctx, ui::rect(lr.x + 6.0, lr.y, lr.w - 12.0, lr.h), location, theme::fonts.text, theme::pal.text, false);
    ui::layout_row_push(ctx, 20.0);
    ui::label_colored(ctx, icons::SEARCH, ui::TEXT_CENTERED, theme::pal.subtle);
    ui::layout_row_push(ctx, 260.0);
    let flags = ui::EDIT_FIELD | ui::EDIT_SIG_ENTER;
    let before = str(search);
    let state = field_with_placeholder(ctx, search, "Filter folder, Enter = search all", focus_search, flags);
    focus_search = false;
    if before != search { search_changed(); }
    if (state & ui::EDIT_COMMITTED) != 0 { search_all(); }
    if (state & ui::EDIT_ACTIVE) != 0 && gfx::key_pressed("Down") && rows.len > 0 {
        if cur_row < 0 { select_only(0); }
        ui::edit_unfocus(ctx);
        focus_pane = PANE_LIST;
    }
    ui::layout_row_push(ctx, 90.0);
    if tool_button(ctx, "Search All", "Search every indexed file by name", true) { search_all(); }
}

// --- the tree ---

fn draw_tree(ctx: ui::Context, w: f32, h: f32) {
    ui::layout_row_dynamic(ctx, 26.0, 2);
    if tool_button(ctx, str(icons::CHEVRON_DOWN, "  Expand"), "Expand all folders", true) { set_all_expanded(true); }
    if tool_button(ctx, str(icons::CHEVRON_UP, "  Collapse"), "Collapse all folders", true) { set_all_expanded(false); }
    ui::layout_row_dynamic(ctx, 26.0, 1);
    let before = str(tree_filter);
    field_with_placeholder(ctx, tree_filter, "Filter files...", false, ui::EDIT_FIELD);
    if before != tree_filter { apply_tree_filter(); }
    if tree_dirty { flatten(); }

    ui::layout_row_dynamic(ctx, max(40.0, h - 70.0), 1);
    let area = ui::widget_bounds(ctx);
    if tree_scroll_to >= 0 {
        let pitch = row_pitch(ctx);
        let s = ui::group_get_scroll(ctx, "explorer_tree");
        let top = tree_scroll_to * pitch;
        let view_h = area.h - 8.0;
        if top < s.y || top + pitch > s.y + view_h {
            // Scroll offsets are whole units; the fraction of a pixel is dropped.
            ui::group_set_scroll(ctx, "explorer_tree", 0, max(0.0, top - view_h / 2.0) as! i64);
        }
        tree_scroll_to = -1;
    }
    let view, open = ui::list_view_begin(ctx, "explorer_tree", 0, ROW_H as i64, flat.len);
    if open {
        for k in view.begin..view.end {
            ui::layout_row_dynamic(ctx, ROW_H, 1);
            tree_row(ctx, flat[k], k);
        }
        ui::list_view_end(ctx);
    }
    tree_context_menu(ctx, area);
}

fn tree_row(ctx: ui::Context, i: i64, k: i64) {
    let state, r = ui::widget(ctx);
    if state == ui::WIDGET_INVALID { return; }
    let n = nodes[i];
    let hovered = state == ui::WIDGET_VALID && gate::hovering(ctx, r);
    if i == tree_selected { ui::fill_rect(ctx, r, 2.0, theme::with_alpha(theme::pal.accent, 90)); }
    else if hovered { ui::fill_rect(ctx, r, 2.0, theme::pal.hover); }
    var x = r.x + 4.0 + n.depth * 16.0;
    let chevron = ui::rect(x, r.y, 14.0, r.h);
    if n.first_child >= 0 {
        glyph_in(ctx, chevron, if n.expanded { icons::CHEVRON_DOWN } else { icons::CHEVRON_RIGHT }, theme::pal.subtle);
    }
    x += 16.0;
    glyph_in(ctx, ui::rect(x, r.y, 16.0, r.h), node_glyph(n.kind), theme::pal.glyph);
    x += 20.0;
    var size_w: f32 = 0.0;
    if n.file_size > 0 {
        var size: u8[>..] = [];
        format_size(size, n.file_size);
        size_w = ui::text_width(theme::fonts.mono, size) + 8.0;
        text_in(ctx, ui::rect(r.x + r.w - size_w - 4.0, r.y, size_w, r.h), size, theme::fonts.mono, theme::pal.subtle, true);
    }
    var label: u8[>..] = [];
    node_label(label, i);
    text_in(ctx, ui::rect(x, r.y, r.x + r.w - x - size_w - 8.0, r.h), label, theme::fonts.text, theme::pal.text, false);
    if state != ui::WIDGET_VALID { return; }
    if gate::pressed(ctx, ui::BUTTON_LEFT) && hovered {
        focus_pane = PANE_TREE;
        if n.first_child >= 0 && gate::hovering(ctx, chevron) {
            nodes[i].expanded = !n.expanded;
            tree_dirty = true;
        } else if i != tree_selected {
            tree_selected = i;
            if i != current { navigate(i, true); }
        }
    }
    if gate::click_in(ctx, ui::BUTTON_DOUBLE, r) && n.first_child >= 0 && !gate::hovering(ctx, chevron) {
        nodes[i].expanded = !nodes[i].expanded;
        tree_dirty = true;
    }
    if gate::pressed(ctx, ui::BUTTON_RIGHT) && hovered {
        focus_pane = PANE_TREE;
        tree_selected = i;
    }
}

fn tree_context_menu(ctx: ui::Context, area: ui::Rect) {
    if ui::contextual_begin(ctx, 0, float2 { 190.0, 70.0 }, gate::trigger(ctx, area)) {
        let outer = gate::enter_popup(ctx);
        ui::layout_row_dynamic(ctx, 22.0, 1);
        if ui::contextual_item_label(ctx, "Add / Edit Note...", ui::TEXT_LEFT) { edit_note(tree_selected); }
        if ui::contextual_item_label(ctx, "Clear Note", ui::TEXT_LEFT) && tree_selected >= 0 { set_node_note(tree_selected, ""); }
        gate::leave(outer);
        ui::contextual_end(ctx);
    }
}

// --- the list ---

fn header_button(ctx: ui::Context, r: ui::Rect, label: const u8[:], column: i64, right: bool) {
    let hovered = gate::hovering(ctx, r);
    if hovered { ui::fill_rect(ctx, r, 0.0, theme::pal.hover); }
    // The arrow is a Lucide glyph, which only the text font carries.
    let sorted = sort_column == column;
    let arrow_w: f32 = if sorted { 24.0 } else { 0.0 };
    let lw = ui::text_width(theme::fonts.bold, label);
    let lx = if right { r.x + r.w - 6.0 - arrow_w - lw } else { r.x + 6.0 };
    text_in(ctx, ui::rect(lx, r.y, min(lw + 1.0, r.w - 12.0 - arrow_w), r.h), label, theme::fonts.bold, theme::pal.text, false);
    if sorted {
        glyph_in(ctx, ui::rect(lx + lw + 6.0, r.y, 18.0, r.h), if sort_desc { icons::CHEVRON_DOWN } else { icons::CHEVRON_UP }, theme::pal.text);
    }
    if hovered && gate::click_in(ctx, ui::BUTTON_LEFT, r) && drag_column == 0 { sort_by(column); }
}

fn resize_handle(ctx: ui::Context, x: f32, r: ui::Rect, column: i64, width: f64) {
    let handle = ui::rect(x - 3.0, r.y, 6.0, r.h);
    ui::stroke_line(ctx, x, r.y + 4.0, x, r.y + r.h - 4.0, 1.0, theme::pal.border);
    if gate::hovering(ctx, handle) {
        gfx::set_cursor(gfx::CURSOR_EW_RESIZE);
        if gate::pressed(ctx, ui::BUTTON_LEFT) {
            drag_column = column;
            drag_x = ui::input_mouse(ctx).pos.x;
            drag_w = width;
        }
    }
}

// Column widths while a header edge is dragged: dragging left widens.
fn drag_columns(ctx: ui::Context) {
    if drag_column == 0 { return; }
    if !ui::input_is_mouse_down(ctx, ui::BUTTON_LEFT) {
        drag_column = 0;
        gfx::set_cursor(gfx::CURSOR_DEFAULT);
        save_columns();
        return;
    }
    let w = drag_w - (ui::input_mouse(ctx).pos.x - drag_x);
    match drag_column {
        1 => { columns.type_w = stores::clamp_f(w, 60.0, 500.0); },
        2 => { columns.size_w = stores::clamp_f(w, 55.0, 300.0); },
        _ => { columns.location_w = stores::clamp_f(w, 70.0, 600.0); },
    }
}

struct ColumnX { name_x: f32, type_x: f32, size_x: f32, loc_x: f32, right: f32 }

// Where each column starts in a row `r` wide, right-docked as the DockPanel was.
fn column_x(r: ui::Rect) -> ColumnX {
    let right = r.x + r.w;
    // The stored widths are f64 (columns.json); a pixel's fraction is of no use here.
    let loc_x = right - (if columns.show_location { columns.location_w as! f32 } else { 0.0 });
    let size_x = loc_x - (if columns.show_size { columns.size_w as! f32 } else { 0.0 });
    let type_x = size_x - (if columns.show_type { columns.type_w as! f32 } else { 0.0 });
    return ColumnX { name_x: r.x + 48.0, type_x: type_x, size_x: size_x, loc_x: loc_x, right: right };
}

fn draw_headers(ctx: ui::Context) {
    ui::layout_row_dynamic(ctx, 24.0, 1);
    let state, r0 = ui::widget(ctx);
    let r = ui::rect(r0.x, r0.y, r0.w - 14.0, r0.h);
    ui::stroke_line(ctx, r0.x, r0.y + r0.h, r0.x + r0.w, r0.y + r0.h, 1.0, theme::pal.border);
    let c = column_x(r);
    text_in(ctx, ui::rect(r.x, r.y, 40.0, r.h), "#", theme::fonts.mono, theme::pal.subtle, true);
    header_button(ctx, ui::rect(c.name_x, r.y, c.type_x - c.name_x, r.h), "Name", COL_NAME, false);
    if columns.show_type {
        header_button(ctx, ui::rect(c.type_x + 6.0, r.y, c.size_x - c.type_x - 6.0, r.h), "Type", COL_TYPE, false);
        resize_handle(ctx, c.type_x + 3.0, r, 1, columns.type_w);
    }
    if columns.show_size {
        header_button(ctx, ui::rect(c.size_x + 6.0, r.y, c.loc_x - c.size_x - 6.0, r.h), "Size", COL_SIZE, true);
        resize_handle(ctx, c.size_x + 3.0, r, 2, columns.size_w);
    }
    if columns.show_location {
        header_button(ctx, ui::rect(c.loc_x + 6.0, r.y, c.right - c.loc_x - 6.0, r.h), "Location", COL_LOCATION, false);
        resize_handle(ctx, c.loc_x + 3.0, r, 3, columns.location_w);
    }
}

// One list row: the color tag, the number, star, glyph and name, then the
// right-docked columns.
fn draw_row(ctx: ui::Context, r: ui::Rect, row: Row, is_selected: bool, hovered: bool) {
    let t = row_tags(row);
    if t.color.len > 0 {
        ui::fill_rect(ctx, r, 0.0, hex_color(t.color, 0x2e));
        ui::fill_rect(ctx, ui::rect(r.x, r.y, 3.0, r.h), 0.0, hex_color(t.color, 255));
    }
    if is_selected { ui::fill_rect(ctx, r, 2.0, theme::with_alpha(theme::pal.accent, 90)); }
    else if hovered { ui::fill_rect(ctx, r, 2.0, theme::pal.hover); }
    let c = column_x(r);
    if row.number > 0 { text_in(ctx, ui::rect(r.x, r.y, 40.0, r.h), str(row.number), theme::fonts.mono, theme::pal.subtle, true); }
    var x = c.name_x + 6.0;
    if t.favorite {
        glyph_in(ctx, ui::rect(x, r.y, 14.0, r.h), icons::STAR, ui::rgb_hex(STAR_COLOR));
        x += 20.0;
    }
    glyph_in(ctx, ui::rect(x, r.y, 16.0, r.h), row_glyph(row), theme::pal.file_glyph);
    x += 21.0;
    var name: u8[>..] = [];
    row_display(name, row, t);
    text_in(ctx, ui::rect(x, r.y, c.type_x - x - 6.0, r.h), name, theme::fonts.text, theme::pal.text, false);
    if columns.show_type {
        var s: u8[>..] = [];
        row_type(s, row);
        text_in(ctx, ui::rect(c.type_x + 6.0, r.y, c.size_x - c.type_x - 12.0, r.h), s, theme::fonts.text, theme::pal.subtle, false);
    }
    if columns.show_size {
        var s: u8[>..] = [];
        row_size_text(s, row);
        text_in(ctx, ui::rect(c.size_x + 6.0, r.y, c.loc_x - c.size_x - 12.0, r.h), s, theme::fonts.text, theme::pal.subtle, true);
    }
    if columns.show_location {
        var s: u8[>..] = [];
        row_location(s, row);
        text_in(ctx, ui::rect(c.loc_x + 6.0, r.y, c.right - c.loc_x - 12.0, r.h), s, theme::fonts.text, theme::pal.subtle, false);
    }
}

fn list_row(ctx: ui::Context, k: i64) {
    let state, r = ui::widget(ctx);
    if state == ui::WIDGET_INVALID { return; }
    let hovered = state == ui::WIDGET_VALID && gate::hovering(ctx, r);
    draw_row(ctx, r, rows[k], k < selected.len && selected[k], hovered);
    if state != ui::WIDGET_VALID || drag_column != 0 { return; }
    if hovered && gate::pressed(ctx, ui::BUTTON_LEFT) {
        focus_pane = PANE_LIST;
        click_row(k, ctrl_down(), shift_down());
    }
    if gate::click_in(ctx, ui::BUTTON_DOUBLE, r) { open_later(rows[k]); }
    if hovered && gate::pressed(ctx, ui::BUTTON_RIGHT) {
        focus_pane = PANE_LIST;
        if !(k < selected.len && selected[k]) { select_only(k); }
    }
}

fn scroll_list_to(ctx: ui::Context, area: ui::Rect) {
    if scroll_to < 0 { return; }
    let pitch = row_pitch(ctx);
    let s = ui::group_get_scroll(ctx, "explorer_rows");
    let top = scroll_to * pitch;
    let view_h = area.h - 8.0;
    // Scroll offsets are whole units; the fraction of a pixel is dropped.
    if top < s.y { ui::group_set_scroll(ctx, "explorer_rows", 0, top as! i64); }
    else if top + pitch > s.y + view_h { ui::group_set_scroll(ctx, "explorer_rows", 0, (top + pitch - view_h) as! i64); }
    scroll_to = -1;
}

// A toggle drawn as a rounded button: accent and white text when on;
// `dim` fades it when off, as the original's pills (opacity 0.45).
fn pill(ctx: ui::Context, text: const u8[:], on: bool, radius: f32, f: ui::Font, dim: bool) -> bool {
    let state, r = ui::widget(ctx);
    if state == ui::WIDGET_INVALID { return false; }
    let hovered = state == ui::WIDGET_VALID && gate::hovering(ctx, r);
    if on {
        ui::fill_rect(ctx, r, radius, theme::pal.accent);
    } else {
        ui::fill_rect(ctx, r, radius, if hovered { theme::pal.hover } else { theme::pal.card });
        ui::stroke_rect(ctx, r, radius, 1.0, if dim { theme::with_alpha(theme::pal.border, 115) } else { theme::pal.border });
    }
    let color = if on { ui::rgb(255, 255, 255) } else if dim { theme::with_alpha(theme::pal.text, 115) } else { theme::pal.text };
    let tw = ui::text_width(f, text);
    text_in(ctx, ui::rect(r.x + (r.w - tw) / 2.0, r.y, tw + 2.0, r.h), text, f, color, false);
    return state == ui::WIDGET_VALID && gate::click_in(ctx, ui::BUTTON_LEFT, r);
}

fn draw_chips(ctx: ui::Context) {
    if chips.len == 0 { return; }
    ui::layout_row_begin(ctx, ui::STATIC, 24.0, chips.len);
    for c in chips {
        var text: u8[>..] = [];
        text.append(if c.key.len == 0 { "All" } else { c.key[..] });
        text.append(" (");
        index::format_n0(text, c.count);
        text.push(')');
        ui::layout_row_push(ctx, ui::text_width(theme::fonts.small, text) + 18.0);
        if pill(ctx, text, ext_filter == c.key, 12.0, theme::fonts.small, false) && ext_filter != c.key { select_extension(c.key); }
    }
    ui::layout_row_end(ctx);
}

// The strip over the list: Gallery / List, the item count, Find, and in the
// gallery the tile size and the alpha checkerboard.
fn draw_view_strip(ctx: ui::Context, w: f32) {
    let gallery_label = str(icons::IMAGE, "  Gallery");
    let list_label = str(icons::LIST, "  List");
    let gw = ui::text_width(theme::fonts.text, gallery_label) + 24.0;
    let lw = ui::text_width(theme::fonts.text, list_label) + 24.0;
    let iw = ui::text_width(theme::fonts.text, items_text) + 16.0;
    ui::layout_row_begin(ctx, ui::STATIC, 26.0, 8);
    ui::layout_row_push(ctx, gw);
    if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, "Visual thumbnail gallery"); }
    if pill(ctx, gallery_label, gallery, 4.0, theme::fonts.text, true) { gallery = true; }
    ui::layout_row_push(ctx, lw);
    if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, "Detailed file list"); }
    if pill(ctx, list_label, !gallery, 4.0, theme::fonts.text, true) { gallery = false; }
    ui::layout_row_push(ctx, iw);
    ui::label_colored(ctx, items_text, ui::TEXT_CENTERED, theme::pal.subtle);
    ui::layout_row_push(ctx, 120.0);
    if tool_button(ctx, "Find (Ctrl+G)", "Jump to matching files without hiding surrounding items (Ctrl+G, F3 / Shift+F3)", true) {
        open_find();
        focus_find = true;
    }
    let right: f32 = if gallery { 34.0 + 100.0 + 76.0 + 12.0 } else { 0.0 };
    ui::layout_row_push(ctx, max(0.0, w - gw - lw - iw - 120.0 - right - 50.0));
    ui::spacing(ctx, 1);
    if gallery {
        ui::layout_row_push(ctx, 34.0);
        ui::label_colored(ctx, "Size", ui::TEXT_LEFT, theme::pal.subtle);
        ui::layout_row_push(ctx, 100.0);
        if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, "Thumbnail tile size"); }
        ui::slider_float(ctx, 96.0, tile_size, 220.0, 1.0);
        ui::layout_row_push(ctx, 76.0);
        if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, "Show checkerboard behind transparent textures"); }
        ui::checkbox_label(ctx, "Alpha", show_alpha);
    }
    ui::layout_row_end(ctx);
}

fn draw_find_bar(ctx: ui::Context) {
    if !find_open { return; }
    ui::layout_row_begin(ctx, ui::STATIC, 26.0, 6);
    ui::layout_row_push(ctx, 20.0);
    ui::label_colored(ctx, icons::SEARCH, ui::TEXT_CENTERED, theme::pal.subtle);
    ui::layout_row_push(ctx, 280.0);
    let flags = ui::EDIT_FIELD | ui::EDIT_SIG_ENTER;
    let state = field_with_placeholder(ctx, find_text, "Jump to name, label or offset (keeps all rows)...", focus_find, flags);
    focus_find = false;
    if last_find != find_text { last_find.clear(); last_find.append(find_text); update_find(true); }
    if (state & ui::EDIT_COMMITTED) != 0 { jump_find(if shift_down() { -1 } else { 1 }); }
    ui::layout_row_push(ctx, 90.0);
    ui::style_push_font(ctx, theme::fonts.mono);
    ui::label_colored(ctx, find_status, ui::TEXT_LEFT, theme::pal.subtle);
    ui::style_pop_font(ctx);
    ui::layout_row_push(ctx, 56.0);
    if tool_button(ctx, "Prev", "Previous match (Shift+F3)", true) { jump_find(-1); }
    ui::layout_row_push(ctx, 56.0);
    if tool_button(ctx, "Next", "Next match (F3)", true) { jump_find(1); }
    ui::layout_row_push(ctx, 60.0);
    if tool_button(ctx, "Close", "Close (Esc)", true) { close_find(); }
    ui::layout_row_end(ctx);
}

fn draw_list(ctx: ui::Context, w: f32, h: f32) {
    drag_columns(ctx);
    draw_view_strip(ctx, w);
    draw_chips(ctx);
    draw_find_bar(ctx);
    let strips = 30.0 + (if chips.len > 0 { 28.0 } else { 0.0 }) + (if find_open { 30.0 } else { 0.0 }) + 8.0;
    if gallery {
        draw_gallery(ctx, max(40.0, h - strips));
        open_pending();
        return;
    }
    draw_headers(ctx);
    ui::layout_row_dynamic(ctx, max(40.0, h - strips - 28.0), 1);
    let area = ui::widget_bounds(ctx);
    take_keys_on_press(ctx, area);
    scroll_list_to(ctx, area);
    let view, open = ui::list_view_begin(ctx, "explorer_rows", 0, ROW_H as i64, rows.len);
    if open {
        for k in view.begin..view.end {
            ui::layout_row_dynamic(ctx, ROW_H, 1);
            list_row(ctx, k);
        }
        ui::list_view_end(ctx);
    }
    open_pending();
    list_context_menu(ctx, area);
}

fn color_row(ctx: ui::Context, sel: const Row[:]) -> bool {
    ui::layout_row_static(ctx, 18.0, 18, stores::COLOR_HEXES.len);
    var picked = false;
    for hex, i in stores::COLOR_HEXES {
        if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, stores::COLOR_NAMES[i]); }
        if ui::button_color(ctx, ui::rgb_hex(hex)) { set_color(sel, hex); picked = true; }
    }
    return picked;
}

fn preset_items(ctx: ui::Context, sel: const Row[:]) {
    ui::layout_row_dynamic(ctx, 22.0, 1);
    if stores::presets.len == 0 { ui::label_colored(ctx, "  (No presets yet)", ui::TEXT_LEFT, theme::pal.subtle); }
    for p in stores::presets {
        let label = if p.keybind.len > 0 { str("  ", p.name, "  [", p.keybind, "]") } else { str("  ", p.name) };
        if ui::contextual_item_label(ctx, label, ui::TEXT_LEFT) { apply_preset(sel, p); }
    }
    if ui::contextual_item_label(ctx, "  Manage Presets...", ui::TEXT_LEFT) { dialogs::open_presets(); }
}

fn list_context_menu(ctx: ui::Context, area: ui::Rect) {

    let menu_h = 22.0 * 16.0 + 30.0 + 22.0 * (stores::presets.len + 1) + 40.0;
    if !ui::contextual_begin(ctx, 0, float2 { 240.0, menu_h }, gate::trigger(ctx, area)) { return; }
    let outer = gate::enter_popup(ctx);
    let sel = selected_rows();
    var one = Row { kind: -1, ref: -1 };
    let has_one = current_row(one);
    ui::layout_row_dynamic(ctx, 22.0, 1);
    ui::style_push_font(ctx, theme::fonts.bold);
    let open = ui::contextual_item_label(ctx, "Open", ui::TEXT_LEFT);
    ui::style_pop_font(ctx);
    if open && has_one { open_row(one); }
    if ui::contextual_item_label(ctx, "Reveal in Archive", ui::TEXT_LEFT) && has_one { reveal(one); }
    if ui::contextual_item_label(ctx, "Extract to Folder...", ui::TEXT_LEFT) { extract(sel); }
    if ui::contextual_item_label(ctx, "Batch Export Converted...", ui::TEXT_LEFT) { batch_export(sel); }
    if ui::contextual_item_label(ctx, "Rename...", ui::TEXT_LEFT) { rename_selected(sel); }
    ui::layout_row_dynamic(ctx, 18.0, 1);
    ui::label_colored(ctx, "Set Color", ui::TEXT_LEFT, theme::pal.subtle);
    if color_row(ctx, sel) { ui::contextual_close(ctx); }
    ui::layout_row_dynamic(ctx, 22.0, 1);
    if ui::contextual_item_label(ctx, "Clear Color", ui::TEXT_LEFT) { set_color(sel, ""); }
    ui::layout_row_dynamic(ctx, 18.0, 1);
    ui::label_colored(ctx, "Apply Preset", ui::TEXT_LEFT, theme::pal.subtle);
    preset_items(ctx, sel);
    if ui::contextual_item_label(ctx, "Add / Rename Favorite...", ui::TEXT_LEFT) && has_one { favorite_row(one); }
    if ui::contextual_item_label(ctx, "Remove from Favorites", ui::TEXT_LEFT) && has_one { remove_favorite(one); }
    if ui::contextual_item_label(ctx, "Copy Name", ui::TEXT_LEFT) { copy_rows(false); }
    if ui::contextual_item_label(ctx, "Copy Path", ui::TEXT_LEFT) { copy_rows(true); }
    if ui::contextual_item_label(ctx, "Properties", ui::TEXT_LEFT) { properties(); }
    if ui::contextual_item_label(ctx, "Open in World", ui::TEXT_LEFT) { open_in_world(); }
    gate::leave(outer);
    ui::contextual_end(ctx);
}

// OpenInWorld: interiors and map placements only.
fn open_in_world() {
    var r = Row { kind: -1, ref: -1 };
    if current_row(r) && r.kind == RK_ENTRY {
        let e = entry(r.ref);
        if e.tag == "it" || e.tag == "mp" {
            if hooks::open_in_world(r.ref) { want_mode = 1; }
            return;
        }
    }
    status("Open in World works on interiors and map placements.");
}

// --- keys ---

fn key(name: const u8[:]) -> bool { gfx::key_pressed(name) }

fn tree_step(delta: i64) {
    // A key repeat in the same frame as a Left or Right sees the folder opened or closed.
    if tree_dirty { flatten(); }
    if flat.len == 0 { return; }
    var at = -1;
    for n, k in flat { if n == tree_selected { at = k; break; } }
    let next = if at < 0 { 0 } else { clamp(at + delta, 0, flat.len - 1) };
    tree_selected = flat[next];
    tree_scroll_to = next;
    if tree_selected != current { navigate(tree_selected, true); }
}

// The window's keys while the Explorer shows, no dialog is open and no
// text field has the keyboard (find-bar keys work from its field too).
fn keys(ctx: ui::Context, typing: bool) {
    if ctrl_down() && key("G") { open_find(); focus_find = true; return; }
    if key("F3") && trim(find_text).len > 0 {
        if !find_open { open_find(); }
        jump_find(if shift_down() { -1 } else { 1 });
        return;
    }
    if find_open && key("Escape") { close_find(); ui::edit_unfocus(ctx); return; }
    if ctrl_down() && key("F") { focus_search = true; return; }
    if typing { return; }
    if alt_down() && key("Left") { go_back(); return; }
    if alt_down() && key("Right") { go_forward(); return; }
    if alt_down() && key("Up") { go_up(); return; }
    if key("F5") { refresh(); return; }
    if ctrl_down() && key("D") { var r = Row { kind: -1, ref: -1 }; if current_row(r) { favorite_row(r); } return; }
    if ctrl_down() && key("E") { extract(selected_rows()); return; }
    // With the audio pane's track list focused (D, Right or a press in the
    // pane), the tree and the list do not see the keys, as in the C#.
    let pane = audioplay::pane_has_focus();
    let in_tree = focus_pane == PANE_TREE && !pane;
    // R was the C# window's and renames outside the tree; F2 was the tree's and the list's.
    if (no_mods() && key("R")) || (key("F2") && !pane) {
        if in_tree { edit_note(tree_selected); } else { rename_selected(selected_rows()); }
        return;
    }
    if pane { return; }
    // Each key-down acts, a held key's repeats too, as the C#'s TreeView and
    // list took them. W/S and the list's Up/Down step files in
    // gui/main_keys.goose, with the audio pane's keys.
    let mods = gfx::MOD_SHIFT | gfx::MOD_CTRL | gfx::MOD_ALT | gfx::MOD_GUI;
    for e in gfx::events() {
        if e.kind != gfx::EVENT_KEY || !e.down || (e.mods & mods) != 0 { continue; }
        let k = gfx::key_name(e.scancode);
        if in_tree { tree_key(k); }
        else if k == "Return" || k == "Keypad Enter" { open_current(); }
        if k == "Backspace" { go_back(); }
    }
}

// The tree's arrows, as the TreeView took them: Up and Down move, Left
// closes an open folder or goes to the parent, Right opens a folder or,
// open already, goes to its first child.
fn tree_key(k: const u8[:]) {
    if k == "Up" { tree_step(-1); }
    else if k == "Down" { tree_step(1); }
    else if k == "Left" && tree_selected >= 0 {
        if nodes[tree_selected].expanded && has_children(tree_selected) { nodes[tree_selected].expanded = false; tree_dirty = true; }
        else if nodes[tree_selected].parent >= 0 { tree_selected = nodes[tree_selected].parent; navigate(tree_selected, true); }
    } else if k == "Right" && tree_selected >= 0 && shown_child(tree_selected) >= 0 {
        // An open folder's first shown child comes right after it in the flattened tree.
        if nodes[tree_selected].expanded { tree_step(1); }
        else { nodes[tree_selected].expanded = true; tree_dirty = true; }
    }
}

// The first child of `i` the tree filter leaves shown, or -1.
fn shown_child(i: i64) -> i64 {
    var c = nodes[i].first_child;
    while c >= 0 && !nodes[c].visible { c = nodes[c].next; }
    return c;
}

// --- the page ---

// The entry the preview column shows: the selected audio or video row
// when the viewer wants a pane for it, else the audio row still playing
// in an open pane; -1 for no column.
fn preview_row() -> i64 {
    if last_pane_row >= game::ix.entries.len { last_pane_row = -1; }
    var r = Row { kind: -1, ref: -1 };
    if current_row(r) && r.kind == RK_ENTRY && viewer::wants_pane(r.ref) {
        if viewer::is_audio_row(r.ref) { last_pane_row = r.ref; }
        return r.ref;
    }
    if last_pane_row >= 0 && audioplay::is_open() { return last_pane_row; }
    return -1;
}

fn draw(ctx: ui::Context, w: f32, h: f32) {
    audioplay::actions_tick(ctx);
    let pane_row = preview_row();
    let pane_w = if pane_row >= 0 { PANE_W } else { 0.0 };
    let list_w = max(200.0, w - TREE_W - pane_w - (if pane_row >= 0 { 12.0 } else { 6.0 }));
    ui::layout_row_begin(ctx, ui::STATIC, h, if pane_row >= 0 { 3 } else { 2 });
    ui::layout_row_push(ctx, TREE_W);
    if ui::group_begin(ctx, "explorer_tree_pane", ui::WINDOW_NO_SCROLLBAR) {
        draw_tree(ctx, TREE_W, h);
        ui::group_end(ctx);
    }
    ui::layout_row_push(ctx, list_w);
    if ui::group_begin(ctx, "explorer_list_pane", ui::WINDOW_NO_SCROLLBAR) {
        let area = ui::window_get_content_region(ctx);
        draw_list(ctx, list_w, h);
        // ExplorerListFocusBar, over the list's top edge: the list has the keys while the pane plays audio.
        if pane_row >= 0 && viewer::is_audio_row(pane_row) && !audioplay::pane_active { audioplay::focus_bar(ctx, area); }
        ui::group_end(ctx);
    }
    if pane_row >= 0 {
        ui::layout_row_push(ctx, pane_w);
        if ui::group_begin(ctx, "explorer_preview_pane", ui::WINDOW_NO_SCROLLBAR) {
            viewer::preview(ctx, pane_row, pane_w - 8.0, h - 8.0);
            ui::group_end(ctx);
        }
    }
    ui::layout_row_end(ctx);
    // The pane's star and WAV export buttons, handled on the frame they were clicked.
    audioplay::pane_requests();
}
