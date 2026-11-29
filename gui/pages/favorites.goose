// The Favorites page.

import std;
import ui;
import gui.theme;
import gui.game;
namespace favview;

fn draw(ctx: ui::Context, w: f32, h: f32) {
    ui::layout_row_dynamic(ctx, 22.0, 1);
    let text = if game::ix.entries.len == 0 { "Open a game folder to index it (File > Open Game Folder)." } else { "Favorites is not ported yet." };
    ui::label_colored(ctx, text, ui::TEXT_CENTERED, theme::pal.subtle);
}
