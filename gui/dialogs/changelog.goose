// ChangelogDialog: the release notes, newest first.

import std;
import ui;
import gui.theme;
import gui.stores.changelog;
import gui.dialogs.common;
namespace dialogs;

// How many lines ui::label_wrap draws `text` on at `width`, breaking as
// Nuklear's nk_text_clamp does: a line takes characters while it is
// narrower than the width, then ends after its last space.
fn wrapped_lines(f: ui::Font, text: const u8[:], width: f32) -> i64 {
    var lines = 0;
    var done = 0;
    while done < text.len {
        let rest = text[done..];
        var len = 0;
        var after_space = 0;
        var w: f32 = 0.0;
        while len < rest.len && w < width {
            let at = len;
            len++;
            while len < rest.len && (rest[len] & 0xc0) == 0x80 { len++; }
            if rest[at] == ' ' { after_space = len; }
            // A run's width is the sum of its glyphs' advances, as Nuklear measures it.
            w += ui::text_width(f, rest[at..len]);
        }
        done += if len >= rest.len || after_space == 0 { len } else { after_space };
        lines++;
    }
    return max(lines, 1);
}

fn draw_changelog(ctx: ui::Context, w: f32, h: f32) {
    let dw: f32 = 540.0;
    let dh = min(520.0, h - 40.0);
    if !begin(ctx, "What's New in CrabForge", w, h, dw, dh) { end_closed(ctx); return; }
    ui::layout_row_dynamic(ctx, 18.0, 1);
    subtle(ctx, "Recent highlights, performance improvements, and fixes.");
    ui::layout_row_dynamic(ctx, dh - 110.0, 1);
    if ui::group_begin(ctx, "changelog_list", ui::WINDOW_BORDER) {
        // A highlight's row is as tall as the lines label_wrap breaks it into.
        let wrap_w = dw - 80.0 - 2.0 * ui::style(ctx).text.padding.x;
        let line_h = ui::info(theme::fonts.text).height;
        for r in stores::RELEASES {
            ui::layout_row_begin(ctx, ui::STATIC, 20.0, 3);
            ui::layout_row_push(ctx, 70.0);
            ui::style_push_font(ctx, theme::fonts.mono);
            ui::label_colored(ctx, r.version, ui::TEXT_LEFT, theme::pal.accent);
            ui::style_pop_font(ctx);
            ui::layout_row_push(ctx, dw - 220.0);
            bold(ctx, r.title);
            ui::layout_row_push(ctx, 100.0);
            ui::style_push_font(ctx, theme::fonts.small);
            ui::label_colored(ctx, r.date, ui::TEXT_RIGHT, theme::pal.subtle);
            ui::style_pop_font(ctx);
            ui::layout_row_end(ctx);
            for line in stores::HIGHLIGHTS[r.first..r.first + r.count] {
                ui::layout_row_begin(ctx, ui::STATIC, wrapped_lines(theme::fonts.text, line, wrap_w) * line_h + 3.0, 2);
                ui::layout_row_push(ctx, 14.0);
                ui::label_colored(ctx, "-", ui::TEXT_ALIGN_LEFT | ui::TEXT_ALIGN_TOP, theme::pal.accent);
                ui::layout_row_push(ctx, dw - 80.0);
                ui::label_wrap(ctx, line);
                ui::layout_row_end(ctx);
            }
            ui::layout_row_dynamic(ctx, 10.0, 1);
            ui::spacing(ctx, 1);
        }
        ui::group_end(ctx);
    }
    let labels = ["Close"];
    let b = right_buttons(ctx, dw, "", labels);
    if b == 0 || escape() || enter() { close(ctx); }
    end(ctx);
}
