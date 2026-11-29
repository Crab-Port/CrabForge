// The export commands: export, export-all, export-area.

import std;
import os;
import core.fsutil;
import core.carve.kind;
import core.carve.resource;
import core.index.asset_category;
import core.index.game_index;
import core.index.cache;
import core.index.model_lookup;
import core.model.mesh;
import core.model.drawable;
import core.model.texture_catalog;
import core.model.embedded_textures;
import core.model.gltf_export;
import core.imaging.png;
import core.awc.decoder;
import cli.text;
import cli.index_view;
import cli.browse;
import cli.places;
namespace cli;

// What ExportEntry wrote ("" for nothing), or an error message where the
// C# threw.
struct Written { what: u8[] = [], error: u8[] = [] }

fn written(what: const u8[:]) -> Written { Written { what: str(what), .. } }
fn failure(error: const u8[:]) -> Written { Written { error: str(error), .. } }

fn export_entry(root: const u8[:], ix: index::Index&, ml: index::ModelLookup&, e: index::Entry, output: const u8[:],
                catalog: model::TextureCatalog&) -> Written {
    let path = archive_file(ix, root, e);
    var stem: u8[>..] = [];
    fsutil::join(stem, output, safe_name(index::name(ix, e)));

    var sys: u8[>..] = [];
    var gfx: u8[>..] = [];
    fn load_res(with_gfx: bool) -> bool { carve::load(path, index::streams_of(ix, e), sys, gfx, with_gfx) }
    let unreadable = str(index::display(ix, e), ": the resource could not be read.");

    if e.tag == "it" || e.tag == "mp" {
        if !load_res(false) { return failure(unreadable); }
        let w, handled = export_place(root, ix, ml, carve::Res { sys: sys, gfx: gfx }, stem, catalog);
        if handled { return w; }
    }
    if e.tag == "td" {
        if !load_res(true) { return failure(unreadable); }
        let r = carve::Res { sys: sys, gfx: gfx };
        var textures: DictTexture[>..] = [];
        dictionary_textures(r, textures);
        index::make_dirs(stem);
        var count = 0;
        for &t in textures {
            var rgba: u8[>..] = [];
            let w, h, mip, ok = model::decode_embedded(r, t.tex, 0, rgba);
            if !ok { continue; }
            var png: u8[>..] = [];
            fsutil::join(png, stem, str(safe_name(t.tex.name), ".png"));
            if !imaging::png_write(png, rgba, w, h) { return failure(str("Could not write '", png, "'.")); }
            count++;
        }
        return if count > 0 { written(str(stem, "/ (", count, " png)")) } else { written("") };
    }
    if index::is_model(e.category) {
        if !load_res(true) { return failure(unreadable); }
        var s = model::MeshSet { .. };
        model::extract_meshes(carve::Res { sys: sys, gfx: gfx }, s, catalog);
        if s.meshes.len > 0 {
            let glb = str(stem, ".glb");
            let err = model::write_glb(s, glb);
            return if err.len > 0 { failure(err) } else { written(glb) };
        }
    }

    var data: u8[>..] = [];
    if !carve::read_all(path, index::to_carved(e), ix.streams, data) { return failure(unreadable); }
    fn save(ext: const u8[:]) -> Written {
        let file = str(stem, ext);
        return if write_file(file, data) { written(file) } else { failure(str("Could not write '", file, "'.")) };
    }
    match e.kind {
        Audio => {
            let tracks = awc::decode(data);
            for t, i in tracks {
                var wav: u8[>..] = [];
                awc::write_wav(wav, t);
                var file: u8[>..] = [];
                format(file, stem, "_");
                format_int(file, i, 10, 2, '0');
                file.append(".wav");
                if !write_file(file, wav) { return failure(str("Could not write '", file, "'.")); }
            }
            return if tracks.len > 0 { written(str(stem, "_*.wav (", tracks.len, " tracks)")) } else { written("") };
        },
        Video => { return save(".bk2"); },
        Png => { return save(".png"); },
        Xml => { return save(".xml"); },
        Text => { return save(".txt"); },
        _ => { return save(".bin"); },
    }
}

fn cmd_export(root: const u8[:], name: const u8[:], output: const u8[:]) -> i32 {
    var ix = index::Index { .. };
    load(ix, root);
    let row = find_entry(ix, name);
    if row < 0 { return 1; }
    let e = ix.entries[row];
    index::make_dirs(output);
    var ml = index::ModelLookup { .. };
    index::build_model_lookup(ml, ix);
    var catalog = model::TextureCatalog { .. };
    model::build_catalog(catalog, root, 0);
    let w = export_entry(root, ix, ml, e, output, catalog);
    if w.error.len > 0 { err_line(w.error); return 1; }
    if w.what.len > 0 { print(index::display(ix, e), " -> ", w.what); return 0; }
    print(index::display(ix, e), ": nothing to export");
    return 1;
}

fn cmd_export_all(root: const u8[:], category: const u8[:], output: const u8[:], take: i64) -> i32 {
    var ix = index::Index { .. };
    load(ix, root);
    let cat, ok = parse_category(category);
    if !ok {
        err_line(str("Unknown category '", category, "'. Use one of: ", category_names()));
        return 1;
    }
    var rows: i64[>..] = [];
    for e, i in ix.entries {
        if rows.len >= take { break; }
        if has_category(e, cat) { rows.push(i); }
    }
    var dir: u8[>..] = [];
    fsutil::join(dir, output, category_text(cat));
    index::make_dirs(dir);
    var catalog = model::TextureCatalog { .. };
    model::build_catalog(catalog, root, 0);
    var ml = index::ModelLookup { .. };
    index::build_model_lookup(ml, ix);
    var done = 0;
    var failed = 0;
    for r in rows {
        let w = export_entry(root, ix, ml, ix.entries[r], dir, catalog);
        if w.what.len == 0 { failed++; }
        done++;
        if done % 50 == 0 || done == rows.len {
            write_stdout(str("\r", n0(done), "/", n0(rows.len), " exported, ", n0(failed), " failed"));
        }
    }
    print("");
    print("-> ", dir);
    return 0;
}
