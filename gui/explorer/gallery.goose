// The Explorer's Gallery view (GalleryList): the rows as cards, each a
// thumbnail (or the file's glyph) over its name, type and dimensions,
// laid out in as many columns as fit, only the card rows in view drawn.

import std;
import vec;
import ui;
import gui.gate;
import gui.theme;
import core.world.ordinal;
import core.index.asset_category;
import gui.dialogs.common;
import gui.viewer.viewer;
import gui.viewer.thumbs;
import gui.explorer.widgets;
import gui.explorer.tree;
import gui.explorer.textures;
import gui.explorer.rows;
import gui.explorer.state;
import gui.explorer.actions;
import gui.audio.pane;
namespace explorer;

let GALLERY_ID = "explorer_gallery";
// The thumbnail panel's backdrop and checkerboard (RfCheckerboard), the
// same in both themes as in the original.
let PANEL_COLOR: u32 = 0x1a1a1d;
let CHECKER_LIGHT: u32 = 0x26262a;
let CHECKER_DARK: u32 = 0x34343a;

var gallery = false;
var tile_size: f32 = 148.0;
var show_alpha = true;
var gallery_cols: i64 = 1;

// Navigate's view choice: textures show as a gallery, audio, video, text
// and shaders as a list; other places keep the current view.
fn choose_view(node: i64) {
    let n = nodes[node];
    let c = n.category;
    if n.kind == NK_TEXTURE_STORE || c == world::ord(index::Category.TextureDicts) { gallery = true; return; }
    let list_only = c == world::ord(index::Category.Audio) || c == world::ord(index::Category.Video) ||
                    c == world::ord(index::Category.Configs) || c == world::ord(index::Category.UiText) ||
                    c == world::ord(index::Category.Shaders);
    if list_only { gallery = false; }
}

// A card (Border.gallery-card, tile_size wide): its 1 px edge and 1 px
// padding, the tile_size-high thumbnail panel, then the name (11 px mono)
// and the type row (10 px) 2 apart, 5 px above and below them.
let CARD_TEXT_H: f32 = 28.0;

fn card_h() -> f32 { 2.0 + tile_size + 5.0 + CARD_TEXT_H + 5.0 + 2.0 }

// The pitch of a card row (the cards' 4 px margins either side), whole
// units so the list view and the layout agree.
fn gallery_row_h() -> i64 { (card_h() + 8.0) as! i64 }

// UpdateGalleryColumns.
fn columns_for(width: f32) -> i64 { max(1, ((width - 20.0) / (tile_size + 10.0)) as! i64) }

// The thumbnail of a row on screen, asked for on the first call (RequestThumbnail).
fn thumb_of(r: Row) -> ui::Image, bool {
    if r.kind == RK_ENTRY { return viewer::thumb_entry(r.ref); }
    if r.kind == RK_TEXTURE {
        let s = store_of_texture(r.ref);
        if s >= 0 { return viewer::thumb_texture(store_path(tex_stores[s]), textures[r.ref]); }
    }
    return ui::Image {}, false;
}

fn checkerboard(ctx: ui::Context, r: ui::Rect) {
    ui::fill_rect(ctx, r, 0.0, theme::hex(CHECKER_LIGHT));
    let dark = theme::hex(CHECKER_DARK);
    var y: f32 = 0.0;
    var row = 0;
    while y < r.h {
        var x: f32 = if row % 2 == 0 { 0.0 } else { 8.0 };
        while x < r.w {
            ui::fill_rect(ctx, ui::rect(r.x + x, r.y + y, min(8.0, r.w - x), min(8.0, r.h - y)), 0.0, dark);
            x += 16.0;
        }
        y += 8.0;
        row++;
    }
}

// DimensionsText: a texture's size in pixels, else the size text.
fn dimensions(out: u8[>..]&, r: Row) {
    if r.kind == RK_TEXTURE { let t = textures[r.ref]; format(out, t.width, "x", t.height); return; }
    row_size_text(out, r);
}

// A card: RfCard with a 1 px RfBorder edge (RfSubtle under the pointer, a
// 2 px RfAccent one selected), the tag colour's 3 px bar, the panel
// (#1A1A1D, the checkerboard when Alpha is on) with the thumbnail 4 px in
// or the 28 px glyph, then the name and, under it, the type and the
// dimensions right-aligned, 6 px in.
fn draw_card(ctx: ui::Context, card: ui::Rect, k: i64, valid: bool) {
    let row = rows[k];
    let t = row_tags(row);
    let is_selected = k < selected.len && selected[k];
    let hovered = valid && gate::hovering(ctx, card);
    let edge = if is_selected { theme::pal.accent } else if hovered { theme::pal.subtle } else { theme::pal.border };
    theme::edged(ctx, card, 4.0, theme::pal.card, edge);
    if is_selected { theme::edged(ctx, ui::rect(card.x + 1.0, card.y + 1.0, card.w - 2.0, card.h - 2.0), 3.0, theme::CLEAR, edge); }
    let x = card.x + 2.0;
    let w = card.w - 4.0;
    var y = card.y + 2.0;
    if t.color.len > 0 {
        ui::fill_rect(ctx, ui::rect(x, y, w, 3.0), 0.0, hex_color(t.color, 255));
        y += 3.0;
    }
    let panel = ui::rect(x, y, w, tile_size);
    ui::fill_rect(ctx, panel, 0.0, theme::hex(PANEL_COLOR));
    if show_alpha { checkerboard(ctx, panel); }
    let img, has = thumb_of(row);
    if has && img.w > 0 && img.h > 0 {
        let scale = min((panel.w - 8.0) / img.w, (panel.h - 8.0) / img.h);
        let iw = img.w * scale;
        let ih = img.h * scale;
        ui::draw_image(ctx, ui::rect(panel.x + (panel.w - iw) / 2.0, panel.y + (panel.h - ih) / 2.0, iw, ih), img, ui::rgb(255, 255, 255));
    } else {
        let f = theme::fonts.icon_big;
        let glyph = row_glyph(row);
        theme::text_at(ctx, panel.x + (panel.w - ui::text_width(f, glyph)) / 2.0, panel, glyph, f, theme::pal.file_glyph);
    }
    y += tile_size + 5.0;
    var name: u8[>..] = [];
    row_display(name, row, t);
    text_in(ctx, ui::rect(x + 6.0, y, w - 12.0, 14.0), name, theme::fonts.mono, theme::pal.text, false);
    y += 16.0;
    var dims: u8[>..] = [];
    dimensions(dims, row);
    let dw = ui::text_width(theme::fonts.mono_tiny, dims);
    text_in(ctx, ui::rect(x + w - 6.0 - dw - 1.0, y, dw + 1.0, 12.0), dims, theme::fonts.mono_tiny, theme::pal.subtle, false);
    var kind: u8[>..] = [];
    row_type(kind, row);
    text_in(ctx, ui::rect(x + 6.0, y, w - 12.0 - 6.0 - dw, 12.0), kind, theme::fonts.tiny, theme::pal.subtle, false);
    if !valid { return; }
    if hovered && gate::pressed(ctx, ui::BUTTON_LEFT) { select_only(k); }
    if gate::click_in(ctx, ui::BUTTON_DOUBLE, card) { open_later(row); }
}

fn scroll_gallery_to(ctx: ui::Context, area: ui::Rect) {
    if scroll_to < 0 { return; }
    let pitch = gallery_row_h();
    let top = (scroll_to / gallery_cols) * pitch;
    let s = ui::group_get_scroll(ctx, GALLERY_ID);
    let view_h = area.h - 12.0;
    // Scroll offsets are whole units; the fraction of a pixel is dropped.
    if top < s.y { ui::group_set_scroll(ctx, GALLERY_ID, 0, top); }
    else if top + pitch > s.y + view_h { ui::group_set_scroll(ctx, GALLERY_ID, 0, (top + pitch - view_h) as! i64); }
    scroll_to = -1;
}

// A press in the file list or the gallery gives the keys back to it from the
// audio pane (the C#'s PointerPressed, SetAudioPaneActive(false)).
fn take_keys_on_press(ctx: ui::Context, area: ui::Rect) {
    if gate::click_down_in(ctx, ui::BUTTON_LEFT, area) || gate::click_down_in(ctx, ui::BUTTON_RIGHT, area) {
        audioplay::pane_active = false;
    }
}

// GalleryList: 6 px in from its edges, a row of cards per line, each card
// 4 px in from its place.
fn draw_gallery(ctx: ui::Context, h: f32) {
    ui::layout_row_dynamic(ctx, h, 1);
    let area = ui::widget_bounds(ctx);
    take_keys_on_press(ctx, area);
    gallery_cols = columns_for(area.w);
    scroll_gallery_to(ctx, area);
    let row_h = gallery_row_h();
    let card_rows = (rows.len + gallery_cols - 1) / gallery_cols;
    var st = ui::style(ctx);
    st.window.spacing.y = 0.0;
    st.window.group_padding = float2 { 6.0, 6.0 };
    ui::push_style(ctx, st);
    let view, open = ui::list_view_begin(ctx, GALLERY_ID, 0, row_h, card_rows);
    if !open {
        ui::pop_style(ctx);
        return;
    }
    for g in view.begin..view.end {
        ui::layout_row_dynamic(ctx, row_h, 1);
        let state, r = ui::widget(ctx);
        if state == ui::WIDGET_INVALID { continue; }
        for c in gallery_cols {
            let k = g * gallery_cols + c;
            if k >= rows.len { break; }
            let card = ui::rect(r.x + 4.0 + c * (tile_size + 8.0), r.y + 4.0, tile_size, card_h());
            draw_card(ctx, card, k, state == ui::WIDGET_VALID);
        }
    }
    ui::list_view_end(ctx);
    ui::pop_style(ctx);
}
