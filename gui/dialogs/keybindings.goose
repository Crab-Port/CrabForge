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

// KeybindingsDialog.axaml: Width 420, a StackPanel (Margin 16, Spacing 10)
// of the hint, the grid ("*,140", RowSpacing 8, Margin 0,4) of actions and
// their key buttons, and Reset Defaults with Close (Margin 0,6,0,0).
fn draw_keybindings(ctx: ui::Context, w: f32, h: f32) {
    let dw: f32 = 420.0;
    if !begin(ctx, "Keybindings", w, h, dw, 316.0) { capturing = -1; end_closed(ctx); return; }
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
    var s = stack(ctx, 16.0, 16.0, dw, 10.0);
    wrapped_row(ctx, s, "Click a button, then press any key to rebind. Applies within the active directory only.",
                theme::fonts.text, theme::pal.subtle, LINE_H);
    let row_h = PLAIN.h;
    let n = stores::BIND_LABELS.len;
    row(ctx, s, n * row_h + (n - 1) * 8.0 + 8.0);
    for label, i in stores::BIND_LABELS {
        let y = 4.0 + i * (row_h + 8.0);
        at(ctx, s, 0.0, y, s.w - 140.0, row_h);
        let ls, lr = ui::widget(ctx);
        if ls != ui::WIDGET_INVALID { theme::text_at(ctx, lr.x, lr, label, theme::fonts.text, theme::pal.text); }
        at(ctx, s, s.w - 140.0, y, 140.0, row_h);
        let key = if capturing == i { str("Press a key...") } else { stores::binding_text(i) };
        if plain_button(ctx, key, true) { capturing = i; }
    }
    row_end(ctx);
    let labels = ["Close"];
    let b = button_row(ctx, s, 6.0, "Reset Defaults", labels, true);
    stack_end(s, 16.0);
    if b == 100 { capturing = -1; stores::reset_bindings(); stores::save_bindings(); }
    else if b == 0 || (escape() && !esc_used && capturing < 0) { capturing = -1; close(ctx); }
    end(ctx);
}
