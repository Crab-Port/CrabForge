// The look of the original Avalonia app: its two palettes (App.axaml's
// Rf* brushes), Inter for text with Lucide icons merged in, and JetBrains
// Mono where the original used Cascadia Mono.

import std;
import vec;
import ui;
import gui.icons;
namespace theme;

struct Palette {
    chrome: ui::Color,
    surface: ui::Color,
    card: ui::Color,
    border: ui::Color,
    subtle: ui::Color,
    glyph: ui::Color,
    file_glyph: ui::Color,
    viewport: ui::Color,
    accent: ui::Color,
    text: ui::Color,
    hover: ui::Color,
}

fn hex(v: u32) -> ui::Color { ui::rgb((v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff) }

fn dark() -> Palette {
    Palette {
        chrome: hex(0x202022), surface: hex(0x18181a), card: hex(0x232326), border: hex(0x333338),
        subtle: hex(0x9a9aa2), glyph: hex(0xe0b050), file_glyph: hex(0x7fa7dc), viewport: hex(0x141416),
        accent: hex(0x3b82f6), text: hex(0xe8e8ea), hover: hex(0x2c2c30),
    }
}

fn light() -> Palette {
    Palette {
        chrome: hex(0xf3f3f3), surface: hex(0xffffff), card: hex(0xf8f8f9), border: hex(0xd9d9d9),
        subtle: hex(0x6b6b6b), glyph: hex(0xc08a1e), file_glyph: hex(0x4a6fa5), viewport: hex(0x1e1e22),
        accent: hex(0x2563eb), text: hex(0x1b1b1d), hover: hex(0xe8e8ea),
    }
}

// The green of the original's update button.
let UPDATE_GREEN: u32 = 0x1f6f3d;

var pal = dark();

fn with_alpha(c: ui::Color, a: i64) -> ui::Color { ui::rgba(c.r, c.g, c.b, a) }

fn apply(ctx: ui::Context, dark_mode: bool) {
    pal = if dark_mode { dark() } else { light() };
    var t = ui::default_color_table();
    t[ui::COLOR_TEXT] = pal.text;
    t[ui::COLOR_WINDOW] = pal.surface;
    t[ui::COLOR_HEADER] = pal.chrome;
    t[ui::COLOR_BORDER] = pal.border;
    t[ui::COLOR_BUTTON] = pal.card;
    t[ui::COLOR_BUTTON_HOVER] = pal.hover;
    t[ui::COLOR_BUTTON_ACTIVE] = pal.border;
    t[ui::COLOR_TOGGLE] = pal.card;
    t[ui::COLOR_TOGGLE_HOVER] = pal.hover;
    t[ui::COLOR_TOGGLE_CURSOR] = pal.accent;
    t[ui::COLOR_SELECT] = pal.surface;
    t[ui::COLOR_SELECT_ACTIVE] = with_alpha(pal.accent, 90);
    t[ui::COLOR_SLIDER] = pal.border;
    t[ui::COLOR_SLIDER_CURSOR] = pal.accent;
    t[ui::COLOR_SLIDER_CURSOR_HOVER] = pal.accent;
    t[ui::COLOR_SLIDER_CURSOR_ACTIVE] = pal.accent;
    t[ui::COLOR_PROPERTY] = pal.card;
    t[ui::COLOR_EDIT] = pal.card;
    t[ui::COLOR_EDIT_CURSOR] = pal.text;
    t[ui::COLOR_COMBO] = pal.card;
    t[ui::COLOR_CHART] = pal.card;
    t[ui::COLOR_CHART_COLOR] = pal.accent;
    t[ui::COLOR_CHART_COLOR_HIGHLIGHT] = pal.glyph;
    t[ui::COLOR_SCROLLBAR] = pal.surface;
    t[ui::COLOR_SCROLLBAR_CURSOR] = pal.border;
    t[ui::COLOR_SCROLLBAR_CURSOR_HOVER] = pal.subtle;
    t[ui::COLOR_SCROLLBAR_CURSOR_ACTIVE] = pal.subtle;
    t[ui::COLOR_TAB_HEADER] = pal.chrome;
    ui::style_from_table(ctx, t);
    // Check boxes and radio buttons get the outline Avalonia draws them
    // with; Nuklear's have none, a near-white box on white.
    var st = ui::style(ctx);
    st.checkbox.border = 1.0;
    st.checkbox.border_color = pal.subtle;
    st.option.border = 1.0;
    st.option.border_color = pal.subtle;
    ui::set_style(ctx, st);
}

// Widgets drawn between disable_begin and disable_end take no input and
// look disabled as Avalonia draws them: the frame kept, the label dimmed.
// Nuklear's own look multiplies every colour, which turns a light button
// into a grey block.
fn disable_begin(ctx: ui::Context) {
    let dim = with_alpha(pal.subtle, 140);
    var st = ui::style(ctx);
    dim_button(st.button, dim);
    dim_button(st.contextual_button, dim);
    st.checkbox.hover = st.checkbox.normal;
    st.checkbox.active = st.checkbox.normal;
    st.checkbox.cursor_normal = ui::style_item_color(dim);
    st.checkbox.cursor_hover = st.checkbox.cursor_normal;
    st.checkbox.text_normal = dim;
    st.checkbox.text_hover = dim;
    st.checkbox.text_active = dim;
    st.checkbox.disabled_factor = 1.0;
    ui::push_style(ctx, st);
    ui::widget_disable_begin(ctx);
}

fn disable_end(ctx: ui::Context) {
    ui::widget_disable_end(ctx);
    ui::pop_style(ctx);
}

fn dim_button(b: ui::StyleButton&, dim: ui::Color) {
    b.hover = b.normal;
    b.active = b.normal;
    b.text_normal = dim;
    b.text_hover = dim;
    b.text_active = dim;
    b.disabled_factor = 1.0;
}

let INTER = embed_file("fonts/Inter-Regular.ttf");
let INTER_SEMIBOLD = embed_file("fonts/Inter-SemiBold.ttf");
let MONO = embed_file("fonts/JetBrainsMono-Regular.ttf");
let LUCIDE = embed_file("fonts/lucide.ttf");

struct Fonts { atlas: ui::FontAtlas, text: ui::Font, small: ui::Font, bold: ui::Font, mono: ui::Font, title: ui::Font }

// Set once by main; pages push fonts.mono / fonts.bold / fonts.title.
var fonts = default<Fonts>();

// Avalonia sizes a font by its em, Nuklear by ascent + descent, so each
// height is the original's em times (ascent - descent) / unitsPerEm:
// Inter 2478/2048, JetBrains Mono 1320/1000. The original used 12 px for
// text and bold, 11 px for small and monospace text, 17 px for titles.
let INTER_SCALE: f32 = 2478.0 / 2048.0;
let MONO_SCALE: f32 = 1320.0 / 1000.0;

// Nuklear merges only into an atlas's first font, so the text font comes
// first and carries the Lucide glyphs: icons are written into its labels.
fn load_fonts(scale: f32) -> Fonts {
    let a = ui::create_font_atlas();
    let latin: u32[4] = [0x20, 0xff, 0x2013, 0x2026];
    let config = ui::FontConfig { oversample_h: 2 };
    let text = ui::add_font_from_memory(a, INTER, 12.0 * INTER_SCALE, config, latin);
    let range: u32[2] = [icons::FIRST, icons::LAST];
    ui::add_font_from_memory(a, LUCIDE, 12.0 * INTER_SCALE, ui::FontConfig { merge_mode: true, oversample_h: 2 }, range);
    let small = ui::add_font_from_memory(a, INTER, 11.0 * INTER_SCALE, config, latin);
    let bold = ui::add_font_from_memory(a, INTER_SEMIBOLD, 12.0 * INTER_SCALE, config, latin);
    let mono = ui::add_font_from_memory(a, MONO, 11.0 * MONO_SCALE, config, latin);
    let title = ui::add_font_from_memory(a, INTER_SEMIBOLD, 17.0 * INTER_SCALE, config, latin);
    if !ui::bake(a, scale) { abort(str("ui: cannot bake fonts: ", ui::error())); }
    return Fonts { atlas: a, text: text, small: small, bold: bold, mono: mono, title: title };
}
