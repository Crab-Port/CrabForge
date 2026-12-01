// PresetsDialog: the saved presets on the left, the one being edited on
// the right; a key combination saves at once when the preset is complete.

import std;
import gfx;
import ui;
import gui.theme;
import gui.stores.textmap;
import gui.stores.keys;
import gui.stores.presets;
import gui.gate;
import gui.dialogs.common;
import gui.dialogs.keybindings;
namespace dialogs;

var pd_selected: i64 = -1;
var pd_editing: u8[..64];
var pd_name: u8[..256];
var pd_rename: u8[..256];
// 0 keep current, 1 clear, 2.. a color of stores::COLOR_HEXES.
var pd_color: i64 = 0;
var pd_keybind: u8[..64];
var pd_capturing = false;
var pd_error: u8[..128];

fn open_presets() {
    open(PRESETS);
    if stores::presets.len > 0 { load_preset(0); } else { new_preset(); }
    // The C# focused the name box from its constructor, before the window
    // was shown, which focuses nothing: it opens with no box focused.
    fresh = false;
}

fn new_preset() {
    pd_capturing = false;
    pd_selected = -1;
    pd_editing.clear();
    pd_name.clear();
    pd_rename.clear();
    pd_color = 0;
    pd_keybind.clear();
    pd_error.clear();
    fresh = true;
}

fn color_value(i: i64) -> const u8[:] {
    if i == 1 { return stores::CLEAR_COLOR_TOKEN; }
    if i >= 2 { return stores::COLOR_HEXES[i - 2]; }
    return "";
}

fn load_preset(i: i64) {
    let p = stores::presets[i];
    pd_capturing = false;
    pd_selected = i;
    pd_editing.clear();
    pd_editing.append(p.id);
    set_text(pd_name, p.name);
    set_text(pd_rename, p.rename);
    pd_keybind.clear();
    pd_keybind.append(p.keybind);
    pd_color = 0;
    for k in 1..stores::COLOR_HEXES.len + 2 { if stores::eq_ci(color_value(k), p.color) { pd_color = k; } }
    pd_error.clear();
}

fn save_preset(quiet: bool) {
    let name = trim(pd_name);
    if name.len == 0 { if !quiet { pd_error.clear(); pd_error.append("Please enter a preset name."); } return; }
    let rename = trim(pd_rename);
    let color = color_value(pd_color);
    if rename.len == 0 && color.len == 0 {
        if !quiet { pd_error.clear(); pd_error.append("Choose a rename pattern, a color action, or both."); }
        return;
    }
    let id = if pd_editing.len > 0 { str(pd_editing) } else { stores::new_preset_id() };
    stores::add_or_update_preset(stores::preset(id, name, rename, color, pd_keybind));
    pd_editing.clear();
    pd_editing.append(id);
    pd_error.clear();
    pd_selected = stores::preset_index(id);
}

// The combination pressed this frame, formatted as presets store it.
fn pressed_combo() -> u8[>..] {
    var out: u8[>..] = [];
    for e in gfx::events() {
        if e.kind != gfx::EVENT_KEY || !e.down || e.repeat { continue; }
        let name = gfx::key_name(e.scancode);
        if name.len == 0 || stores::is_modifier_key(name) { continue; }
        let m = e.mods;
        return stores::format_keybind(stores::avalonia_key(name), (m & gfx::MOD_CTRL) != 0, (m & gfx::MOD_ALT) != 0, (m & gfx::MOD_SHIFT) != 0);
    }
    return out;
}

fn color_label(i: i64) -> const u8[:] {
    if i == 0 { return "Keep Current"; }
    if i == 1 { return "Clear Color"; }
    return stores::COLOR_NAMES[i - 2];
}

// PresetColorOption.HasSwatch: a color of its own, not keep or clear.
fn color_swatch(i: i64) -> const u8[:] { if i >= 2 { stores::COLOR_HEXES[i - 2] } else { "" } }

// The saved presets, each a ListBoxItem (padding 4,2) holding a DockPanel
// (Margin 4,3): the color square, the keybind chip at the right, the name.
fn preset_list(ctx: ui::Context, h: f32) {
    let row_h = ui::info(theme::fonts.text).height + 10.0;
    var st = ui::style(ctx);
    st.window.group_padding = float2 { 1.0, 1.0 };
    st.window.spacing = float2 { 0.0, 0.0 };
    ui::push_style(ctx, st);
    let fits = stores::presets.len * row_h <= h - 2.0;
    if ui::group_begin(ctx, "preset_list", if fits { ui::WINDOW_NO_SCROLLBAR } else { 0 }) {
        for p, i in stores::presets {
            ui::layout_row_dynamic(ctx, row_h, 1);
            let state, r = ui::widget(ctx);
            if state == ui::WIDGET_INVALID { continue; }
            let live = state == ui::WIDGET_VALID;
            theme::row_fill(ctx, r, pd_selected == i, live && gate::hovering(ctx, r), false);
            var x = r.x + 8.0;
            var right = r.x + r.w - 8.0;
            let hex = stores::color_swatch_hex(p);
            if hex.len > 0 {
                ui::fill_rect(ctx, ui::rect(x, r.y + (r.h - 10.0) * 0.5, 10.0, 10.0), 2.0, ui::rgb_hex(hex));
                x += 18.0;
            }
            if p.keybind.len > 0 {
                let f = theme::fonts.mono;
                let cw = ui::text_width(f, p.keybind) + 12.0;
                let ch = ui::info(f).height + 2.0;
                let chip = ui::rect(right - cw, r.y + (r.h - ch) * 0.5, cw, ch);
                theme::edged(ctx, chip, 3.0, theme::pal.chrome, theme::pal.border);
                theme::text_at(ctx, chip.x + 6.0, chip, p.keybind, f, theme::pal.text);
                right = chip.x - 6.0;
            }
            var name: u8[>..] = [];
            fit_text(name, theme::fonts.text, p.name, right - x);
            theme::text_at(ctx, x, r, name, theme::fonts.text, theme::pal.text);
            if live && gate::click_in(ctx, ui::BUTTON_LEFT, r) && pd_selected != i { load_preset(i); }
        }
        ui::group_end(ctx);
    }
    ui::pop_style(ctx);
}

// A label (12 px, subtle) over its control, Spacing 4; `y` moves past both.
fn labelled(ctx: ui::Context, x: f32, y: f32&, w: f32, label: const u8[:], control_h: f32) {
    let lh = text_h(theme::fonts.text);
    ui::layout_space_push(ctx, ui::rect(x, y, w, lh));
    text(ctx, label, theme::fonts.text, theme::pal.subtle);
    y += lh + 4.0;
    ui::layout_space_push(ctx, ui::rect(x, y, w, control_h));
}

// PresetsDialog.axaml: 660 by 430; a 230 px column (Margin 0,0,12,0) with
// the list over New Preset and Delete, and the editor card (RfCard,
// CornerRadius 6, Padding 14) with Close and Save Preset at its bottom.
fn draw_presets(ctx: ui::Context, w: f32, h: f32) {
    let dw: f32 = 660.0;
    let dh: f32 = 430.0;
    if !begin_fixed(ctx, "Rename & Color Presets", w, h, dw, dh) { pd_capturing = false; end_closed(ctx); return; }
    var esc_used = false;
    if pd_capturing {
        if escape() { pd_capturing = false; esc_used = true; }
        else {
            let combo = pressed_combo();
            if combo.len > 0 { pd_keybind.clear(); pd_keybind.append(combo[..min(combo.len, 64)]); pd_capturing = false; save_preset(true); }
        }
    }
    let m: f32 = 16.0;
    let inner_h = dh - 2.0 * m;
    gap(ctx, m);
    ui::layout_space_begin(ctx, ui::STATIC, inner_h, 40);
    // The left column.
    let col_w: f32 = 230.0 - 12.0;
    let bold = theme::fonts.bold;
    let head_h = text_h(bold);
    ui::layout_space_push(ctx, ui::rect(m, 0.0, col_w, head_h));
    text(ctx, "Saved Presets", bold, theme::pal.text);
    let btn_h = theme::DIALOG.h;
    let list_y = head_h + 6.0;
    let list_h = inner_h - btn_h - 8.0 - list_y;
    ui::layout_space_push(ctx, ui::rect(m, list_y, col_w, list_h));
    preset_list(ctx, list_h);
    ui::layout_space_push(ctx, ui::rect(m, list_y, col_w, list_h));
    outline(ctx);
    let new_w = dialog_w("New Preset");
    ui::layout_space_push(ctx, ui::rect(m, inner_h - btn_h, new_w, btn_h));
    if theme::dialog_button(ctx, "New Preset", true) { new_preset(); }
    ui::layout_space_push(ctx, ui::rect(m + new_w + 6.0, inner_h - btn_h, dialog_w("Delete"), btn_h));
    if theme::dialog_button(ctx, "Delete", pd_selected >= 0) && pd_selected >= 0 {
        stores::delete_preset(stores::presets[pd_selected].id);
        if stores::presets.len > 0 { load_preset(0); } else { new_preset(); }
    }
    // The editor card.
    let cx = m + 230.0;
    let cw = dw - m - cx;
    ui::layout_space_push(ctx, ui::rect(cx, 0.0, cw, inner_h));
    card(ctx, theme::pal.card, 6.0);
    let x = cx + 15.0;
    let ew = cw - 30.0;
    var y: f32 = 15.0;
    let title = theme::fonts.semibold15;
    ui::layout_space_push(ctx, ui::rect(x, y, ew, text_h(title)));
    text(ctx, "Preset Settings", title, theme::pal.text);
    y += text_h(title) + 10.0;
    labelled(ctx, x, y, ew, "Preset Name", 24.0);
    field(ctx, pd_name, "e.g. Weapon Texture, Tested OK, Discard");
    y += 24.0 + 10.0;
    labelled(ctx, x, y, ew, "Rename To (optional)", 24.0);
    theme::field(ctx, pd_rename, "Leave blank to keep names; multi-select appends (1), (2), ...", false, ui::EDIT_FIELD);
    y += 24.0 + 10.0;
    labelled(ctx, x, y, ew, "Color Tag", 24.0);
    let n = stores::COLOR_HEXES.len + 2;
    let open, box = combo_open(ctx, n);
    if open {
        let outer = combo_items_begin(ctx);
        for k in n { if combo_entry(ctx, color_label(k), color_swatch(k)) { pd_color = k; } }
        combo_close(ctx, outer);
    }
    combo_face(ctx, box, color_label(pd_color), color_swatch(pd_color));
    y += 24.0 + 10.0;
    labelled(ctx, x, y, ew, "Keybind (press in Explorer / Favorites)", 26.0);
    let clear_w = theme::button_w(theme::COMPACT, "", "Clear");
    ui::layout_space_push(ctx, ui::rect(x, y + 0.5, ew - clear_w - 6.0, PLAIN.h));
    let key_text = if pd_capturing { str("Press a key combo (Esc to cancel)...") }
                   else if pd_keybind.len == 0 { str("None (click to set)") } else { str(pd_keybind) };
    if plain_button(ctx, key_text, true) { pd_capturing = true; }
    ui::layout_space_push(ctx, ui::rect(x + ew - clear_w, y, clear_w, 26.0));
    if theme::compact(ctx, "", "Clear", "", true) { pd_capturing = false; pd_keybind.clear(); save_preset(true); }
    y += 26.0 + 10.0;
    if pd_error.len > 0 {
        let f = theme::fonts.text;
        let eh = wrapped_h(f, pd_error, ew, LINE_H);
        ui::layout_space_push(ctx, ui::rect(x, y, ew, eh));
        wrapped(ctx, pd_error, f, theme::hex(RED), LINE_H);
    }
    let save_w = dialog_w("Save Preset");
    let close_w = dialog_w("Close");
    let by = inner_h - 15.0 - btn_h;
    ui::layout_space_push(ctx, ui::rect(x + ew - save_w - 8.0 - close_w, by, close_w, btn_h));
    let closing = theme::dialog_button(ctx, "Close", true);
    ui::layout_space_push(ctx, ui::rect(x + ew - save_w, by, save_w, btn_h));
    if accent_button(ctx, "Save Preset") { save_preset(false); }
    ui::layout_space_end(ctx);
    if closing || (escape() && !esc_used && !pd_capturing) { pd_capturing = false; close(ctx); }
    end(ctx);
}
