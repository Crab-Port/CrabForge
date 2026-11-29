// KeybindingsDialog: click a slot, then press the key it should take.

import std;
import gfx;
import ui;
import gui.theme;
import gui.stores.keys;
import gui.stores.settings_stores;
import gui.dialogs.common;
namespace dialogs;

var capturing: i64 = -1;

// The first key pressed this frame that is not a modifier, as an SDL name.
fn pressed_key() -> u8[>..] {
    var out: u8[>..] = [];
    for e in gfx::events() {
        if e.kind != gfx::EVENT_KEY || !e.down || e.repeat { continue; }
        let name = gfx::key_name(e.scancode);
        if name.len == 0 || stores::is_modifier_key(name) { continue; }
        out.append(name);
        return out;
    }
    return out;
}

fn draw_keybindings(ctx: ui::Context, w: f32, h: f32) {
    let dw: f32 = 420.0;
    if !begin(ctx, "Keybindings", w, h, dw, 330.0) { capturing = -1; end_closed(ctx); return; }
    ui::layout_row_dynamic(ctx, 34.0, 1);
    wrapped(ctx, "Click a button, then press any key to rebind. Applies within the active directory only.", theme::pal.subtle);
    var esc_used = false;
    if capturing >= 0 {
        if escape() { capturing = -1; esc_used = true; }
        else {
            let k = pressed_key();
            if k.len > 0 {
                stores::set_binding(capturing, stores::avalonia_key(k));
                capturing = -1;
            }
        }
    }
    for label, i in stores::BIND_LABELS {
        ui::layout_row_begin(ctx, ui::STATIC, 28.0, 2);
        ui::layout_row_push(ctx, dw - 180.0);
        ui::label(ctx, label, ui::TEXT_LEFT);
        ui::layout_row_push(ctx, 140.0);
        let text = if capturing == i { str("Press a key...") } else { stores::binding_text(i) };
        if ui::button_label(ctx, text) { capturing = i; }
        ui::layout_row_end(ctx);
    }
    ui::layout_row_dynamic(ctx, 6.0, 1);
    ui::spacing(ctx, 1);
    let labels = ["Close"];
    let b = right_buttons(ctx, dw, "Reset Defaults", labels);
    if b == 100 { capturing = -1; stores::reset_bindings(); stores::save_bindings(); }
    else if b == 0 || (escape() && !esc_used && capturing < 0) { capturing = -1; close(ctx); }
    end(ctx);
}
