// The shader view: a PS09 cache's shaders, filtered by stage tag or hash,
// and the selected one as an RDNA2 listing or pseudo-HLSL (PreviewViewModel's
// shader half and ViewerWindow's shader grid).

import std;
import gfx;
import ui;
import core.index.game_index;
import core.shaders.ps09;
import core.shaders.rdna2;
import gui.theme;
import gui.viewer.view_text;
namespace viewer;

let MAX_LISTED = 50000;

var sh_entries: shaders::ShaderEntry[>..];
var sh_bindings: shaders::ShaderBinding[>..];
var sh_code_base: i64 = 0;
var sh_hits: i64[>..];              // rows of sh_entries the filter lets through
var sh_selected: i64 = -1;          // a row of sh_hits
var sh_filter: u8[..256];
var sh_applied: u8[..256];
var show_hlsl = false;
var shader_text: u8[>..];
var shader_view_text = TextView { id: "viewer-shader-text" };

fn clear_shaders() {
    sh_entries.clear();
    sh_bindings.clear();
    sh_hits.clear();
    sh_selected = -1;
    sh_filter.clear();
    sh_applied.clear();
    show_hlsl = false;
    shader_text.clear();
    reset_text(shader_view_text);
}

// Ps09Cache.Parse on the viewer's bytes; the info line as the C# had it.
// shortcut: parsed on the main thread (it reads tables, not code); a worker
// would only pay off for caches far larger than the game ships.
fn open_shaders(raw: const u8[:], info: u8[>..]&) -> bool {
    var c = shaders::Ps09Cache { raw: raw };
    if !shaders::parse_ps09(c, raw) { return false; }
    sh_entries.clear();
    sh_entries.append(c.shaders);
    sh_bindings.clear();
    sh_bindings.append(c.bindings);
    sh_code_base = c.code_base;
    info.clear();
    format(info, "Driver ", c.driver, "    ");
    index::format_n0(info, c.shaders.len);
    info.append(" shaders    ");
    index::format_n0(info, c.graphics_psos);
    info.append(" graphics + ");
    index::format_n0(info, c.compute_psos);
    info.append(" compute PSOs");
    apply_shader_filter();
    return true;
}

fn lower_contains(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    var h: u8[>..] = [];
    h.append(hay);
    to_lower(h);
    var n: u8[>..] = [];
    n.append(needle);
    to_lower(n);
    return find(h, n) >= 0;
}

// ApplyShaderFilterAsync: Display or the PSO hash contains the filter.
fn apply_shader_filter() {
    sh_applied.clear();
    sh_applied.append(sh_filter);
    let f = trim(sh_filter);
    sh_hits.clear();
    var hash: u8[>..] = [];
    for e, i in sh_entries {
        if sh_hits.len >= MAX_LISTED { break; }
        if f.len > 0 {
            hash.clear();
            format_uint(hash, e.pso_hash, 16, 16, '0');
            if !lower_contains(shaders::display(e), f) && !lower_contains(hash, f) { continue; }
        }
        sh_hits.push(i);
    }
    sh_selected = if sh_hits.len > 0 { 0 } else { -1 };
    update_shader_text();
}

fn selected_shader(out: shaders::ShaderEntry&) -> bool {
    guard sh_selected >= 0 && sh_selected < sh_hits.len else { return false; }
    out = sh_entries[sh_hits[sh_selected]];
    return true;
}

fn shader_code(e: shaders::ShaderEntry) -> const u8[:] {
    let start = sh_code_base + e.code_offset;
    if start < 0 || start >= data.len { return data[0..0]; }
    return data[start..start + min(e.code_size, data.len - start)];
}

// UpdateShaderTextAsync.
fn update_shader_text() {
    shader_text.clear();
    reset_text(shader_view_text);
    var e = default<shaders::ShaderEntry>();
    guard selected_shader(e) else { return; }
    let code = shader_code(e);
    if show_hlsl {
        shader_text.append(shaders::pseudo_hlsl(e, code));
    } else {
        let b = sh_bindings[e.binding_first..min(sh_bindings.len, e.binding_first + e.binding_count)];
        shader_text.append(shaders::listing(e, b, code));
    }
}

// ViewerWindow's shader grid: a 300 px column with the filter box (Margin 4)
// over the list, a splitter, and the listing in a TextBox (Padding 10,8).
let SHADER_LIST_W: f32 = 300.0;

fn shader_view(ctx: ui::Context, w: f32, h: f32) {
    ui::layout_row_begin(ctx, ui::STATIC, h, 3);
    ui::layout_row_push(ctx, SHADER_LIST_W);
    if padded_group(ctx, "viewer-shader-list", float2 { 0.0, 0.0 }, ui::WINDOW_NO_SCROLLBAR) {
        ui::layout_space_begin(ctx, ui::STATIC, 32.0, 1);
        ui::layout_space_push(ctx, ui::rect(4.0, 4.0, SHADER_LIST_W - 8.0, 24.0));
        theme::field(ctx, sh_filter, "Filter: PS, CS, NGG, RT, hash", false, ui::EDIT_FIELD);
        ui::layout_space_end(ctx);
        if sh_filter != sh_applied { apply_shader_filter(); }
        let list_h = max(20.0, h - 32.0);
        ui::layout_row_dynamic(ctx, list_h, 1);
        let view, open = list_begin(ctx, "viewer-shader-view", sh_hits.len, DICT_ROW_H, list_h);
        if open {
            let f = theme::fonts.mono;
            for i in view.begin..view.end {
                let r, clicked = list_row(ctx, DICT_ROW_H, i == sh_selected);
                theme::text_at(ctx, r.x + 6.0, r, shaders::display(sh_entries[sh_hits[i]]), f, theme::pal.text);
                if clicked && i != sh_selected {
                    sh_selected = i;
                    update_shader_text();
                }
            }
            list_end(ctx);
        }
        ui::group_end(ctx);
    }
    ui::layout_row_push(ctx, SPLITTER_W);
    rule(ctx);
    let pane_w = w - SHADER_LIST_W - SPLITTER_W;
    ui::layout_row_push(ctx, pane_w);
    if padded_group(ctx, "viewer-shader-pane", float2 { 0.0, 0.0 }, ui::WINDOW_NO_SCROLLBAR) {
        text_box(ctx, shader_view_text, shader_text, pane_w, h, 10.0, 8.0, theme::alt(theme::ALT_MEDIUM_LOW));
        ui::group_end(ctx);
    }
    ui::layout_row_end(ctx);
}
