// The look of the original Avalonia app: its two palettes (App.axaml's
// Rf* brushes), Inter for text with Lucide icons merged in, and JetBrains
// Mono where the original used Cascadia Mono.

import std;
import vec;
import gfx;
import ui;
import gui.gate;
import gui.icons;
import gui.segoe;
import gui.menu;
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
    // Fluent's base (the primary text) and alt colours: white and black in
    // dark, the other way round in light. Its brushes are these at an alpha.
    alt: ui::Color,
    popup: ui::Color,
}

fn hex(v: u32) -> ui::Color { ui::rgb((v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff) }

fn dark() -> Palette {
    Palette {
        chrome: hex(0x202022), surface: hex(0x18181a), card: hex(0x232326), border: hex(0x333338),
        subtle: hex(0x9a9aa2), glyph: hex(0xe0b050), file_glyph: hex(0x7fa7dc), viewport: hex(0x141416),
        accent: hex(0x3b82f6), text: hex(0xffffff), hover: hex(0x2f2f30), alt: hex(0x000000), popup: hex(0x2b2b2b),
    }
}

fn light() -> Palette {
    Palette {
        chrome: hex(0xf3f3f3), surface: hex(0xffffff), card: hex(0xf8f8f9), border: hex(0xd9d9d9),
        subtle: hex(0x6b6b6b), glyph: hex(0xc08a1e), file_glyph: hex(0x4a6fa5), viewport: hex(0x1e1e22),
        accent: hex(0x2563eb), text: hex(0x000000), hover: hex(0xe6e6e6), alt: hex(0xffffff), popup: hex(0xf2f2f2),
    }
}

// The green of the original's update button.
let UPDATE_GREEN: u32 = 0x1f6f3d;

var pal = dark();

fn with_alpha(c: ui::Color, a: i64) -> ui::Color { ui::rgba(c.r, c.g, c.b, a) }

let CLEAR = ui::Color { 0, 0, 0, 0 };

// --- Fluent, as the C# had it (Avalonia's FluentTheme, Compact density) ---

// Fluent's brushes are the base colour (the primary text) or the alt colour
// at an alpha, so they blend over whatever is behind them, as there:
// a button at rest, under the pointer, pressed; the edge of a text box,
// check box or combo box; a text box's fill, under the pointer too.
let BASE_LOW: i64 = 0x33;
let LIST_LOW: i64 = 0x19;
let BASE_MEDIUM_LOW: i64 = 0x66;
let BASE_MEDIUM: i64 = 0x99;
let BASE_MEDIUM_HIGH: i64 = 0xcc;
// A text box's placeholder, as dim as the C# shows it.
let PLACEHOLDER: i64 = 0x55;
let ALT_MEDIUM_LOW: i64 = 0x66;
let ALT_MEDIUM: i64 = 0x99;

fn base(a: i64) -> ui::Color { with_alpha(pal.text, a) }
fn alt(a: i64) -> ui::Color { with_alpha(pal.alt, a) }

// Fluent's accent, which the C# left to the system: a checked toggle
// (darker under the pointer and pressed), a focused text box, a selected
// row (at 60%, 80% under the pointer). Avalonia's default, or on Windows
// the user's own (load_accent).
var SYSTEM_ACCENT: u32 = 0x0078d7;
var SYSTEM_ACCENT_DARK1: u32 = 0x005a9e;
var SYSTEM_ACCENT_DARK2: u32 = 0x004275;
var SYSTEM_ACCENT_LIGHT1: u32 = 0x269fff;

extern fn cf_accent_palette(out: u32&) -> i32;

// The user's accent and its darker shades, where the system has them
// (native/platform.c: AccentPalette, the accent 4th of its seven).
fn load_accent() {
    var p: u32[7] = [0; 7];
    if cf_accent_palette(p[0]) == 0 { return; }
    SYSTEM_ACCENT = p[3];
    SYSTEM_ACCENT_DARK1 = p[4];
    SYSTEM_ACCENT_DARK2 = p[5];
    SYSTEM_ACCENT_LIGHT1 = p[2];
}
let SELECTED: i64 = 0x99;
let SELECTED_HOVER: i64 = 0xcc;

fn sys_accent(a: i64) -> ui::Color { with_alpha(hex(SYSTEM_ACCENT), a) }

let WHITE = ui::Color { 255, 255, 255, 255 };

// The C#'s sizes: icons are 13 px (TextBlock.icon, Segoe's em), and tree
// and list rows 22 apart (Compact density).
let ICON_BOX: f32 = 13.0;
// A gallery card's glyph (FontSize 28).
let BIG_ICON: f32 = 28.0;
let ROW_H: f32 = 22.0;

// One of the C#'s button classes (App.axaml): its height, side padding, the
// gap between icon and text, corner radius, and the edge Fluent keeps
// inside it (the fill does not cover it).
struct ButtonKind { h: f32, side: f32, gap: f32, radius: f32, edge: f32 }

let TOOL = ButtonKind { h: 28.0, side: 8.0, gap: 5.0, radius: 4.0, edge: 0.0 };      // Button.tool
let COMPACT = ButtonKind { h: 26.0, side: 8.0, gap: 5.0, radius: 4.0, edge: 1.0 };   // Button.compact
let MODE = ButtonKind { h: 28.0, side: 10.0, gap: 6.0, radius: 4.0, edge: 0.0 };     // ToggleButton.mode
let PILL = ButtonKind { h: 26.0, side: 10.0, gap: 5.0, radius: 4.0, edge: 1.0 };     // ToggleButton.pill
let CHIP = ButtonKind { h: 24.0, side: 8.0, gap: 5.0, radius: 12.0, edge: 1.0 };     // ToggleButton.chip
let DIALOG = ButtonKind { h: 30.0, side: 12.0, gap: 5.0, radius: 4.0, edge: 1.0 };   // Button.dialog
let DIALOG_MIN_W: f32 = 84.0;

var accent_loaded = false;

fn apply(ctx: ui::Context, dark_mode: bool) {
    if !accent_loaded { load_accent(); accent_loaded = true; }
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
    // Nuklear's own widgets in Fluent's colours, for what draws them
    // directly; the C#'s classes are the helpers below.
    var st = ui::style(ctx);
    st.window.background = pal.popup;
    st.window.popup_border_color = transient_border();
    st.window.menu_border_color = transient_border();
    st.window.contextual_border_color = transient_border();
    st.window.combo_border_color = transient_border();
    st.window.tooltip_border_color = transient_border();
    fluent_button(st.button);
    fluent_button(st.contextual_button);
    st.contextual_button.normal = ui::style_item_color(CLEAR);
    st.contextual_button.rounding = 0.0;
    // Fluent's MenuFlyout: items across it, 1 px in from its sides and 5
    // from its top; theme::menu_begin draws its 1 px edge crisp, so
    // Nuklear's (a 2 px blur) is off.
    st.window.menu_padding = float2 { 1.0, MENU_EDGE };
    st.window.contextual_padding = float2 { 1.0, MENU_EDGE };
    st.window.menu_border = 0.0;
    st.window.contextual_border = 0.0;
    fluent_button(st.menu_button);
    st.menu_button.normal = ui::style_item_color(CLEAR);
    st.menu_button.active = ui::style_item_color(base(LIST_LOW));
    st.menu_button.rounding = 0.0;
    // Check boxes and radio buttons get the BaseMedium outline Fluent draws
    // them with; Nuklear's have none, a near-white box on white.
    st.checkbox.border = 1.0;
    st.checkbox.border_color = base(BASE_MEDIUM);
    // Nuklear fills the box with the edge colour first, so its inside is opaque.
    st.checkbox.normal = ui::style_item_color(pal.surface);
    st.checkbox.hover = ui::style_item_color(pal.surface);
    st.checkbox.active = ui::style_item_color(pal.surface);
    st.checkbox.cursor_normal = ui::style_item_color(hex(SYSTEM_ACCENT));
    st.checkbox.cursor_hover = ui::style_item_color(hex(SYSTEM_ACCENT));
    st.option.border = 1.0;
    st.option.border_color = base(BASE_MEDIUM);
    st.option.normal = ui::style_item_color(pal.surface);
    st.option.hover = ui::style_item_color(pal.surface);
    st.option.active = ui::style_item_color(pal.surface);
    st.option.cursor_normal = ui::style_item_color(hex(SYSTEM_ACCENT));
    st.option.cursor_hover = ui::style_item_color(hex(SYSTEM_ACCENT));
    // TextBox: a BaseMedium edge on 40% of the alt colour, solid when it
    // has the keys (field() adds the 2 px accent edge then).
    st.edit.normal = ui::style_item_color(alt(ALT_MEDIUM_LOW));
    st.edit.hover = ui::style_item_color(alt(ALT_MEDIUM));
    st.edit.active = ui::style_item_color(alt(0xff));
    st.edit.border_color = base(BASE_MEDIUM);
    st.edit.border = 1.0;
    st.edit.rounding = 3.0;
    st.edit.padding = float2 { 4.0, 0.0 };
    st.edit.text_normal = pal.text;
    st.edit.text_hover = pal.text;
    st.edit.text_active = pal.text;
    st.edit.cursor_normal = pal.text;
    st.edit.cursor_hover = pal.text;
    // Fluent's caret: a 1 px line.
    st.edit.cursor_size = 1.0;
    st.edit.selected_normal = hex(SYSTEM_ACCENT);
    st.edit.selected_hover = hex(SYSTEM_ACCENT);
    st.edit.selected_text_normal = ui::rgb(255, 255, 255);
    st.edit.selected_text_hover = ui::rgb(255, 255, 255);
    // ComboBox: a text box's colours, the label 11 px in, a chevron at the end.
    st.combo.normal = ui::style_item_color(alt(ALT_MEDIUM_LOW));
    st.combo.hover = ui::style_item_color(alt(ALT_MEDIUM));
    st.combo.active = ui::style_item_color(alt(ALT_MEDIUM));
    st.combo.border_color = base(BASE_MEDIUM);
    st.combo.border = 1.0;
    st.combo.rounding = 3.0;
    st.combo.label_normal = pal.text;
    st.combo.label_hover = pal.text;
    st.combo.label_active = pal.text;
    st.combo.symbol_normal = pal.text;
    st.combo.symbol_hover = pal.text;
    st.combo.symbol_active = pal.text;
    st.combo.sym_normal = ui::SYMBOL_CHEVRON_DOWN;
    st.combo.sym_hover = ui::SYMBOL_CHEVRON_DOWN;
    st.combo.sym_active = ui::SYMBOL_CHEVRON_DOWN;
    st.combo.content_padding = float2 { 11.0, 0.0 };
    st.combo.button.normal = ui::style_item_color(CLEAR);
    st.combo.button.hover = ui::style_item_color(CLEAR);
    st.combo.button.active = ui::style_item_color(CLEAR);
    st.combo.button.text_normal = pal.text;
    st.combo.button.text_hover = pal.text;
    st.combo.button.text_active = pal.text;
    // Slider: the filled part and the thumb in the accent, the rest BaseMediumLow.
    st.slider.bar_normal = base(BASE_MEDIUM_LOW);
    st.slider.bar_hover = base(BASE_MEDIUM_LOW);
    st.slider.bar_active = base(BASE_MEDIUM_LOW);
    st.slider.bar_filled = hex(SYSTEM_ACCENT);
    st.slider.cursor_normal = ui::style_item_color(hex(SYSTEM_ACCENT));
    st.slider.cursor_hover = ui::style_item_color(hex(SYSTEM_ACCENT_DARK1));
    st.slider.cursor_active = ui::style_item_color(hex(SYSTEM_ACCENT_DARK2));
    // Its 4 px track and 20 px thumb.
    st.slider.bar_height = 4.0;
    st.slider.cursor_size = float2 { 20.0, 20.0 };
    ui::set_style(ctx, st);
}

// Nuklear's button as Fluent's Button: BaseLow at rest, ListLow under the
// pointer, BaseMediumLow pressed, no edge, 4 px corners.
fn fluent_button(b: ui::StyleButton&) {
    b.normal = ui::style_item_color(base(BASE_LOW));
    b.hover = ui::style_item_color(base(LIST_LOW));
    b.active = ui::style_item_color(base(BASE_MEDIUM_LOW));
    b.border = 0.0;
    b.rounding = 4.0;
    b.text_normal = pal.text;
    b.text_hover = pal.text;
    b.text_active = pal.text;
    b.text_background = CLEAR;
}

// Widgets drawn between disable_begin and disable_end take no input and
// look disabled as Fluent draws them: the button's fill kept, the label at
// BaseMediumLow. Nuklear's own look multiplies every colour, which turns a
// light button into a grey block.
fn disable_begin(ctx: ui::Context) {
    let dim = base(BASE_MEDIUM_LOW);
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
    b.normal = ui::style_item_color(base(BASE_LOW));
    b.hover = b.normal;
    b.active = b.normal;
    b.text_normal = dim;
    b.text_hover = dim;
    b.text_active = dim;
    b.disabled_factor = 1.0;
}

// --- drawing the C#'s controls ---

// A row `h` high for `count` widgets placed in it (ui::layout_space_push,
// in units from its top left), and where the row is: layout_space_bounds
// gives the panel's top, not the row's.
fn space_row(ctx: ui::Context, h: f32, count: i64) -> ui::Rect {
    // One place spare: Nuklear begins a new row on a full one's last widget at times.
    ui::layout_space_begin(ctx, ui::STATIC, h, count + 2);
    ui::layout_space_push(ctx, ui::rect(0.0, 0.0, ui::layout_space_bounds(ctx).w, h));
    let r = ui::widget_bounds(ctx);
    ui::spacing(ctx, 1);
    return r;
}

// Text at `x`, centred in `r`'s height, in `f` (draw_text puts it at the top).
fn text_at(ctx: ui::Context, x: f32, r: ui::Rect, text: const u8[:], f: ui::Font, color: ui::Color) {
    if text.len == 0 { return; }
    let lh = ui::info(f).height;
    ui::draw_text(ctx, ui::rect(snap(ctx, x), snap(ctx, r.y + (r.h - lh) * 0.5), ui::text_width(f, text) + 2.0, lh), text, f, CLEAR, color);
}

// `v` on the nearest whole pixel of the screen: the fonts' glyphs are baked
// on whole pixels (pixel_snap), so text drawn there stays sharp.
fn snap(ctx: ui::Context, v: f32) -> f32 {
    let s = ui::scale(ctx);
    return floor(v * s + 0.5) / s;
}

// A 1 px `edge` around `r` (whole pixels), its corners `radius` round,
// over `fill` inside it. Nuklear puts a stroke's middle on a whole pixel,
// which spreads a 1 px line over two; these sides are rows of pixels and the
// corners each pixel's share of the arc.
fn edged(ctx: ui::Context, r: ui::Rect, radius: f32, fill: ui::Color, edge: ui::Color) {
    if fill.a > 0 { ui::fill_rect(ctx, ui::rect(r.x + 1.0, r.y + 1.0, r.w - 2.0, r.h - 2.0), max(0.0, radius - 1.0), fill); }
    if edge.a == 0 { return; }
    let k = ceil(radius);
    ui::fill_rect(ctx, ui::rect(r.x + k, r.y, r.w - 2.0 * k, 1.0), 0.0, edge);
    ui::fill_rect(ctx, ui::rect(r.x + k, r.y + r.h - 1.0, r.w - 2.0 * k, 1.0), 0.0, edge);
    ui::fill_rect(ctx, ui::rect(r.x, r.y + k, 1.0, r.h - 2.0 * k), 0.0, edge);
    ui::fill_rect(ctx, ui::rect(r.x + r.w - 1.0, r.y + k, 1.0, r.h - 2.0 * k), 0.0, edge);
    let n = k as! i64;
    for i in n {
        for j in n {
            let a = (edge.a * arc_cover(i, j, radius) + 0.5) as! i64;
            if a == 0 { continue; }
            let c = with_alpha(edge, a);
            let left = r.x + i;
            let right = r.x + r.w - 1.0 - i;
            let top = r.y + j;
            let bottom = r.y + r.h - 1.0 - j;
            ui::fill_rect(ctx, ui::rect(left, top, 1.0, 1.0), 0.0, c);
            ui::fill_rect(ctx, ui::rect(right, top, 1.0, 1.0), 0.0, c);
            ui::fill_rect(ctx, ui::rect(left, bottom, 1.0, 1.0), 0.0, c);
            ui::fill_rect(ctx, ui::rect(right, bottom, 1.0, 1.0), 0.0, c);
        }
    }
}

// How much of pixel (i, j) of a corner's square a 1 px arc of `radius`
// covers: 4 by 4 samples, each inside the ring or not.
fn arc_cover(i: i64, j: i64, radius: f32) -> f32 {
    var hits = 0;
    for sx in 4 {
        for sy in 4 {
            let dx = radius - (i + (sx + 0.5) / 4.0);
            let dy = radius - (j + (sy + 0.5) / 4.0);
            let d = sqrt(dx * dx + dy * dy);
            if d <= radius && d >= radius - 1.0 { hits++; }
        }
    }
    return hits / 16.0;
}

// An icon glyph centred in a 13 px box at `x` (TextBlock.icon's em).
fn icon_at(ctx: ui::Context, x: f32, r: ui::Rect, glyph: const u8[:], color: ui::Color) {
    let gw = ui::text_width(fonts.text, glyph);
    text_at(ctx, x + (ICON_BOX - gw) * 0.5, r, glyph, fonts.text, color);
}

// A button's font: chips are 11 px, the rest 12.
fn font_of(k: ButtonKind) -> ui::Font { if k.radius == CHIP.radius { fonts.small } else { fonts.text } }

// How wide a button of kind `k` is with `icon` (or none) and `label`.
// Fluent keeps a bordered button's 1 px border inside its padding, and
// Avalonia's layout rounds the width up.
fn button_w(k: ButtonKind, icon: const u8[:], label: const u8[:]) -> f32 {
    var w = ceil(2.0 * (k.side + k.edge) + content_w(k, icon, label));
    if k.h == DIALOG.h { w = max(w, DIALOG_MIN_W); }
    return w;
}

// The icon, the gap and the label of a button of kind `k`.
fn content_w(k: ButtonKind, icon: const u8[:], label: const u8[:]) -> f32 {
    var w: f32 = 0.0;
    if icon.len > 0 { w += ICON_BOX; }
    if label.len > 0 { w += ui::text_width(font_of(k), label) + (if icon.len > 0 { k.gap } else { 0.0 }); }
    return w;
}

// The button's place in its layout slot: as high as its kind, centred.
fn place(slot: ui::Rect, k: ButtonKind) -> ui::Rect { ui::rect(slot.x, slot.y + (slot.h - k.h) * 0.5, slot.w, k.h) }

// --- tooltips (Fluent's ToolTip) ---

// Avalonia's ToolTip.ShowDelay, and where the tip opens: 2 px right of
// the pointer and 20 below it.
let TIP_DELAY: f32 = 0.4;
let TIP_DROP: f32 = 19.0;

// The tip asked for this frame and the last (its text's hash), and how
// long it has been.
var tip_hash: u64 = 0;
var tip_wait: f32 = 0.0;
var tip_asked = false;

// At the start of each frame: a tip not asked for last frame starts over.
fn tips_frame() {
    if !tip_asked {
        tip_hash = 0;
        tip_wait = 0.0;
    }
    tip_asked = false;
}

// A tooltip with `text`, for the control under the pointer: once the
// pointer has stayed on it TIP_DELAY, a 29 px box (1 px edge, 8 px in,
// 4 px corners) under the pointer, at the pointer's left or, where it
// would run off the screen, its right.
fn show_tip(ctx: ui::Context, text: const u8[:]) {
    if text.len == 0 { return; }
    tip_asked = true;
    let h = ::hash(text);
    if h != tip_hash {
        tip_hash = h;
        tip_wait = 0.0;
    }
    if tip_wait < TIP_DELAY {
        tip_wait += ui::delta_time(ctx);
        // An idle frame waits for input; this changing speck keeps them coming while the delay runs.
        let m = ui::input_mouse(ctx).pos;
        ui::fill_rect(ctx, ui::rect(m.x + (if (tip_wait * 60.0) as! i64 % 2 == 0 { 1.0 } else { 2.0 }), m.y, 1.0, 1.0), 0.0, ui::rgba(0, 0, 0, 1));
        return;
    }
    let w = ceil(ui::text_width(fonts.text, text)) + 18.0;
    let screen_w = gfx::screen_size().x / ui::scale(ctx);
    let flip = ui::input_mouse(ctx).pos.x + 1.0 + w > screen_w;
    var st = ui::style(ctx);
    st.window.background = CLEAR;
    st.window.tooltip_border = 0.0;
    st.window.tooltip_padding = float2 { 0.0, 0.0 };
    st.window.spacing = float2 { 0.0, 0.0 };
    ui::push_style(ctx, st);
    if ui::tooltip_begin_offset(ctx, w, if flip { ui::TOP_RIGHT } else { ui::TOP_LEFT }, float2 { if flip { -1.0 } else { 1.0 }, TIP_DROP }) {
        let b = ui::window_get_bounds(ctx);
        let face = ui::rect(b.x, b.y, w, 29.0);
        let clip = ui::window_get_content_region(ctx);
        ui::push_scissor(ctx, face);
        edged(ctx, face, 4.0, pal.popup, tip_edge());
        ui::push_scissor(ctx, clip);
        ui::layout_row_dynamic(ctx, 29.0, 1);
        ui::spacing(ctx, 1);
        text_at(ctx, face.x + 8.0, ui::rect(face.x, face.y - 1.0, w, 29.0), text, fonts.text, pal.text);
        ui::tooltip_end(ctx);
    }
    ui::pop_style(ctx);
}

// ToolTipBorderBrush, as the C# shows it.
fn tip_edge() -> ui::Color { if pal.alt.r == 0 { ui::rgb(20, 20, 20) } else { ui::rgb(210, 210, 210) } }

// What the pointer does to a control in `r`: over it, holding it, a click
// (Fluent buttons act on the release).
struct Press { over: bool, down: bool, click: bool }

fn press(ctx: ui::Context, r: ui::Rect, live: bool) -> Press {
    if !live { return Press { over: false, down: false, click: false }; }
    let over = gate::hovering(ctx, r);
    return Press { over: over, down: over && ui::input_is_mouse_down(ctx, ui::BUTTON_LEFT),
                   click: gate::click_in(ctx, ui::BUTTON_LEFT, r) };
}

// A button's face in `r`: the fill inside its edge, the edge, then the
// icon and label (centred when `centered`, as the pill and dialog classes).
fn face(ctx: ui::Context, r: ui::Rect, k: ButtonKind, icon: const u8[:], label: const u8[:], fill: ui::Color,
        edge: ui::Color, ink: ui::Color, centered: bool) {
    let inner = ui::rect(r.x + k.edge, r.y + k.edge, r.w - 2.0 * k.edge, r.h - 2.0 * k.edge);
    if fill.a > 0 { ui::fill_rect(ctx, inner, max(0.0, k.radius - k.edge), fill); }
    // Avalonia fills a bordered button half a pixel in from its edge, so the
    // edge shows half the fill where the border brush is clear.
    let ring = if edge.a > 0 || k.edge == 0.0 { edge } else { with_alpha(fill, fill.a / 2) };
    edged(ctx, r, k.radius, CLEAR, ring);
    let content = content_w(k, icon, label);
    var x = if centered { r.x + (r.w - content) * 0.5 } else { r.x + k.side + k.edge };
    if icon.len > 0 {
        icon_at(ctx, x, r, icon, ink);
        x += ICON_BOX + k.gap;
    }
    text_at(ctx, x, r, label, font_of(k), ink);
}

// A Fluent Button of kind `k`: BaseLow at rest (none for a tool button),
// ListLow under the pointer, BaseMediumLow pressed; disabled, BaseLow with
// its content at BaseMediumLow, taking no clicks.
fn push_button(ctx: ui::Context, k: ButtonKind, icon: const u8[:], label: const u8[:], tip: const u8[:], enabled: bool,
               filled: bool) -> bool {
    let state, slot = ui::widget(ctx);
    if state == ui::WIDGET_INVALID { return false; }
    let r = place(slot, k);
    let p = press(ctx, r, enabled && state == ui::WIDGET_VALID);
    let fill = if !enabled { base(BASE_LOW) } else if p.down { base(BASE_MEDIUM_LOW) } else if p.over { base(LIST_LOW) }
               else if filled { base(BASE_LOW) } else { CLEAR };
    face(ctx, r, k, icon, label, fill, CLEAR, if enabled { pal.text } else { base(BASE_MEDIUM_LOW) }, k.h == DIALOG.h);
    if tip.len > 0 && gate::hovering(ctx, r) { show_tip(ctx, tip); }
    return p.click;
}

// Button.tool: an icon (and label) on nothing until the pointer is over it.
fn tool(ctx: ui::Context, icon: const u8[:], label: const u8[:], tip: const u8[:], enabled: bool) -> bool {
    return push_button(ctx, TOOL, icon, label, tip, enabled, false);
}

// Button.compact: a small button with Fluent's fill.
fn compact(ctx: ui::Context, icon: const u8[:], label: const u8[:], tip: const u8[:], enabled: bool) -> bool {
    return push_button(ctx, COMPACT, icon, label, tip, enabled, true);
}

// Button.dialog: at least 84 wide, the label centred.
fn dialog_button(ctx: ui::Context, label: const u8[:], enabled: bool) -> bool {
    return push_button(ctx, DIALOG, "", label, "", enabled, true);
}

// A Fluent ToggleButton of kind `k`. Checked: the accent with white
// content. Unchecked: a button's fill when `filled`, at `opacity` with an
// RfBorder edge (the pill class), or nothing (the mode class).
fn toggle(ctx: ui::Context, k: ButtonKind, icon: const u8[:], label: const u8[:], on: bool, tip: const u8[:], filled: bool,
          opacity: f32) -> bool {
    let state, slot = ui::widget(ctx);
    if state == ui::WIDGET_INVALID { return false; }
    let r = place(slot, k);
    let p = press(ctx, r, state == ui::WIDGET_VALID);
    var fill = CLEAR;
    var edge = CLEAR;
    var ink = pal.text;
    if on {
        fill = hex(if p.down { SYSTEM_ACCENT_DARK2 } else if p.over { SYSTEM_ACCENT_DARK1 } else { SYSTEM_ACCENT });
        ink = WHITE;
    } else {
        let a = if p.down { BASE_MEDIUM_LOW } else if p.over { LIST_LOW } else if filled { BASE_LOW } else { 0 };
        fill = base((a * opacity) as! i64);
        if opacity < 1.0 {
            edge = with_alpha(pal.border, (255.0 * opacity) as! i64);
            ink = base((255.0 * opacity) as! i64);
        }
    }
    face(ctx, r, k, icon, label, fill, edge, ink, k.h == PILL.h && k.side == PILL.side);
    if tip.len > 0 && gate::hovering(ctx, r) { show_tip(ctx, tip); }
    return p.click;
}

// ToggleButton.mode: the mode strip's tabs.
fn mode(ctx: ui::Context, icon: const u8[:], label: const u8[:], on: bool, tip: const u8[:]) -> bool {
    return toggle(ctx, MODE, icon, label, on, tip, false, 1.0);
}

// ToggleButton.pill: Gallery / List; 45% opaque until checked.
fn pill(ctx: ui::Context, icon: const u8[:], label: const u8[:], on: bool, tip: const u8[:]) -> bool {
    return toggle(ctx, PILL, icon, label, on, tip, true, 0.45);
}

// ToggleButton.chip: the extension filters, 11 px text on round ends.
fn chip(ctx: ui::Context, label: const u8[:], on: bool) -> bool {
    return toggle(ctx, CHIP, "", label, on, "", true, 1.0);
}

// Fluent's check box in the next place of the row: a 20 px box with a
// BaseMedium edge (BaseHigh under the pointer), the label 8 px after it;
// checked, the accent with a white tick. True when a click changed it.
fn checkbox(ctx: ui::Context, label: const u8[:], value: bool&, tip: const u8[:]) -> bool {
    let state, slot = ui::widget(ctx);
    if state == ui::WIDGET_INVALID { return false; }
    let p = press(ctx, slot, state == ui::WIDGET_VALID);
    let b = ui::rect(slot.x, slot.y + (slot.h - 20.0) * 0.5, 20.0, 20.0);
    if value {
        ui::fill_rect(ctx, b, 3.0, hex(if p.down { SYSTEM_ACCENT_DARK2 } else if p.over { SYSTEM_ACCENT_DARK1 } else { SYSTEM_ACCENT }));
        let tick: float2[3] = [float2 { b.x + 5.0, b.y + 10.5 }, float2 { b.x + 8.5, b.y + 14.0 }, float2 { b.x + 15.0, b.y + 6.5 }];
        ui::stroke_polyline(ctx, tick, 1.6, WHITE);
    } else {
        if p.down { ui::fill_rect(ctx, b, 3.0, base(BASE_MEDIUM_LOW)); }
        edged(ctx, b, 3.0, CLEAR, base(if p.over { 0xff } else { BASE_MEDIUM }));
    }
    text_at(ctx, b.x + 28.0, slot, label, fonts.text, pal.text);
    if tip.len > 0 && gate::hovering(ctx, slot) { show_tip(ctx, tip); }
    if p.click { value = !value; }
    return p.click;
}

// How wide checkbox() is with `label`.
fn checkbox_w(label: const u8[:]) -> f32 { 28.0 + ui::text_width(fonts.text, label) }

// A Fluent text box in the next place of the row, showing `placeholder`
// while empty and without the keys; with the keys, the 2 px accent edge.
// `focus` gives it the keys with its text selected (TextBox.SelectAll).
// Its edge: BaseMedium, BaseMediumHigh under the pointer, the 2 px accent
// with the keys; Nuklear draws the fill and text, the edge is drawn crisp
// here. The placeholder shows while it is empty, with the keys too.
fn field(ctx: ui::Context, text: u8[..256]&, placeholder: const u8[:], focus: bool, flags: i64) -> i64 {
    let r = ui::widget_bounds(ctx);
    let f = if focus { flags | ui::EDIT_AUTO_SELECT } else { flags };
    if focus { ui::edit_focus(ctx, f); }
    var st = ui::style(ctx);
    st.edit.border = 0.0;
    ui::push_style(ctx, st);
    let state = ui::edit_string(ctx, f, text, ui::FILTER_DEFAULT);
    ui::pop_style(ctx);
    if (state & ui::EDIT_ACTIVE) != 0 {
        edged(ctx, r, 3.0, CLEAR, hex(SYSTEM_ACCENT));
        edged(ctx, ui::rect(r.x + 1.0, r.y + 1.0, r.w - 2.0, r.h - 2.0), 2.0, CLEAR, hex(SYSTEM_ACCENT));
    } else {
        edged(ctx, r, 3.0, CLEAR, base(if gate::hovering(ctx, r) { BASE_MEDIUM_HIGH } else { BASE_MEDIUM }));
    }
    if text.len == 0 { text_at(ctx, r.x + 5.0, r, placeholder, fonts.text, base(PLACEHOLDER)); }
    return state;
}

// The tallest a combo box's drop-down grows before it scrolls.
let COMBO_MAX_H: f32 = 320.0;

// A Fluent ComboBox in the next place of the row (24 high): the text box's
// fill and edge (both stronger under the pointer), the item 12 px in a pixel
// above the middle, the drop-down chevron (10 by 5) 10 px from the end; its
// list opens below, the selected item filled as a selected row.
fn combo_box(ctx: ui::Context, items: const u8[:][:], selected: i64&, tip: const u8[:]) -> bool {
    if items.len == 0 { return false; }
    let r = ui::widget_bounds(ctx);
    let hot = gate::hovering(ctx, r);
    let before: i64 = selected;
    let shown = items[clamp(before, 0, items.len - 1)];
    ui::fill_rect(ctx, ui::rect(r.x + 1.0, r.y + 1.0, r.w - 2.0, r.h - 2.0), 2.0, alt(if hot { ALT_MEDIUM } else { ALT_MEDIUM_LOW }));
    edged(ctx, r, 3.0, CLEAR, base(if hot { BASE_MEDIUM_HIGH } else { BASE_MEDIUM }));
    text_at(ctx, r.x + 12.0, ui::rect(r.x, r.y - 1.0, r.w, r.h), shown, fonts.text, pal.text);
    var st = ui::style(ctx);
    st.combo.normal = ui::style_item_color(CLEAR);
    st.combo.hover = ui::style_item_color(CLEAR);
    st.combo.active = ui::style_item_color(CLEAR);
    st.combo.border = 0.0;
    st.combo.label_normal = CLEAR;
    st.combo.label_hover = CLEAR;
    st.combo.label_active = CLEAR;
    st.combo.sym_normal = ui::SYMBOL_NONE;
    st.combo.sym_hover = ui::SYMBOL_NONE;
    st.combo.sym_active = ui::SYMBOL_NONE;
    // Items 27 apart, each across the drop-down 1 px inside its edge: no
    // room kept for a scroll bar while they all fit.
    st.window.combo_padding = float2 { 0.0, 4.0 };
    st.window.spacing = float2 { 0.0, 3.0 };
    let fit = items.len * 27.0 + 14.0;
    if fit <= COMBO_MAX_H { st.window.scrollbar_size = float2 { 0.0, 0.0 }; }
    ui::push_style(ctx, st);
    if ui::combo_begin_label(ctx, shown, float2 { r.w, min(COMBO_MAX_H, fit) }) {
        let outer = gate::enter_popup(ctx);
        // Escape closes it; the keys of what lies under it are blocked this frame (gate::keys_blocked).
        if gfx::key_pressed("Escape") { ui::combo_close(ctx); }
        for it, i in items {
            ui::layout_row_dynamic(ctx, 24.0, 1);
            let state, ir = ui::widget(ctx);
            if state == ui::WIDGET_INVALID { continue; }
            let p = press(ctx, ir, state == ui::WIDGET_VALID);
            row_fill(ctx, ir, i == before, p.over, false);
            text_at(ctx, ir.x + 11.0, ir, it, fonts.text, pal.text);
            if p.click {
                selected = i;
                ui::combo_close(ctx);
            }
        }
        gate::leave(outer);
        ui::combo_end(ctx);
    }
    ui::pop_style(ctx);
    let x = r.x + r.w - 20.0;
    let y = r.y + floor(r.h * 0.5) - 2.0;
    let pts: float2[3] = [float2 { x, y }, float2 { x + 5.0, y + 5.0 }, float2 { x + 10.0, y }];
    ui::stroke_polyline(ctx, pts, 1.0, base(BASE_MEDIUM_HIGH));
    if hot && tip.len > 0 { show_tip(ctx, tip); }
    return selected != before;
}

// A tree or list row's fill: the accent at 60% when selected (80% under the
// pointer), else BaseLow (tree) or ListLow (list) under the pointer.
// A tree item's fill keeps half a pixel off its edge, which shows it at half
// strength, as Avalonia fills a bordered control.
fn row_fill(ctx: ui::Context, r: ui::Rect, selected: bool, hovered: bool, tree: bool) {
    if !selected && !hovered { return; }
    let c = if selected { sys_accent(if hovered { SELECTED_HOVER } else { SELECTED }) }
            else { base(if tree { BASE_LOW } else { LIST_LOW }) };
    if !tree { ui::fill_rect(ctx, r, 0.0, c); return; }
    ui::fill_rect(ctx, ui::rect(r.x + 1.0, r.y + 1.0, r.w - 2.0, r.h - 2.0), 2.0, c);
    edged(ctx, r, 3.0, CLEAR, with_alpha(c, c.a / 2));
}

// ui::list_view with the C#'s rows: 22 apart, no gap or padding between
// them and the edges. list_end() closes what list_begin() opened.
fn list_begin(ctx: ui::Context, id: const u8[:], count: i64) -> ui::ListView, bool {
    return list_begin_padded(ctx, id, count, float2 { 0.0, 0.0 });
}

// list_begin with the rows `padding` in from the list's edges (a TreeView's
// 2, 4). Fluent's scroll bar lies over the rows, so they span the list; a
// Nuklear one takes room beside them, which only a list too long for its
// place gives up.
fn list_begin_padded(ctx: ui::Context, id: const u8[:], count: i64, padding: float2) -> ui::ListView, bool {
    let fits = count * ROW_H + 2.0 * padding.y <= ui::widget_bounds(ctx).h;
    var st = ui::style(ctx);
    st.window.spacing.y = 0.0;
    st.window.group_padding = padding;
    ui::push_style(ctx, st);
    // Rows that fit start at the top: an offset kept from a longer list would hide its first rows.
    if fits { ui::group_set_scroll(ctx, id, 0, 0); }
    let view, open = ui::list_view_begin(ctx, id, if fits { ui::WINDOW_NO_SCROLLBAR } else { 0 }, ROW_H as! i64, count);
    if !open { ui::pop_style(ctx); }
    return view, open;
}

fn list_end(ctx: ui::Context) {
    ui::list_view_end(ctx);
    ui::pop_style(ctx);
}

let INTER = embed_file("fonts/Inter-Regular.ttf");
let INTER_SEMIBOLD = embed_file("fonts/Inter-SemiBold.ttf");
let MONO = embed_file("fonts/JetBrainsMono-Regular.ttf");
let LUCIDE = embed_file("fonts/lucide.ttf");

struct Fonts { atlas: ui::FontAtlas, text: ui::Font, small: ui::Font, bold: ui::Font, mono: ui::Font, title: ui::Font, menu: ui::Font,
               menu_bold: ui::Font, tiny: ui::Font, mono_tiny: ui::Font, icon_big: ui::Font, semibold13: ui::Font,
               semibold15: ui::Font, semibold16: ui::Font }

// Set once by main; pages push fonts.mono / fonts.bold / fonts.title.
var fonts = default<Fonts>();

// Avalonia sizes a font by its em, Nuklear by ascent + descent, so each
// height is the original's em times (ascent - descent) / unitsPerEm:
// Inter 2478/2048, JetBrains Mono 1320/1000. The original used 12 px for
// text and bold, 11 px for small and monospace text, 17 px for titles.
let INTER_SCALE: f32 = 2478.0 / 2048.0;
let MONO_SCALE: f32 = 1320.0 / 1000.0;

// Nuklear merges only into an atlas's first font, so the text font comes
// first and carries the icon glyphs: icons are written into its labels.
fn load_fonts(scale: f32) -> Fonts {
    let a = ui::create_font_atlas();
    let latin: u32[4] = [0x20, 0xff, 0x2013, 0x2026];
    // Glyphs on whole pixels, as hinted text is: Nuklear's half-pixel
    // positions blur every stem over two pixels.
    let config = ui::FontConfig { pixel_snap: true };
    let text = ui::add_font_from_memory(a, INTER, 12.0 * INTER_SCALE, config, latin);
    let range: u32[2] = [icons::FIRST, icons::LAST];
    ui::add_font_from_memory(a, LUCIDE, 12.0 * INTER_SCALE, ui::FontConfig { merge_mode: true, pixel_snap: true }, range);
    // On Windows the C#'s own icons, from the user's Segoe font (gui/segoe.goose).
    if find_segoe() {
        let segoe_range: u32[2] = [icons::SEGOE_FIRST, icons::SEGOE_LAST];
        ui::add_font_from_memory(a, segoe, segoe_height, ui::FontConfig { merge_mode: true, pixel_snap: true }, segoe_range);
        icons::use_segoe();
    }
    let small = ui::add_font_from_memory(a, INTER, 11.0 * INTER_SCALE, config, latin);
    let bold = ui::add_font_from_memory(a, INTER_SEMIBOLD, 12.0 * INTER_SCALE, config, latin);
    let mono = ui::add_font_from_memory(a, MONO, 11.0 * MONO_SCALE, config, latin);
    let title = ui::add_font_from_memory(a, INTER_SEMIBOLD, 17.0 * INTER_SCALE, config, latin);
    // Context menus: Fluent's 14 px (gui/menu.goose).
    let menu = ui::add_font_from_memory(a, INTER, 14.0 * INTER_SCALE, config, latin);
    let menu_bold = ui::add_font_from_memory(a, INTER_SEMIBOLD, 14.0 * INTER_SCALE, config, latin);
    // The gallery cards' 10 px type and dimensions, and their 28 px glyph
    // (an icon font of its own: nothing merges into any but the first).
    let tiny = ui::add_font_from_memory(a, INTER, 10.0 * INTER_SCALE, config, latin);
    let mono_tiny = ui::add_font_from_memory(a, MONO, 10.0 * MONO_SCALE, config, latin);
    // The dialogs' semibold headings.
    let semibold13 = ui::add_font_from_memory(a, INTER_SEMIBOLD, 13.0 * INTER_SCALE, config, latin);
    let semibold15 = ui::add_font_from_memory(a, INTER_SEMIBOLD, 15.0 * INTER_SCALE, config, latin);
    let semibold16 = ui::add_font_from_memory(a, INTER_SEMIBOLD, 16.0 * INTER_SCALE, config, latin);
    let icon_big = if segoe.len > 0 {
        let segoe_range: u32[2] = [icons::SEGOE_FIRST, icons::SEGOE_LAST];
        ui::add_font_from_memory(a, segoe, segoe_height * BIG_ICON / ICON_BOX, ui::FontConfig { pixel_snap: true, fallback_glyph: 0xe735 }, segoe_range)
    } else {
        ui::add_font_from_memory(a, LUCIDE, 12.0 * INTER_SCALE * BIG_ICON / ICON_BOX, ui::FontConfig { pixel_snap: true, fallback_glyph: 0xe176 }, range)
    };
    if !ui::bake(a, scale) { abort(str("ui: cannot bake fonts: ", ui::error())); }
    return Fonts { atlas: a, text: text, small: small, bold: bold, mono: mono, title: title, menu: menu, menu_bold: menu_bold,
                   tiny: tiny, mono_tiny: mono_tiny, icon_big: icon_big, semibold13: semibold13, semibold15: semibold15,
                   semibold16: semibold16 };
}
