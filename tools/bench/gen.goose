// A synthetic game for the index benchmark, written straight as RFIX v9
// caches (what `index` would have produced) plus small .rpf stubs whose
// length and modification time the caches name, so load_cached, and the
// C# GameIndexer.LoadCached, accept them. Names, tags, categories, stream
// counts, dictionary children and archetype definitions follow the shapes
// of a real game; everything is seeded, so a scale always gives the same
// game.

import std;
import os;
import vec;
import core.platform;
import core.fsutil;
import core.carve.kind;
import core.carve.carver;
import core.hashing.joaat;
import core.world.archetype_defs;
import core.index.asset_category;
import core.index.game_index;
import core.index.cache;
import core.index.indexer;
namespace bench;

struct Rng { s: u64 }

fn next(r: Rng&) -> u64 {
    r.s += 0x9e3779b97f4a7c15;
    var z = r.s;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn below(r: Rng&, n: i64) -> i64 { (next(r) % (n as u64)) as i64 }

fn pick(r: Rng&, words: const u8[:][:]) -> const u8[:] { words[below(r, words.len)] }

let WORDS = ["bench", "chair", "table", "crate", "barrel", "fence", "wall", "door", "rock", "tree", "bush", "sign",
             "lamp", "pole", "box", "bin", "pipe", "rail", "roof", "stair", "window", "frame", "shelf", "desk",
             "tower", "bridge", "road", "kerb", "dock", "pier", "boat", "tank", "drum", "cable", "plank", "beam",
             "light", "cone", "tyre", "bag", "bottle", "cup", "plate", "phone", "laptop", "vending", "atm", "sofa"];
let MODEL_PREFIXES = ["prop_", "v_", "ch_prop_", "hei_prop_", "xm_prop_", "ba_prop_", "p_", "des_", "int_", "lo_",
                      "veg_", "sea_", "ap1_01_", "dt1_05_", "kt1_09_", "ss1_02_", "id2_14_", "hw1_22_"];
let VEHICLES = ["adder", "zentorno", "buzzard", "maverick", "dinghy", "bus", "taxi", "police", "trailer", "tug",
                "coach", "sanchez", "banshee", "infernus", "cargobob", "frogger", "jetmax", "speeder"];
let VEHICLE_PARTS = ["", "_hi", "_bumper_f", "_bonnet", "_spoiler", "_exhaust", "_wheel", "_livery", "_dash", "_steer"];
let WEAPONS = ["w_ar_carbinerifle", "w_pi_pistol", "w_sg_pumpshotgun", "w_sb_smg", "w_mg_minigun", "w_ex_grenade"];
let PED_OWNERS = ["cs_", "hc_cs_", "u_m_y_", "u_f_y_", "player_", "sc_", "hc_"];
let PED_TYPES = ["head", "hair", "shirtcasual", "pantsjeans", "jacketleather", "shoes", "boots", "dress", "bra",
                 "hand", "gloves", "beard", "tanktop", "shorts", "coat", "hoodie"];
let BODIES = ["mr1", "fr1", "mb1", "fb1"];
let LODS = ["", "", "", "_lod", "_slod1", "_slod2", "_01", "_02", "_a", "_b"];
let SUB_VERSIONS = ["2b", "2a", "7a", "a5", "84", "c0"];

fn hex(out: u8[>..]&, v: u64) { format_uint(out, v, 16); }

fn model_name(r: Rng&, out: u8[>..]&) {
    match below(r, 10) {
        0 => { out.append(pick(r, VEHICLES)); out.append(pick(r, VEHICLE_PARTS)); },
        1 => { out.append(pick(r, WEAPONS)); if below(r, 2) == 0 { out.append("_mag1"); } },
        2 => ped_name(r, out),
        _ => {
            out.append(pick(r, MODEL_PREFIXES));
            out.append(pick(r, WORDS));
            if below(r, 2) == 0 { out.push('_'); out.append(pick(r, WORDS)); }
            out.push('_');
            format_uint(out, below(r, 40) as u64, 10, 2, '0');
            out.append(pick(r, LODS));
        },
    }
}

fn ped_name(r: Rng&, out: u8[>..]&) {
    let body = pick(r, BODIES);
    match below(r, 8) {
        0 => { out.append(if below(r, 2) == 0 { "hand_" } else { "feet_" }); out.append(body); out.append("_000_nude_cull"); },
        1 => { out.append("legacypedworld_"); out.append(body); out.push('_'); format_uint(out, below(r, 400) as u64, 10, 3, '0'); out.append("_fullbody_ws00_full"); },
        2 => { out.append("crm_"); out.append(pick(r, WORDS)); out.append("_m_0"); format_uint(out, below(r, 4) as u64); out.push('_'); out.append(if below(r, 3) == 0 { "body" } else { "eye" }); out.append("_00"); },
        _ => {
            out.append(pick(r, PED_OWNERS));
            out.append(pick(r, WORDS));
            format_uint(out, below(r, 60) as u64);
            out.push('_');
            out.append(pick(r, PED_TYPES));
            out.push('_');
            out.append(body);
            out.append("_000_");
            out.append(if below(r, 2) == 0 { "m_full" } else { "regular_full" });
        },
    }
}

// One entry: name, tag, kind, sub, streams, children, archetypes.
fn add_entry(ix: index::Index&, r: Rng&, archive: i32, offset: u64, models: u8[>..]&, starts: i64[>..]&) {
    var e = index::Entry { archive: archive, offset: offset, .. };
    var text: u8[>..] = [];
    var raw = false;
    let roll = below(r, 100);
    if roll < 30 {
        e.kind = carve::Kind.Resource;
        e.tag.append(if roll < 25 { "dr" } else { "ft" });
        // Names repeat across patch archives.
        if starts.len > 1 && below(r, 20) == 0 {
            let k = below(r, starts.len - 1);
            text.append(models[starts[k]..starts[k + 1]]);
        } else {
            model_name(r, text);
            if below(r, 4) == 0 {
                if starts.len == 0 { starts.push(0); }
                models.append(text);
                starts.push(models.len);
            }
        }
    } else if roll < 38 {
        e.kind = carve::Kind.Resource;
        e.tag.append("td");
        text.append(pick(r, WORDS));
        text.append(if below(r, 2) == 0 { "_txd" } else { "shared" });
        format_uint(text, below(r, 500) as u64);
    } else if roll < 43 {
        e.kind = carve::Kind.Resource;
        e.tag.append(if roll < 42 { "mp" } else { "it" });
        text.append(pick(r, MODEL_PREFIXES));
        text.append(pick(r, WORDS));
        text.push('_');
        hex(text, offset);
        e.bounds = float4 { below(r, 16000) - 8000, below(r, 16000) - 8000, below(r, 300), 10 + below(r, 400) };
    } else if roll < 45 {
        e.kind = carve::Kind.Resource;
        e.tag.append("at");
        text.append("archetypes_");
        hex(text, offset);
        e.first_arch = ix.archetypes.len;
        let n = 20 + below(r, 180);
        for k in n {
            var m: u8[>..] = [];
            model_name(r, m);
            ix.archetypes.push(world::ArchetypeDef { name: hashing::joaat(m), lod_distance: 50 + below(r, 950), radius: 1 + below(r, 60) });
        }
        e.arch_count = n as i32;
    } else if roll < 47 {
        e.kind = carve::Kind.Resource;
        e.tag.append("dd");
        text.append("drawables_");
        hex(text, offset);
        e.first_child = ix.children.len;
        let n = 2 + below(r, 38);
        for k in n {
            var m: u8[>..] = [];
            model_name(r, m);
            ix.children.push(index::Child { hash: hashing::joaat(m), drawable: (0x100 + 0x40 * k) as i32 });
        }
        e.child_count = n as i32;
    } else {
        let kinds = [carve::Kind.Resource, carve::Kind.RageObj, carve::Kind.Xml, carve::Kind.Pso, carve::Kind.Gfx,
                     carve::Kind.Dds, carve::Kind.Text, carve::Kind.Bin, carve::Kind.Audio, carve::Kind.Audio,
                     carve::Kind.Video, carve::Kind.Shader];
        e.kind = kinds[below(r, kinds.len)];
        var ext: u8[..12] = [];
        carve::describe(e.kind, (next(r) & 0xff) as u32, e.sub, ext);
        match e.kind {
            Audio => { e.sub.clear(); format(e.sub, 1 + below(r, 12), "st"); raw = true; },
            Video => { e.sub.clear(); e.sub.append("1280x720"); raw = true; },
            _ => {},
        }
        var ce = carve::Entry { offset: offset, csize: 0, usize: 0, raw_size: 0, first: 0, count: if raw { 0 } else { 1 },
                                kind: e.kind, sub: e.sub, ext: ext };
        index::synthetic_name(text, ce);
    }
    if e.kind == carve::Kind.Resource && e.sub.len == 0 { e.sub.append(pick(r, SUB_VERSIONS)); }
    e.name_at, e.name_len = index::add_text(ix, text);
    e.category = index::category_of(e.kind, text, e.tag, index::Category.Binary, false);
    e.first_stream = ix.streams.len;
    if raw {
        e.size = (4096 + below(r, 4 << 20)) as u64;
    } else {
        let n = 1 + below(r, 8);
        var at = offset;
        for k in n {
            let usize: u64 = if k + 1 < n { 65536 } else { (256 + below(r, 65280)) as u64 };
            let csize = usize / 2 + 16;
            ix.streams.push(carve::ZStream { offset: at, csize: csize, usize: usize });
            at += (csize + 15) & ~(15 as u64);
            e.size += usize;
        }
        e.stream_count = n as i32;
    }
    if e.child_count == 0 { e.first_child = ix.children.len; }
    if e.arch_count == 0 { e.first_arch = ix.archetypes.len; }
    ix.entries.push(e);
}

let FOLDERS = ["x64/levels/gta5", "x64/data/cdimages", "x64/models/cdimages", "update/x64/dlcpacks/patchday1ng",
               "update/x64/dlcpacks/mpheist", "update/x64/dlcpacks/mpbiker", "x64/audio/sfx", "x64/anim"];

// Writes `archives` stubs under <root>/game and their caches under
// <root>/index, `entries` entries in all, and <root>/queries.txt.
fn generate(root: const u8[:], entries: i64, archives: i64) -> bool {
    let game = str(root, "/game");
    let index_dir = str(root, "/index");
    if !index::make_dirs(game) || !index::make_dirs(index_dir) { return false; }
    var r = Rng { s: 0x5eed0000 + entries as u64 };
    var models: u8[>..] = [];
    var starts: i64[>..] = [];
    var ix = index::Index { .. };
    var made = 0;
    for a in archives {
        // Archive sizes vary a lot: a few hold most entries.
        let share = if a % 10 == 0 { 8 } else if a % 3 == 0 { 2 } else { 1 };
        let left = entries - made;
        let quota = if a == archives - 1 { left } else { min(left, entries * share / (archives * 2) + below(r, 64)) };
        let folder = FOLDERS[a % FOLDERS.len];
        let rel = str(folder, "/a", a, ".rpf");
        let path = str(game, "/", rel);
        index::make_dirs(str(game, "/", folder));
        var stub: u8[>..] = [];
        stub.append("9FPR");
        push_n(stub, 0, 60 + a * 16 % 4000);
        if !write_file(path, stub) { return false; }
        let info, ok = platform::stat(path);
        if !ok { return false; }

        index::clear_index(ix);
        let pat, plen = index::add_text(ix, rel);
        ix.archives.push(index::Archive { path_at: pat, path_len: plen, length: info.size, stamp: index::ticks_of(info.mtime_ns),
                                          first_entry: 0, entry_count: quota });
        var offset: u64 = 0x10000;
        for k in quota {
            add_entry(ix, r, 0, offset, models, starts);
            offset += 0x10000 + (below(r, 64) * 16) as u64;
        }
        made += quota;
        var cache: u8[>..] = [];
        index::cache_path(cache, index_dir, rel);
        if !index::save_cache(ix, 0, cache) { return false; }
    }

    // The same queries for both benchmarks: 1000 lookups (display names,
    // bare names in another case, a few misses), then the searches.
    var all = index::Index { .. };
    index::load_rfix(all, game, index_dir);
    var q: u8[>..] = [];
    for k in 1000 {
        let e = all.entries[below(r, all.entries.len)];
        q.append("lookup ");
        match k % 10 {
            0 => format(q, "missing_name_", k),
            1, 2, 3, 4 => q.append(index::display(all, e)),
            _ => { var n: u8[>..] = []; n.append(index::name(all, e)); to_upper(n); q.append(n); },
        }
        q.push('\n');
    }
    for s in ["search prop_", "search _LOD", "search zentorno", "search a", "search xyz_not_there", "search Bench_0"] {
        q.append(s);
        q.push('\n');
    }
    // The archive order load_cached uses, so the C# bench can use it too
    // (its directory walk lists files in another order, and Find answers
    // with the first match).
    var order: u8[>..] = [];
    for a in all.archives {
        order.append(all.names[(a.path_at as i64)..a.path_at as i64 + a.path_len]);
        order.push('\n');
    }
    return write_file(str(root, "/queries.txt"), q) && write_file(str(root, "/archives.txt"), order);
}
