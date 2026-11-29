// FavoriteDialog: a name for a favorite, a custom label, a batch rename or
// a folder note, with Save, Cancel and (for an existing one) Remove.

import std;
import ui;
import gui.theme;
import gui.dialogs.common;
namespace dialogs;

let FAV_CANCEL = 0;
let FAV_SAVE = 1;
let FAV_REMOVE = 2;

var fav_title: u8[..64];
var fav_text: u8[..512];
var fav_hint: u8[..512];
var fav_remove_label: u8[..32];
var fav_remove_visible = false;
// Who opened it, so the opener knows the answer is its own.
var fav_purpose: i64 = 0;
var fav_answered = false;
var fav_action: i64 = 0;
var fav_label: u8[..512];

fn set_text(dst: u8[..512]&, s: const u8[:]) { dst.clear(); dst.append(s[..min(s.len, 512)]); }

// new FavoriteDialog(currentLabel, originalName, isExisting).
fn open_favorite(purpose: i64, current: const u8[:], original: const u8[:], existing: bool) {
    fav_title.clear();
    fav_title.append(if existing { "Edit Favorite" } else { "Add to Favorites" });
    set_text(fav_text, if trim(current).len == 0 { original } else { current });
    fav_hint.clear();
    let o = str("Original: ", original);
    fav_hint.append(o[..min(o.len, 512)]);
    fav_remove_label.clear();
    fav_remove_label.append("Remove");
    fav_remove_visible = existing;
    fav_purpose = purpose;
    fav_answered = false;
    open(FAVORITE);
}

fn open_rename(purpose: i64, current: const u8[:], original: const u8[:], has_custom: bool) {
    open_favorite(purpose, current, original, has_custom);
    fav_title.clear();
    fav_title.append("Rename item");
    fav_remove_label.clear();
    fav_remove_label.append("Clear name");
}

fn open_batch_rename(purpose: i64, count: i64, count_text: const u8[:]) {
    open_favorite(purpose, "", "", true);
    fav_title.clear();
    fav_title.append("Batch Rename");
    fav_text.clear();
    fav_hint.clear();
    let h = str("Renaming ", count_text, " selected items as: Name (1), Name (2), Name (3)...");
    fav_hint.append(h[..min(h.len, 512)]);
    fav_remove_label.clear();
    fav_remove_label.append("Clear names");
}

fn open_note(purpose: i64, note: const u8[:], name: const u8[:]) {
    open_favorite(purpose, note, name, trim(note).len > 0);
    fav_title.clear();
    fav_title.append("Archive / Folder Note");
}

// The answer for `purpose`, once: action and label.
fn take_favorite(purpose: i64) -> i64, bool {
    if !fav_answered || fav_purpose != purpose { return FAV_CANCEL, false; }
    fav_answered = false;
    return fav_action, true;
}

fn answer(ctx: ui::Context, action: i64) {
    fav_action = action;
    fav_label.clear();
    fav_label.append(trim(fav_text));
    fav_answered = true;
    close(ctx);
}

fn draw_favorite(ctx: ui::Context, w: f32, h: f32) {
    let dw: f32 = 440.0;
    if !begin(ctx, fav_title, w, h, dw, 176.0) { end_closed(ctx); return; }
    ui::layout_row_dynamic(ctx, 22.0, 1);
    bold(ctx, "Favorite name:");
    ui::layout_row_dynamic(ctx, 28.0, 1);
    let state = field(ctx, fav_text);
    ui::layout_row_dynamic(ctx, 20.0, 1);
    ui::style_push_font(ctx, theme::fonts.small);
    subtle(ctx, fav_hint);
    ui::style_pop_font(ctx);
    ui::layout_row_dynamic(ctx, 6.0, 1);
    ui::spacing(ctx, 1);
    let labels = ["Cancel", "Save"];
    let b = right_buttons(ctx, dw, if fav_remove_visible { fav_remove_label[..] } else { "" }, labels);
    if b == 1 || committed(state) || enter() { answer(ctx, FAV_SAVE); }
    else if b == 100 { answer(ctx, FAV_REMOVE); }
    else if b == 0 || escape() { answer(ctx, FAV_CANCEL); }
    end(ctx);
}
