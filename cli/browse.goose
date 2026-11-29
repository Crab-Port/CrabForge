// The browsing commands: index, categories, archives, list, search, show.

import std;
import os;
import core.fsutil;
import core.world.ordinal;
import core.carve.kind;
import core.carve.resource;
import core.index.asset_category;
import core.index.game_index;
import core.index.cache;
import core.index.indexer;
import core.index.parallel;
import core.model.mesh;
import core.model.drawable;
import core.model.texture_catalog;
import core.model.texture_dictionary;
import core.model.embedded_textures;
import core.ttpf.format;
import core.awc.decoder;
import core.video.bk2;
import cli.text;
import cli.index_view;
import cli.places;
namespace cli;

let MAX_TEXT_BYTES = 64 * 1024;

fn cmd_index(game_root: const u8[:]) -> i32 {
    if !is_dir(game_root) { err_line(str("Folder not found: ", game_root)); return 1; }
    let start = clock();
    var ix = index::Index { .. };
    index::index_game_parallel(ix, game_root, index_dir()) { msg =>
        var line: u8[>..] = [];
        line.push('\r');
        col(line, msg, 90);
        write_stderr(line);
    };
    write_stderr("\n");
    var counts: i64[32] = [0; 32];
    for e in ix.entries { counts[world::ord(e.category)] += 1; }
    for c in CATEGORY_COUNT {
        if counts[c] == 0 { continue; }
        var line: u8[>..] = [];
        line.append("  ");
        col(line, index::label(cat_of(c as u8)), 20);
        line.push(' ');
        rcol(line, n0(counts[c]), 9);
        print(line);
    }
    print(n0(ix.entries.len), " entries in ", f((clock() - start) / 60.0, 1), " min");
    return 0;
}

fn cmd_categories(root: const u8[:]) -> i32 {
    var ix = index::Index { .. };
    load(ix, root);
    var counts: i64[32] = [0; 32];
    for e in ix.entries { counts[world::ord(e.category)] += 1; }
    var present: u8[>..] = [];
    for c in CATEGORY_COUNT { if counts[c] > 0 { present.push(c as u8); } }
    stable_sort(present) { a, b => compare(index::label(cat_of(a)), index::label(cat_of(b))) < 0 };
    for c in present {
        var line: u8[>..] = [];
        col(line, index::label(cat_of(c)), 22);
        line.push(' ');
        rcol(line, n0(counts[c]), 10);
        format(line, "   (", enum_name(cat_of(c)), ")");
        print(line);
    }
    return if ix.entries.len == 0 { 1 } else { 0 };
}

fn cmd_archives(root: const u8[:]) -> i32 {
    var ix = index::Index { .. };
    load(ix, root);
    var rows: i64[>..] = [];
    for a, i in ix.archives { if a.entry_count > 0 { rows.push(i); } }
    fn path(row: i64) -> const u8[:] {
        let a = ix.archives[row];
        return ix.names[(a.path_at as i64)..a.path_at as i64 + a.path_len];
    }
    stable_sort(rows) { a, b => less_ci(path(a), path(b)) };
    for r in rows {
        var line: u8[>..] = [];
        col(line, path(r), 40);
        line.push(' ');
        rcol(line, n0(ix.archives[r].entry_count), 10);
        print(line);
    }
    return if ix.entries.len == 0 { 1 } else { 0 };
}

// `list` reads the cache without complaining when it is empty, as the C# did.
fn cmd_list(args: u8[:][:]) -> i32 {
    var ix = index::Index { .. };
    index::load_cached(ix, args[1], index_dir());
    var cat = -1;
    var filter = false;
    if args.len >= 3 { cat, filter = parse_category(args[2]); }
    var take = 50;
    if args.len >= 4 { let n, ok = parse_i32(args[3]); if ok { take = n; } }
    var shown = 0;
    for e in ix.entries {
        if shown >= take { break; }
        if filter && !has_category(e, cat) { continue; }
        var line: u8[>..] = [];
        col(line, index::display(ix, e), 50);
        line.push(' ');
        col(line, index::label(e.category), 18);
        line.push(' ');
        line.append(index::archive_path(ix, e));
        print(line);
        shown++;
    }
    return 0;
}

fn cmd_search(root: const u8[:], text: const u8[:], take: i64) -> i32 {
    var ix = index::Index { .. };
    load(ix, root);
    var hits = 0;
    for e in ix.entries {
        if !contains_ci(index::name(ix, e), text) { continue; }
        if hits < take {
            var line: u8[>..] = [];
            col(line, index::display(ix, e), 50);
            line.push(' ');
            col(line, index::label(e.category), 18);
            line.push(' ');
            rcol(line, size_text(e.size), 10);
            line.push(' ');
            line.append(index::archive_path(ix, e));
            print(line);
        }
        hits++;
    }
    if hits > take { print(n0(hits), " matches (", take, " shown)"); } else { print(n0(hits), " matches"); }
    return 0;
}

fn cmd_show(root: const u8[:], name: const u8[:]) -> i32 {
    var ix = index::Index { .. };
    load(ix, root);
    let row = find_entry(ix, name);
    if row < 0 { return 1; }
    let e = ix.entries[row];
    let path = archive_file(ix, root, e);
    let carved = index::to_carved(e);
    print(index::display(ix, e), "    ", index::label(e.category), "    ", size_text(e.size), "    ",
          index::archive_path(ix, e), " @ 0x", hex(e.offset));

    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    fn load_res(with_gfx: bool) -> bool {
        if carve::load(path, index::streams_of(ix, e), sys, gfx, with_gfx) { return true; }
        err_line(str(index::display(ix, e), ": the resource could not be read."));
        return false;
    }

    if e.tag == "it" || e.tag == "mp" {
        if !load_res(false) { return 1; }
        if show_place(ix, e, carve::Res { sys: sys, gfx: gfx }) { return 0; }
    }
    if e.tag == "td" {
        if !load_res(true) { return 1; }
        show_texture_dictionary(carve::Res { sys: sys, gfx: gfx });
        return 0;
    }
    if index::is_model(e.category) {
        if !load_res(true) { return 1; }
        var catalog = model::TextureCatalog { .. };
        model::build_catalog(catalog, root);
        show_model(carve::Res { sys: sys, gfx: gfx }, catalog);
        return 0;
    }

    var data: u8[>..] = [];
    if !carve::read_all(path, carved, ix.streams, data) {
        err_line(str(index::display(ix, e), ": the resource could not be read."));
        return 1;
    }
    match e.kind {
        Audio => { print("Audio: ", awc::decode(data).len, " track(s)"); return 0; },
        Video => {
            let bk, ok = video::parse_bk2(data, data.len as u64);
            if ok {
                print("Bink 2 video: ", bk.width, " x ", bk.height, ", ", n0(bk.frames), " frames, ",
                      fps_text(video::fps(bk)), " fps, ", f(video::seconds(bk), 1), " s");
            } else {
                print("Bink 2 video (header not recognised)");
            }
            return 0;
        },
        Xml, Text => {
            var text: u8[>..] = [];
            utf8_clean(text, data[..min(data.len, MAX_TEXT_BYTES)]);
            print(text);
            return 0;
        },
        _ => {},
    }
    var o = 0;
    while o < min(data.len, 512) {
        let r = data[o..min(o + 16, data.len)];
        var line: u8[>..] = [];
        format(line, "  ", hex(o as u64, 8), "  ");
        var hx: u8[>..] = [];
        for b in r { format_uint(hx, b, 16, 2, '0'); }
        col(line, hx, 32);
        line.append("  ");
        for b in r { line.push(if b >= 32 && b < 127 { b } else { '.' }); }
        print(line);
        o += 16;
    }
    return 0;
}

// `{fps:0.##}`: at most two decimals, no trailing zeros.
fn fps_text(v: f64) -> u8[>..] {
    var s = f(v, 2);
    while s.len > 0 && s[s.len - 1] == '0' { s.pop(); }
    if s.len > 0 && s[s.len - 1] == '.' { s.pop(); }
    return s;
}

struct DictTexture { key: i64, tex: model::EmbeddedTexture }

// The dictionary's textures in a fixed order (the C# kept insertion order,
// which follows the texture pointers).
fn dictionary_textures(r: carve::Res, out: DictTexture[>..]&) {
    var d = dictionary<i64, model::EmbeddedTexture> {};
    model::read_texture_dictionary(r, d);
    d.each() { k, t => out.push(DictTexture { key: k, tex: t }); };
    sort(out) { a, b => a.key < b.key };
}

fn show_texture_dictionary(r: carve::Res) {
    var textures: DictTexture[>..] = [];
    dictionary_textures(r, textures);
    stable_sort(textures) { a, b => less_ci(a.tex.name, b.tex.name) };
    print("Texture dictionary: ", textures.len, " textures");
    for t in textures {
        var line: u8[>..] = [];
        line.append("  ");
        col(line, t.tex.name, 40);
        line.push(' ');
        rcol(line, str(t.tex.width), 5);
        line.append(" x ");
        col(line, str(t.tex.height), 5);
        line.push(' ');
        line.append(ttpf::dxgi_name(t.tex.dxgi));
        print(line);
    }
}

fn show_model(r: carve::Res, catalog: model::TextureCatalog&) {
    var s = model::MeshSet { .. };
    model::extract_meshes(r, s, catalog);
    var textured = 0;
    var vertices = 0;
    var triangles = 0;
    for m in s.meshes {
        if m.texture >= 0 { textured++; }
        vertices += m.vertex_count;
        triangles += m.index_count / 3;
    }
    print("Model: ", s.meshes.len, " meshes (", textured, " textured), ", n0(vertices), " vertices, ",
          n0(triangles), " triangles");
    for m in s.meshes {
        var line: u8[>..] = [];
        line.append("  ");
        col(line, enum_name(m.pass), 7);
        line.push(' ');
        rcol(line, n0(m.vertex_count), 8);
        line.append(" vertices   texture ");
        if m.texture_name.len > 0 { line.append(m.texture_name); }
        else if m.has_texture_hash { line.append(hex(m.texture_hash, 16)); }
        else { line.append("none"); }
        line.push(' ');
        if m.texture >= 0 {
            let t = s.textures[m.texture];
            format(line, t.width, "x", t.height);
        } else {
            line.push('-');
        }
        print(line);
    }
}
