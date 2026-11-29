// View > Custom Tags: whether custom names and color tags show, overall
// and per category. The C# edition had this as a submenu; Nuklear menus do not
// nest, so it is a dialog of check boxes.

import std;
import ui;
import gui.stores.settings_stores;
import gui.dialogs.common;
namespace dialogs;

fn draw_custom_tags(ctx: ui::Context, w: f32, h: f32) {
    let dw: f32 = 420.0;
    let dh = min(480.0, h - 40.0);
    if !begin(ctx, "Custom Tags", w, h, dw, dh) { end_closed(ctx); return; }
    ui::layout_row_dynamic(ctx, 22.0, 2);
    var names = stores::show_custom_names;
    if ui::checkbox_label(ctx, "Show Custom Names", names) { stores::set_show_custom_names(names); }
    var colors = stores::show_color_tags;
    if ui::checkbox_label(ctx, "Show Color Tags", colors) { stores::set_show_color_tags(colors); }
    ui::layout_row_dynamic(ctx, 26.0, 2);
    if ui::button_label(ctx, "Enable All Categories") { stores::set_all_categories_enabled(true); }
    if ui::button_label(ctx, "Disable All Categories") { stores::set_all_categories_enabled(false); }
    ui::layout_row_dynamic(ctx, dh - 130.0, 1);
    if ui::group_begin(ctx, "tag_categories", ui::WINDOW_BORDER) {
        ui::layout_row_dynamic(ctx, 22.0, 2);
        for key, i in stores::CATEGORY_KEYS {
            var on = stores::category_enabled(key);
            if ui::checkbox_label(ctx, stores::CATEGORY_LABELS[i], on) { stores::set_category_enabled(key, on); }
        }
        ui::group_end(ctx);
    }
    let labels = ["Close"];
    let b = right_buttons(ctx, dw, "", labels);
    if b == 0 || escape() || enter() { close(ctx); }
    end(ctx);
}
