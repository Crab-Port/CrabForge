// CrabForge, the GUI: goose build crabforge_gui.goose && ./crabforge_gui
// `-- --screenshot out.png --frames N` draws N frames and saves the last.

import std;
import vec;
import os;
import gfx;
import ui;
import gui.theme;
import gui.app;
import gui.game;
import gui.update_ui;
import gui.window_icon;

fn main() {
    var shot: u8[>..] = [];
    var frames = -1;
    let argv = args();
    var i = 1;
    while i + 1 < argv.len && argv.len > 2 {
        if argv[i] == "--screenshot" { shot.append(argv[i + 1]); }
        if argv[i] == "--frames" { let n, ok = parse_int(argv[i + 1]); if ok { frames = n; } }
        i += 2;
    }

    window_icon::set_app_metadata();
    guard gfx::open("CrabForge", 1400, 860, gfx::WINDOW_RESIZABLE | gfx::WAIT_WHEN_IDLE) else {
        write_stderr(str("gfx: ", gfx::error(), "\n"));
        exit(1);
    }
    defer gfx::close();
    window_icon::apply();
    let scale = max(1.0, gfx::display_scale());
    theme::fonts = theme::load_fonts(scale);
    let ctx = ui::create_context(theme::fonts.text);
    guard ctx.id != 0 else { write_stderr(str("ui: ", ui::error(), "\n")); exit(1); }
    defer ui::destroy(ctx);
    ui::set_scale(ctx, scale);

    var s = app::State { .. };
    game::set_status("Ready");
    update_ui::startup();
    if argv.len == 2 { game::open_folder(argv[1]); }
    var dark = !s.dark;
    var drawn = 0;
    while gfx::frame() {
        if dark != s.dark { theme::apply(ctx, s.dark); dark = s.dark; }
        ui::input_from_gfx(ctx);
        if update_ui::poll() { break; }
        app::frame(s, ctx);
        let bg = theme::pal.surface;
        gfx::begin_screen(float4 { bg.r / 255.0, bg.g / 255.0, bg.b / 255.0, 1.0 });
        gfx::end_pass();
        ui::render(ctx);
        drawn++;
        if s.quit || drawn == frames { break; }
    }
    if shot.len > 0 { gfx::screenshot(shot); }
}
