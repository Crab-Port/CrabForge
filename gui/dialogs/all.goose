// Draws whichever dialog is open.

import std;
import ui;
import gui.dialogs.common;
import gui.dialogs.favorite;
import gui.dialogs.keybindings;
import gui.dialogs.presets;
import gui.dialogs.tagpack;
import gui.dialogs.changelog;
import gui.dialogs.index_prompt;
import gui.dialogs.folder;
import gui.dialogs.tags;
namespace dialogs;

// The active dialog, drawn at the end of the main window.
fn draw(ctx: ui::Context, w: f32, h: f32) {
    match active {
        FAVORITE => draw_favorite(ctx, w, h),
        KEYBINDINGS => draw_keybindings(ctx, w, h),
        PRESETS => draw_presets(ctx, w, h),
        TAG_PACK => draw_tag_pack(ctx, w, h),
        CHANGELOG => draw_changelog(ctx, w, h),
        INDEX_PROMPT => draw_index_prompt(ctx, w, h),
        OPEN_FOLDER => draw_open_folder(ctx, w, h),
        CUSTOM_TAGS => draw_custom_tags(ctx, w, h),
        _ => {},
    }
}
