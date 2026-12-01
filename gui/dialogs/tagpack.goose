// TagPackDialog: what an exported tag pack holds (and for which
// category), or what to take from one being imported and whether it
// overwrites tags already set.

import std;
import vec;
import ui;
import gui.theme;
import core.index.game_index;
import gui.stores.textmap;
import gui.stores.favorites;
import gui.stores.presets;
import gui.stores.tagpack;
import gui.stores.settings_stores;
import gui.dialogs.common;
namespace dialogs;

var tp_import = false;
var tp_file: u8[..256];
var tp_labels = true;
var tp_colors = true;
var tp_notes = true;
var tp_presets = true;
// 0 is all categories, k is stores::CATEGORY_KEYS[k - 1].
var tp_category: i64 = 0;
var tp_overwrite = false;
var tp_answered = false;
var tp_confirmed = false;

fn open_tag_export() {
    tp_import = false;
    tp_labels = true;
    tp_colors = true;
    tp_notes = true;
    tp_presets = true;
    tp_category = 0;
    tp_answered = false;
    open(TAG_PACK);
}

// After stores::load_pack read the file.
fn open_tag_import(file_name: const u8[:]) {
    tp_import = true;
    tp_file.clear();
    tp_file.append(file_name[..min(file_name.len, 256)]);
    tp_labels = stores::pack_labels.count > 0;
    tp_colors = stores::pack_colors.count > 0;
    tp_notes = stores::pack_notes.count > 0;
    tp_presets = stores::pack_presets.len > 0;
    tp_overwrite = false;
    tp_answered = false;
    open(TAG_PACK);
}

// Whether the dialog answered, and with Export / Import rather than Cancel.
fn take_tag_pack() -> bool, bool {
    if !tp_answered { return false, false; }
    tp_answered = false;
    return true, tp_confirmed;
}

fn category_key() -> const u8[:] { if tp_category == 0 { "" } else { stores::CATEGORY_KEYS[tp_category - 1] } }
fn category_label() -> const u8[:] { if tp_category == 0 { "All Categories" } else { stores::CATEGORY_LABELS[tp_category - 1] } }

fn count_label(name: const u8[:], n: i64) -> u8[>..] {
    var s: u8[>..] = [];
    format(s, name, " (");
    index::format_n0(s, n);
    s.push(')');
    return s;
}

// A CheckBox of the Include card; on import, one with nothing to take is disabled.
fn pack_check(ctx: ui::Context, name: const u8[:], n: i64, value: bool&) {
    let enabled = !tp_import || n > 0;
    if !enabled { theme::disable_begin(ctx); }
    theme::checkbox(ctx, count_label(name, n), value, "");
    if !enabled { theme::disable_end(ctx); }
}

// TagPackDialog.axaml: Width 470, Border Padding 20,18 round a StackPanel
// (Spacing 12): the heading and its line under it (Spacing 2), the Include
// card, the category card (export) or the conflict card (import), each
// RfCard with CornerRadius 6 and Padding 12, then the buttons (Margin 0,4,0,0).
fn draw_tag_pack(ctx: ui::Context, w: f32, h: f32) {
    let dw: f32 = 470.0;
    let title = if tp_import { "Import Labels & Colors" } else { "Export Labels & Colors" };
    if !begin(ctx, title, w, h, dw, if tp_import { 360.0 } else { 398.0 }) { end_closed(ctx); return; }
    var s = stack(ctx, 20.0, 18.0, dw, 12.0);
    let head = theme::fonts.semibold16;
    let sub = if tp_import { str("Loaded '", tp_file, "'. Choose what to import and how conflicts are handled.") }
              else { str("Exports only relative archive keys, custom names, colors, notes, and presets: no local paths or game files.") };
    let text_f = theme::fonts.text;
    let head_h = text_h(head);
    let sub_h = wrapped_h(text_f, sub, s.w, LINE_H);
    row(ctx, s, head_h + 2.0 + sub_h);
    at(ctx, s, 0.0, 0.0, s.w, head_h);
    text(ctx, if tp_import { "Import Tag Pack" } else { "Export Portable Tag Pack (.json)" }, head, theme::pal.text);
    at(ctx, s, 0.0, head_h + 2.0, s.w, sub_h);
    wrapped(ctx, sub, text_f, theme::pal.subtle, LINE_H);
    row_end(ctx);
    // The Include card: its heading and four check boxes, Spacing 8.
    let bold = theme::fonts.bold;
    let bh = text_h(bold);
    let check_h: f32 = 24.0;
    row(ctx, s, 26.0 + bh + 4.0 * (8.0 + check_h));
    at(ctx, s, 0.0, 0.0, s.w, 26.0 + bh + 4.0 * (8.0 + check_h));
    card(ctx, theme::pal.card, 6.0);
    at(ctx, s, 13.0, 13.0, s.w - 26.0, bh);
    text(ctx, "Include", bold, theme::pal.subtle);
    let l = if tp_import { stores::pack_labels.count } else { stores::labels.count };
    let c = if tp_import { stores::pack_colors.count } else { stores::colors.count };
    let n = if tp_import { stores::pack_notes.count } else { stores::notes.count };
    let p = if tp_import { stores::pack_presets.len } else { stores::presets.len };
    var y = 13.0 + bh + 8.0;
    at(ctx, s, 13.0, y, theme::checkbox_w(count_label("Custom Labels", l)), check_h);
    pack_check(ctx, "Custom Labels", l, tp_labels);
    y += check_h + 8.0;
    at(ctx, s, 13.0, y, theme::checkbox_w(count_label("Color Tags", c)), check_h);
    pack_check(ctx, "Color Tags", c, tp_colors);
    y += check_h + 8.0;
    at(ctx, s, 13.0, y, theme::checkbox_w(count_label("Folder Notes", n)), check_h);
    pack_check(ctx, "Folder Notes", n, tp_notes);
    y += check_h + 8.0;
    at(ctx, s, 13.0, y, theme::checkbox_w(count_label("Rename & Color Presets", p)), check_h);
    pack_check(ctx, "Rename & Color Presets", p, tp_presets);
    row_end(ctx);
    if tp_import {
        // Conflict Handling: two RadioButtons, Spacing 6.
        let rh: f32 = 24.0;
        let ch = 26.0 + bh + 2.0 * (6.0 + rh);
        row(ctx, s, ch);
        at(ctx, s, 0.0, 0.0, s.w, ch);
        card(ctx, theme::pal.card, 6.0);
        at(ctx, s, 13.0, 13.0, s.w - 26.0, bh);
        text(ctx, "Conflict Handling", bold, theme::pal.subtle);
        let merge = "Merge (keep my existing tags)";
        let over = "Overwrite existing tags with imported values";
        at(ctx, s, 13.0, 13.0 + bh + 6.0, radio_w(merge), rh);
        if radio(ctx, merge, !tp_overwrite) { tp_overwrite = false; }
        at(ctx, s, 13.0, 13.0 + bh + 12.0 + rh, radio_w(over), rh);
        if radio(ctx, over, tp_overwrite) { tp_overwrite = true; }
        row_end(ctx);
    } else {
        // Category Filter: a ComboBox, Spacing 6.
        let ch = 26.0 + bh + 6.0 + 24.0;
        row(ctx, s, ch);
        at(ctx, s, 0.0, 0.0, s.w, ch);
        card(ctx, theme::pal.card, 6.0);
        at(ctx, s, 13.0, 13.0, s.w - 26.0, bh);
        text(ctx, "Category Filter", bold, theme::pal.subtle);
        at(ctx, s, 13.0, 13.0 + bh + 6.0, s.w - 26.0, 24.0);
        let count = stores::CATEGORY_LABELS.len + 1;
        let open, box = combo_open(ctx, count);
        if open {
            let outer = combo_items_begin(ctx);
            if combo_entry(ctx, "All Categories", "") { tp_category = 0; }
            for label, k in stores::CATEGORY_LABELS { if combo_entry(ctx, label, "") { tp_category = k + 1; } }
            combo_close(ctx, outer);
        }
        combo_face(ctx, box, category_label(), "");
        row_end(ctx);
    }
    let labels = ["Cancel", if tp_import { "Import" } else { "Choose File..." }];
    let b = button_row(ctx, s, 4.0, "", labels, true);
    stack_end(s, 18.0);
    if b == 1 || enter() { tp_answered = true; tp_confirmed = true; close(ctx); }
    else if b == 0 || escape() { tp_answered = true; tp_confirmed = false; close(ctx); }
    end(ctx);
}
