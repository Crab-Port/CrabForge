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

fn pack_check(ctx: ui::Context, name: const u8[:], n: i64, value: bool&) {
    let enabled = !tp_import || n > 0;
    if !enabled { ui::widget_disable_begin(ctx); }
    ui::checkbox_label(ctx, count_label(name, n), value);
    if !enabled { ui::widget_disable_end(ctx); }
}

fn draw_tag_pack(ctx: ui::Context, w: f32, h: f32) {
    let dw: f32 = 470.0;
    let dh: f32 = if tp_import { 400.0 } else { 470.0 };
    let title = if tp_import { "Import Labels & Colors" } else { "Export Labels & Colors" };
    if !begin(ctx, title, w, h, dw, dh) { active = NONE; return; }
    ui::layout_row_dynamic(ctx, 24.0, 1);
    ui::style_push_font(ctx, theme::fonts.title);
    ui::label(ctx, if tp_import { "Import Tag Pack" } else { "Export Portable Tag Pack (.json)" }, ui::TEXT_LEFT);
    ui::style_pop_font(ctx);
    ui::layout_row_dynamic(ctx, 34.0, 1);
    if tp_import {
        wrapped(ctx, str("Loaded '", tp_file, "'. Choose what to import and how conflicts are handled."), theme::pal.subtle);
    } else {
        wrapped(ctx, "Exports only relative archive keys, custom names, colors, notes, and presets: no local paths or game files.", theme::pal.subtle);
    }
    ui::layout_row_dynamic(ctx, 18.0, 1);
    subtle(ctx, "Include");
    ui::layout_row_dynamic(ctx, 22.0, 1);
    let l = if tp_import { stores::pack_labels.count } else { stores::labels.count };
    let c = if tp_import { stores::pack_colors.count } else { stores::colors.count };
    let n = if tp_import { stores::pack_notes.count } else { stores::notes.count };
    let p = if tp_import { stores::pack_presets.len } else { stores::presets.len };
    pack_check(ctx, "Custom Labels", l, tp_labels);
    pack_check(ctx, "Color Tags", c, tp_colors);
    pack_check(ctx, "Folder Notes", n, tp_notes);
    pack_check(ctx, "Rename & Color Presets", p, tp_presets);
    ui::layout_row_dynamic(ctx, 8.0, 1);
    ui::spacing(ctx, 1);
    if tp_import {
        ui::layout_row_dynamic(ctx, 18.0, 1);
        subtle(ctx, "Conflict Handling");
        ui::layout_row_dynamic(ctx, 22.0, 1);
        if ui::option_label(ctx, "Merge (keep my existing tags)", !tp_overwrite) { tp_overwrite = false; }
        if ui::option_label(ctx, "Overwrite existing tags with imported values", tp_overwrite) { tp_overwrite = true; }
    } else {
        ui::layout_row_dynamic(ctx, 18.0, 1);
        subtle(ctx, "Category Filter");
        // A combo box cannot open inside a popup: a short scrolling list instead.
        ui::layout_row_dynamic(ctx, 110.0, 1);
        if ui::group_begin(ctx, "tag_pack_category", ui::WINDOW_BORDER) {
            ui::layout_row_dynamic(ctx, 20.0, 1);
            if ui::select_label(ctx, "All Categories", ui::TEXT_LEFT, tp_category == 0) { tp_category = 0; }
            for label, k in stores::CATEGORY_LABELS {
                if ui::select_label(ctx, label, ui::TEXT_LEFT, tp_category == k + 1) { tp_category = k + 1; }
            }
            ui::group_end(ctx);
        }
    }
    ui::layout_row_dynamic(ctx, 6.0, 1);
    ui::spacing(ctx, 1);
    let labels = ["Cancel", if tp_import { "Import" } else { "Choose File..." }];
    let b = right_buttons(ctx, dw, "", labels);
    if b == 1 || enter() { tp_answered = true; tp_confirmed = true; close(ctx); }
    else if b == 0 || escape() { tp_answered = true; tp_confirmed = false; close(ctx); }
    end(ctx);
}
