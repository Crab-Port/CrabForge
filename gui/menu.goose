// The C#'s menus as Fluent drew them (MenuFlyout): the menu bar's menus,
// context menus and their submenus. A Nuklear popup holds a menu's items;
// a popup cannot open another, so a submenu is a window of its own, opened
// while the pointer is over its item and drawn after the main window
// (flyout_begin). Submenu ids are the callers': app 1-9, explorer 10-19,
// audio 20-29, radio 30-39, favorites 40-49.

import std;
import ui;
import gui.gate;
namespace theme;

// Item heights: a menu bar menu's plain item, one with a check, an icon or
// a submenu chevron (their 16 px presenter makes it taller), any context
// menu item (14 px text), a separator.
let MENU_ITEM_H: f32 = 23.0;
let MENU_TALL_H: f32 = 24.0;
let CONTEXT_ITEM_H: f32 = 25.0;
let MENU_SEPARATOR_H: f32 = 9.0;
// The flyout's 1 px edge and 4 px padding, above the items and below.
let MENU_EDGE: f32 = 5.0;
// In an item: the label 4 px in, or 32 after the column of checks and
// icons (a 16 px box 4 px in); a gesture 9 px from the end, 20 further left
// when the menu has a column of chevrons (8 px wide, 8 from the end).
let MENU_TEXT_X: f32 = 4.0;
let MENU_ICON_X: f32 = 32.0;
let MENU_GESTURE_END: f32 = 9.0;
let MENU_CHEVRONS_W: f32 = 20.0;

// The menu being drawn: a context menu's text is 14 px (Fluent's own size;
// the C#'s 12 is its window's and does not reach its context menus), and
// a column of chevrons moves the gestures left.
var menu_big = false;
var menu_chevrons = false;
var menu_layer: i64 = 0;

// The open submenu (0 for none), the item it opened from and its menu's
// kind; whether that item was drawn this frame; where the submenu was
// drawn; a press in it not yet let go; an item of it chosen.
var sub_id: i64 = 0;
var sub_item: ui::Rect;
var sub_big = false;
var sub_shown = false;
var sub_bounds: ui::Rect;
var sub_held = false;
var sub_done = false;
var close_parent = false;
var in_flyout = false;
var flyout_layer: i64 = 0;
// The submenus' window exists (made in the first frame), and was begun this frame.
var flyout_made = false;
var flyout_begun = false;

let FLYOUT_WINDOW = "theme.submenu";

// At the start of each frame, before the main window. Nuklear makes the
// window it creates the active one and gives the main window's context
// menus only to the active window, so a submenu's window made while one is
// open closed it. Made once, first, it stays under nothing that comes later
// and never takes the main window's place; kept alive by flyouts_end.
fn flyouts_begin(ctx: ui::Context) {
    flyout_begun = false;
    if !flyout_made {
        flyouts_end(ctx);
        flyout_made = true;
    }
}

// After the frame's submenus: the window begun empty, 1 px and taking no
// input, when no submenu was drawn in it.
fn flyouts_end(ctx: ui::Context) {
    if flyout_begun { return; }
    flyout_begun = true;
    var st = ui::style(ctx);
    st.window.fixed_background = ui::style_item_color(CLEAR);
    st.window.border = 0.0;
    st.window.padding = float2 { 0.0, 0.0 };
    ui::push_style(ctx, st);
    ui::begin(ctx, FLYOUT_WINDOW, ui::rect(0.0, 0.0, 1.0, 1.0), ui::WINDOW_NO_SCROLLBAR | ui::WINDOW_NO_INPUT);
    ui::end(ctx);
    ui::pop_style(ctx);
}

fn menu_font() -> ui::Font { if menu_big { fonts.menu } else { fonts.text } }
fn menu_bold() -> ui::Font { if menu_big { fonts.menu_bold } else { fonts.bold } }
fn item_h(tall: bool) -> f32 { row_h(menu_big, tall) }

// An item's height in a context menu (`big`) or a menu bar's menu.
fn row_h(big: bool, tall: bool) -> f32 { if big { CONTEXT_ITEM_H } else if tall { MENU_TALL_H } else { MENU_ITEM_H } }

// Fluent's MenuFlyoutPresenterBorderBrush: black, at 25% in the dark theme
// and 14% in the light one (as the C# shows them).
fn transient_border() -> ui::Color { ui::rgba(0, 0, 0, if pal.alt.r == 0 { 0x40 } else { 0x24 }) }

// That edge as it shows over the chrome: for a popup whose Nuklear fill
// lies under its edge (a combo box's drop-down).
fn flyout_edge() -> ui::Color {
    let k = 255 - transient_border().a;
    return ui::rgb(pal.chrome.r * k / 255, pal.chrome.g * k / 255, pal.chrome.b * k / 255);
}

// The flyout's corners (OverlayCornerRadius).
let FLYOUT_RADIUS: f32 = 4.0;

// A flyout's face over `b`: its fill inside the edge, round-cornered. Drawn
// by the menu itself, as Nuklear's popups fill square and paint their
// padding (where the edge lies) after the items.
// Its sides lie in the 1 px padding Nuklear clips away, so the clip is
// opened over them for the face and put back after.
fn flyout_face(ctx: ui::Context, b: ui::Rect) {
    let clip = ui::window_get_content_region(ctx);
    ui::push_scissor(ctx, b);
    edged(ctx, b, FLYOUT_RADIUS, pal.popup, transient_border());
    ui::push_scissor(ctx, clip);
}

// Before a menu's popup is begun (ui::contextual_begin, ui::menu_begin_label):
// Nuklear fills none of it. ui::pop_style after the popup ends.
fn popup_style_begin(ctx: ui::Context) {
    var st = ui::style(ctx);
    st.window.background = CLEAR;
    st.window.fixed_background = ui::style_item_color(CLEAR);
    ui::push_style(ctx, st);
}

// A context menu `size` big that a right-click in `area` opens, as
// ui::contextual_begin with menu_begin; its items follow, then
// context_menu_end.
fn context_menu(ctx: ui::Context, size: float2, area: ui::Rect, chevrons: bool) -> bool {
    popup_style_begin(ctx);
    if !ui::contextual_begin(ctx, 0, size, gate::trigger(ctx, area)) {
        ui::pop_style(ctx);
        return false;
    }
    menu_begin(ctx, true, chevrons);
    return true;
}

fn context_menu_end(ctx: ui::Context) {
    menu_end(ctx);
    ui::contextual_end(ctx);
    ui::pop_style(ctx);
}

// How wide a menu is: its widest label and gesture (0 for none) in its
// font, a column for checks or icons, one for chevrons. Fluent keeps the
// gesture column's 24 px margin even when no item has a gesture.
fn menu_w(label_w: f32, gesture_w: f32, icons: bool, chevrons: bool) -> f32 {
    return 2.0 + (if icons { MENU_ICON_X } else { MENU_TEXT_X }) + label_w + 24.0 + gesture_w
           + (if chevrons { MENU_CHEVRONS_W } else { 0.0 }) + 9.0;
}

// The widest of `labels` in a menu's font (`big` for a context menu).
fn widest(labels: const u8[:][:], big: bool) -> f32 {
    let f = if big { fonts.menu } else { fonts.text };
    var w: f32 = 0.0;
    for l in labels { w = max(w, ui::text_width(f, l)); }
    return w;
}

// A menu's height with `rows` of items and separators.
fn menu_h(rows: f32) -> f32 { rows + 2.0 * MENU_EDGE }

// Inside a menu (`big` for a context menu) that just opened, begun after
// popup_style_begin: its face, rows with no gaps, its place covered for the
// gate. menu_end() before the popup ends.
fn menu_begin(ctx: ui::Context, big: bool, chevrons: bool) {
    menu_big = big;
    menu_chevrons = chevrons;
    var st = ui::style(ctx);
    st.window.spacing = float2 { 0.0, 0.0 };
    ui::push_style(ctx, st);
    menu_layer = gate::enter_popup(ctx);
    flyout_face(ctx, ui::window_get_bounds(ctx));
    // An item of its submenu was chosen last frame: the whole menu closes, as Fluent's does.
    if close_parent {
        close_parent = false;
        close_menu(ctx);
    }
}

// The open menu closes: a context menu is a Nuklear contextual, a menu bar's a menu.
fn close_menu(ctx: ui::Context) { if menu_big { ui::contextual_close(ctx); } else { ui::menu_close(ctx); } }

// The padding under the last item (a growing popup ends at its last row).
fn menu_end(ctx: ui::Context) {
    ui::layout_row_dynamic(ctx, MENU_EDGE - 1.0, 1);
    ui::spacing(ctx, 1);
    gate::leave(menu_layer);
    ui::pop_style(ctx);
}

// The next row of the menu, `tall` or not: ListLow under the pointer or
// while `lit` (its submenu open), ListMedium pressed. Hovering an item
// closes another's submenu, as Fluent does.
fn menu_row(ctx: ui::Context, tall: bool, lit: bool) -> ui::Rect, Press {
    ui::layout_row_dynamic(ctx, item_h(tall), 1);
    let state, r = ui::widget(ctx);
    if state == ui::WIDGET_INVALID { return r, Press { over: false, down: false, click: false }; }
    let p = press(ctx, r, state == ui::WIDGET_VALID);
    if p.down { ui::fill_rect(ctx, r, 0.0, base(BASE_LOW)); }
    else if p.over || lit { ui::fill_rect(ctx, r, 0.0, base(LIST_LOW)); }
    if p.over && !lit && !in_flyout { flyout_close(); }
    return r, p;
}

// A clicked item closes its menu (and its submenu's menu).
fn menu_chosen(ctx: ui::Context) {
    if in_flyout { sub_done = true; } else { close_menu(ctx); }
}

// A label or gesture in item `r`: Fluent's item padding puts its text a
// pixel above the middle.
fn menu_text(ctx: ui::Context, x: f32, r: ui::Rect, text: const u8[:], f: ui::Font, color: ui::Color) {
    text_at(ctx, x, ui::rect(r.x, r.y - 1.0, r.w, r.h), text, f, color);
}

fn menu_label(ctx: ui::Context, r: ui::Rect, label: const u8[:], icons: bool, f: ui::Font, color: ui::Color) {
    menu_text(ctx, r.x + (if icons { MENU_ICON_X } else { MENU_TEXT_X }), r, label, f, color);
}

// A menu item with its gesture (or none), the label after the column of
// checks and icons when `icons`; true when clicked.
fn menu_item(ctx: ui::Context, label: const u8[:], gesture: const u8[:], icons: bool) -> bool {
    return menu_item_in(ctx, label, gesture, icons, menu_font());
}

// menu_item in `f` (a context menu's Open is semibold: menu_bold()).
fn menu_item_in(ctx: ui::Context, label: const u8[:], gesture: const u8[:], icons: bool, f: ui::Font) -> bool {
    let r, p = menu_row(ctx, false, false);
    if r.w <= 0.0 { return false; }
    menu_label(ctx, r, label, icons, f, pal.text);
    if gesture.len > 0 {
        let end = r.x + r.w - MENU_GESTURE_END - (if menu_chevrons { MENU_CHEVRONS_W } else { 0.0 });
        menu_text(ctx, end - ui::text_width(menu_font(), gesture), r, gesture, menu_font(), base(BASE_MEDIUM));
    }
    if p.click { menu_chosen(ctx); }
    return p.click;
}

// A check item (ToggleType CheckBox): the tick in the column of checks when `on`.
fn menu_check(ctx: ui::Context, label: const u8[:], on: bool) -> bool {
    let r, p = menu_row(ctx, true, false);
    if r.w <= 0.0 { return false; }
    if on { tick(ctx, r.x + 4.0, r.y + (r.h - 16.0) * 0.5, 16.0, pal.text); }
    menu_label(ctx, r, label, true, menu_font(), pal.text);
    if p.click { menu_chosen(ctx); }
    return p.click;
}

// A radio item (ToggleType Radio): a dot in the column of checks when `on`.
fn menu_radio(ctx: ui::Context, label: const u8[:], on: bool) -> bool {
    let r, p = menu_row(ctx, true, false);
    if r.w <= 0.0 { return false; }
    if on { ui::fill_circle(ctx, ui::rect(r.x + 8.0, r.y + r.h * 0.5 - 4.0, 8.0, 8.0), pal.text); }
    menu_label(ctx, r, label, true, menu_font(), pal.text);
    if p.click { menu_chosen(ctx); }
    return p.click;
}

// An item with a colour swatch in the column of icons (Set Color's).
fn menu_swatch(ctx: ui::Context, label: const u8[:], color: ui::Color) -> bool {
    let r, p = menu_row(ctx, true, false);
    if r.w <= 0.0 { return false; }
    ui::fill_rect(ctx, ui::rect(r.x + 7.0, r.y + (r.h - 10.0) * 0.5, 10.0, 10.0), 2.0, color);
    menu_label(ctx, r, label, true, menu_font(), pal.text);
    if p.click { menu_chosen(ctx); }
    return p.click;
}

// An item that cannot be chosen now: its label at BaseMediumLow.
fn menu_disabled(ctx: ui::Context, label: const u8[:], icons: bool) {
    ui::layout_row_dynamic(ctx, item_h(false), 1);
    let state, r = ui::widget(ctx);
    if state == ui::WIDGET_INVALID { return; }
    menu_label(ctx, r, label, icons, menu_font(), base(BASE_MEDIUM_LOW));
}

// Fluent's separator: a BaseMediumLow line through a 9 px row, 12 px in.
fn menu_separator(ctx: ui::Context) {
    ui::layout_row_dynamic(ctx, MENU_SEPARATOR_H, 1);
    let state, r = ui::widget(ctx);
    if state == ui::WIDGET_INVALID { return; }
    ui::fill_rect(ctx, ui::rect(r.x + 12.0, r.y + 4.0, r.w - 24.0, 1.0), 0.0, base(BASE_MEDIUM_LOW));
}

// An item opening submenu `id` to its right while the pointer is over it.
fn submenu_item(ctx: ui::Context, id: i64, label: const u8[:], icons: bool) {
    let r, p = menu_row(ctx, true, sub_id == id);
    if r.w <= 0.0 { return; }
    // The item as far as its menu's edge, which the submenu overlaps.
    let b = ui::window_get_bounds(ctx);
    let item = ui::rect(r.x, r.y, b.x + b.w - r.x, r.h);
    if p.over || p.click { flyout_open(id, item); }
    if sub_id == id {
        sub_item = item;
        sub_shown = true;
    }
    menu_label(ctx, r, label, icons, menu_font(), pal.text);
    // MenuItemChevronPathData, 7 by 14, 9 px from the flyout's edge (the
    // stroke's points fall on whole pixels).
    let x = r.x + r.w - 16.0;
    let cy = floor(r.y + r.h * 0.5);
    let pts: float2[3] = [float2 { x + 1.0, cy - 7.0 }, float2 { x + 7.0, cy }, float2 { x + 1.0, cy + 7.0 }];
    ui::stroke_polyline(ctx, pts, 1.0, pal.text);
}

fn flyout_open(id: i64, item: ui::Rect) {
    if sub_id != id { sub_held = false; }
    sub_id = id;
    sub_item = item;
    sub_big = menu_big;
    sub_shown = true;
}

fn flyout_close() {
    sub_id = 0;
    sub_held = false;
}

// After the main window: submenu `id`, `w` by `h` (menu_w, menu_h), when
// it is open, over its item's menu with its top at the item's. Its items
// are menu_item and the rest, as in a menu; flyout_end() after them.
fn flyout_begin(ctx: ui::Context, id: i64, w: f32, h: f32) -> bool {
    if sub_id != id { return false; }
    if gate::went_down(ctx, ui::BUTTON_LEFT) && gate::inside(sub_bounds, gate::mouse(ctx)) { sub_held = true; }
    // Its menu closed (a click elsewhere, an item chosen): so does it, unless
    // that was a press in it, which it still sees through to the release.
    if !sub_shown && !sub_held {
        flyout_close();
        return false;
    }
    sub_shown = false;
    sub_bounds = ui::rect(sub_item.x + sub_item.w - 5.0, sub_item.y, w, h);
    menu_big = sub_big;
    menu_chevrons = false;
    var st = ui::style(ctx);
    st.window.padding = float2 { 1.0, MENU_EDGE };
    st.window.spacing = float2 { 0.0, 0.0 };
    st.window.border = 0.0;
    st.window.fixed_background = ui::style_item_color(CLEAR);
    ui::push_style(ctx, st);
    flyout_layer = gate::enter(gate::MENU);
    flyout_begun = true;
    if !ui::begin(ctx, FLYOUT_WINDOW, sub_bounds, ui::WINDOW_NO_SCROLLBAR) {
        ui::end(ctx);
        gate::leave(flyout_layer);
        ui::pop_style(ctx);
        return false;
    }
    gate::cover(sub_bounds);
    flyout_face(ctx, sub_bounds);
    in_flyout = true;
    return true;
}

// A press in the submenu ends with its release: its item has acted on it.
fn flyout_end(ctx: ui::Context) {
    in_flyout = false;
    ui::end(ctx);
    gate::leave(flyout_layer);
    ui::pop_style(ctx);
    if sub_done || (sub_held && !ui::input_is_mouse_down(ctx, ui::BUTTON_LEFT)) { flyout_close(); }
    if sub_done { close_parent = true; }
    sub_done = false;
}

// A check mark in the `w` square at (x, y), as Fluent draws a checked menu
// item's: two 2 px strokes meeting 5 in from the left, 14 down.
fn tick(ctx: ui::Context, x: f32, y: f32, w: f32, color: ui::Color) {
    let k = w / 16.0;
    let pts: float2[3] = [float2 { x, y + 9.0 * k }, float2 { x + 5.0 * k, y + 14.0 * k }, float2 { x + 16.0 * k, y + 3.0 * k }];
    ui::stroke_polyline(ctx, pts, 2.0 * k, color);
}
