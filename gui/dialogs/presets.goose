// PresetsDialog: the saved presets on the left, the one being edited on
// the right; a key combination saves at once when the preset is complete.

import std;
import gfx;
import ui;
import gui.theme;
import gui.stores.textmap;
import gui.stores.keys;
import gui.stores.presets;
import gui.dialogs.common;
import gui.dialogs.keybindings;
namespace dialogs;

var pd_selected: i64 = -1;
var pd_editing: u8[..64];
var pd_name: u8[..512];
var pd_rename: u8[..512];
// 0 keep current, 1 clear, 2.. a color of stores::COLOR_HEXES.
var pd_color: i64 = 0;
var pd_keybind: u8[..64];
var pd_capturing = false;
var pd_error: u8[..128];

fn open_presets() {
    open(PRESETS);
    if stores::presets.len > 0 { load_preset(0); } else { new_preset(); }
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

fn draw_presets(ctx: ui::Context, w: f32, h: f32) {
    let dw: f32 = 660.0;
    let dh: f32 = 430.0;
    if !begin(ctx, "Rename & Color Presets", w, h, dw, dh + 20.0) { active = NONE; pd_capturing = false; return; }
    var esc_used = false;
    if pd_capturing {
        if escape() { pd_capturing = false; esc_used = true; }
        else {
            let combo = pressed_combo();
            if combo.len > 0 { pd_keybind.clear(); pd_keybind.append(combo[..min(combo.len, 64)]); pd_capturing = false; save_preset(true); }
        }
    }
    let list_w: f32 = 230.0;
    let edit_w = dw - list_w - 40.0;
    ui::layout_row_begin(ctx, ui::STATIC, dh - 60.0, 2);
    ui::layout_row_push(ctx, list_w);
    if ui::group_begin(ctx, "preset_list_pane", ui::WINDOW_NO_SCROLLBAR) {
        ui::layout_row_dynamic(ctx, 20.0, 1);
        bold(ctx, "Saved Presets");
        ui::layout_row_dynamic(ctx, dh - 140.0, 1);
        if ui::group_begin(ctx, "preset_list", ui::WINDOW_BORDER) {
            for p, i in stores::presets {
                ui::layout_row_template_begin(ctx, 22.0);
                ui::layout_row_template_push_static(ctx, 12.0);
                ui::layout_row_template_push_dynamic(ctx);
                ui::layout_row_template_push_static(ctx, 52.0);
                ui::layout_row_template_end(ctx);
                swatch_dot(ctx, stores::color_swatch_hex(p));
                if ui::select_label(ctx, p.name, ui::TEXT_LEFT, pd_selected == i) && pd_selected != i { load_preset(i); }
                ui::style_push_font(ctx, theme::fonts.mono);
                ui::label_colored(ctx, p.keybind, ui::TEXT_RIGHT, theme::pal.subtle);
                ui::style_pop_font(ctx);
            }
            ui::group_end(ctx);
        }
        ui::layout_row_dynamic(ctx, 28.0, 2);
        if ui::button_label(ctx, "New Preset") { new_preset(); }
        if pd_selected < 0 { ui::widget_disable_begin(ctx); }
        if ui::button_label(ctx, "Delete") && pd_selected >= 0 {
            stores::delete_preset(stores::presets[pd_selected].id);
            if stores::presets.len > 0 { load_preset(0); } else { new_preset(); }
        }
        if pd_selected < 0 { ui::widget_disable_end(ctx); }
        ui::group_end(ctx);
    }
    ui::layout_row_push(ctx, edit_w);
    if ui::group_begin(ctx, "preset_editor", ui::WINDOW_BORDER | ui::WINDOW_NO_SCROLLBAR) {
        ui::layout_row_dynamic(ctx, 24.0, 1);
        ui::style_push_font(ctx, theme::fonts.title);
        ui::label(ctx, "Preset Settings", ui::TEXT_LEFT);
        ui::style_pop_font(ctx);
        ui::layout_row_dynamic(ctx, 18.0, 1);
        subtle(ctx, "Preset Name");
        ui::layout_row_dynamic(ctx, 28.0, 1);
        field(ctx, pd_name);
        ui::layout_row_dynamic(ctx, 18.0, 1);
        subtle(ctx, "Rename To (optional, multi-select appends (1), (2), ...)");
        ui::layout_row_dynamic(ctx, 28.0, 1);
        ui::edit_string(ctx, ui::EDIT_FIELD, pd_rename, ui::FILTER_DEFAULT);
        ui::layout_row_dynamic(ctx, 18.0, 1);
        subtle(ctx, "Color Tag");
        // A combo box cannot open inside a popup: the choices are laid out instead.
        ui::layout_row_static(ctx, 22.0, 110, 2);
        if ui::option_label(ctx, "Keep Current", pd_color == 0) { pd_color = 0; }
        if ui::option_label(ctx, "Clear Color", pd_color == 1) { pd_color = 1; }
        ui::layout_row_begin(ctx, ui::STATIC, 22.0, stores::COLOR_HEXES.len + 1);
        for hex, i in stores::COLOR_HEXES {
            ui::layout_row_push(ctx, 22.0);
            let r = ui::widget_bounds(ctx);
            if ui::widget_is_hovered(ctx) { ui::tooltip(ctx, stores::COLOR_NAMES[i]); }
            if swatch(ctx, hex) { pd_color = i + 2; }
            if pd_color == i + 2 { ui::stroke_rect(ctx, ui::rect(r.x - 2.0, r.y - 2.0, r.w + 4.0, r.h + 4.0), 3.0, 2.0, theme::pal.text); }
        }
        ui::layout_row_push(ctx, 90.0);
        ui::label_colored(ctx, if pd_color >= 2 { color_label(pd_color) } else { "" }, ui::TEXT_LEFT, theme::pal.subtle);
        ui::layout_row_end(ctx);
        ui::layout_row_dynamic(ctx, 18.0, 1);
        subtle(ctx, "Keybind (press in Explorer / Favorites)");
        ui::layout_row_begin(ctx, ui::STATIC, 28.0, 2);
        ui::layout_row_push(ctx, edit_w - 100.0);
        let key_text = if pd_capturing { str("Press a key combo (Esc to cancel)...") }
                       else if pd_keybind.len == 0 { str("None (click to set)") } else { str(pd_keybind) };
        if ui::button_label(ctx, key_text) { pd_capturing = true; }
        ui::layout_row_push(ctx, 64.0);
        if ui::button_label(ctx, "Clear") { pd_capturing = false; pd_keybind.clear(); save_preset(true); }
        ui::layout_row_end(ctx);
        ui::layout_row_dynamic(ctx, 20.0, 1);
        if pd_error.len > 0 { ui::label_colored(ctx, pd_error, ui::TEXT_LEFT, ui::rgb_hex("#EF4444")); } else { ui::spacing(ctx, 1); }
        let labels = ["Close", "Save Preset"];
        let b = right_buttons(ctx, edit_w, "", labels);
        if b == 1 { save_preset(false); }
        else if b == 0 || (escape() && !esc_used && !pd_capturing) { pd_capturing = false; close(ctx); }
        ui::group_end(ctx);
    }
    ui::layout_row_end(ctx);
    end(ctx);
}
