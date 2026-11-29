import std;
import binary;
import core.carve.kind;
import core.hashing.joaat;
import core.model.mesh;
import core.model.texture_catalog;
import core.index.asset_category;
import core.index.game_index;
import core.peds.ped_library;
import core.peds.face_presets;
import core.peds.ped_assembler;
import tests.check;
import tests.fixtures;
namespace peds_test;

let SYS: u64 = 0x50000000;
let TEST_ALBEDO: u64 = 0x1111222233334444;
let TEST_NORMAL: u64 = 0x5555666677778888;
let DIRECTORY_ORDER: u32[13] = [0x105, 0x2bd0ee02, 0x106, 0xf795e8ba, 0xa9d57751, 0x67e54cb2, 0x4a, 0x37e52277,
                                0x8dcb4cf5, 0x3d780b74, 0x14, 0x100, 0x101];

fn put32(b: u8[:], at: i64, v: u32) { check::put32(b, at, v); }
fn put64(b: u8[:], at: i64, v: u64) { for k in 8 { b[at + k] = ((v >> (8 * k)) & 0xff) as! u8; } }
fn reference(word: i64, kind: i64) -> u64 { (word as u64 << 22) | kind as u64 }

fn preset_resource() -> u8[>..] {
    var sys: u8[>..] = [];
    push_n(sys, 0, 0x800);
    let records = 0x60;
    let pool = 0x200;
    let tags = 0x300;
    let dir = 0x400;
    let presets = 0x500;
    put64(sys, 0x38, SYS | dir as u64);
    for kind, k in DIRECTORY_ORDER {
        var off = 0x700;
        var len = 0;
        if kind == 0x37e52277 { off = records; len = 2 * 0xb8; }
        if kind == peds::HASH_POOL { off = pool; len = 0x10; }
        if kind == peds::TAG_TABLE { off = tags; len = 3 * 0x18; }
        if kind == peds::PRESET_TABLE { off = presets; len = 0x58; }
        put32(sys, dir + 16 * k, kind);
        put32(sys, dir + 16 * k + 4, len as u32);
        put64(sys, dir + 16 * k + 8, SYS | off as u64);
    }

    put32(sys, records + 0xb8, 0x0badf00d);
    put64(sys, records + 0xb8 + 0x10, TEST_ALBEDO);
    put64(sys, records + 0xb8 + 0x18, TEST_NORMAL);

    put32(sys, pool, 0x0a0b0c0d);
    put32(sys, pool + 4, hashing::joaat("cs_testman_head_mr1_lat_000_m_full"));

    put32(sys, tags, 0x01020304);
    put64(sys, tags + 8, 0x100000001);
    put64(sys, tags + 16, reference(0, 7));
    put32(sys, tags + 0x18, peds::DRAWABLE_TAG);
    put64(sys, tags + 0x18 + 8, 0x100000001);
    put64(sys, tags + 0x18 + 16, reference(1, 7));
    put32(sys, tags + 0x30, 0x05060708);
    put64(sys, tags + 0x30 + 16, reference(0, 7));

    put64(sys, presets, 0x0123456789abcdef);
    put64(sys, presets + 8, 0x100000001);
    put64(sys, presets + 0x10, reference(0xb8 / 4, 8));
    put64(sys, presets + 0x18, 0x09090909);
    put64(sys, presets + 0x20, 0xffffff);
    put64(sys, presets + 0x28, 1);
    put64(sys, presets + 0x30, reference(0, 13));
    put32(sys, presets + 0x38, 0x00030003);
    return sys;
}

fn test_faces() {
    var links: peds::FaceLink[>..] = [];
    peds::parse_face_presets(preset_resource(), links);
    check::eq(links.len, 1, "face preset links one head");
    if links.len == 1 {
        check::eq(links[0].drawable, hashing::joaat("cs_testman_head_mr1_lat_000_m_full"), "face preset drawable");
        check::eq(links[0].textures.albedo, TEST_ALBEDO, "face preset albedo");
        check::eq(links[0].textures.normal, TEST_NORMAL, "face preset normal");
    }
    var none: u8[>..] = [];
    push_n(none, 0, 0x100);
    links.clear();
    peds::parse_face_presets(none, links);
    check::eq(links.len, 0, "face preset without directory");

    let cases = [["cs_testman_head_mr1_lat_000_m_full", "mr1", "lat"], ["head_fr1_afr_015_o_full", "fr1", "afr"],
                 ["hc_cs_testguy_head_mr1_cau_000_m", "mr1", "cau"], ["head_mr1_000_x", "mr1", "gen"]];
    for c in cases {
        let body, eth, ok = peds::head_key(c[0]);
        check::that(ok && body == c[1] && eth == c[2], str("head key of ", c[0]));
    }
    let b, e, ok = peds::head_key("cs_testman_shirt_mr1_000");
    check::that(!ok, "no head key without a head");
}

fn test_split() {
    let cases = [
        ["cs_testman_head_mr1_lat_000_m_full", "cs_testman", "head", "mr1"],
        ["cs_test_woman_head_fr1_cau_000_m_full", "cs_test_woman", "head", "fr1"],
        ["player_sample000_00_jacketdenim_fr1_000_loose_o_hl_mid_full", "player_sample000_00", "jacketdenim", "fr1"],
        ["u_f_o_testfem_tanktopcasual_fr1_000_slim_ft_full", "u_f_o_testfem", "tanktopcasual", "fr1"],
    ];
    for c in cases {
        let owner, kind, body, tail, ok = peds::split_piece(c[0]);
        check::that(ok && owner == c[1] && kind == c[2] && body == c[3], str("split ", c[0], ": ", owner, " ", kind, " ", body));
    }
    let o, k, b, t, ok = peds::split_piece("cs_testman_head_mr1_lat_000_m_full");
    check::that(t == "lat_000_m_full", "split tail");
    let o2, k2, b2, t2, ok2 = peds::split_piece("mr1_head_x");
    check::that(!ok2, "a body token too early splits nothing");
}

fn dr(ix: index::Index&, text: const u8[:], size: u64) {
    var e = index::Entry { archive: 0, kind: carve::Kind.RageObj, category: index::Category.Characters, size: size, .. };
    e.offset = (ix.entries.len * 0x1000) as u64;
    e.name_at, e.name_len = index::add_text(ix, text);
    e.tag.append("dr");
    e.first_stream = ix.streams.len;
    e.first_child = ix.children.len;
    e.first_arch = ix.archetypes.len;
    ix.entries.push(e);
}

fn piece_names(lib: peds::PedLibrary&, ix: index::Index&, c: peds::PedCharacter) -> u8[>..] {
    var s: u8[>..] = [];
    for p in peds::pieces_of(lib, c) { format(s, index::name(ix, ix.entries[p.entry]), "|"); }
    return s;
}

fn test_library() {
    var ix = index::Index { .. };
    let at, len = index::add_text(ix, "packs.rpf");
    ix.archives.push(index::Archive { path_at: at, path_len: len, length: 0, stamp: 0, first_entry: 0, entry_count: 0 });
    dr(ix, "cs_testman_head_mr1_lat_000_m_full", 52000);
    dr(ix, "cs_testman_head_mr1_lat_000_m_full", 1050000);
    dr(ix, "cs_testman_head_mr1_lat_000_m_eyes_full", 40000);
    dr(ix, "cs_testman_pantsjeans_mr1_000_slim_mw_long_full", 547000);
    dr(ix, "cs_testman_shirtcasual_mr1_000_regular_h_oc_tu_short_full", 468000);
    dr(ix, "cs_testman_hairpompadour_mr1_000_straight_l04_f03_sb_p_full", 1950);
    dr(ix, "hand_mr1_000_nude_cull", 856000);
    dr(ix, "feet_mr1_000_nude_cull", 397000);
    dr(ix, "hc_testhc_head_mr1_afr_000_m", 855000);
    dr(ix, "legacypedworld_mr1_001_fullbody_ws00_full", 200000);
    dr(ix, "crm_critter_sample_m_00_body_00", 547000);
    dr(ix, "crm_critter_sample_m_00_body_03_corpse_roadkill", 520000);
    dr(ix, "crm_critter_sample_m_00_eye_00", 8000);

    var lib = peds::PedLibrary { .. };
    peds::build_peds(lib, ix);
    var all: u8[>..] = [];
    for c in lib.characters { format(all, peds::character_name(lib, c), "|"); }
    check::that(all == "cs_testman|legacypedworld_mr1_001|crm_critter_sample_m_00|", str("ped characters: ", all));
    if lib.characters.len != 3 { return; }

    let testman = lib.characters[0];
    check::that(testman.body == "mr1", "testman body");
    check::that(testman.kind == peds::PedKind.Cutscene && peds::kind_label(testman.kind) == "Cutscene", "testman kind");
    let head, has_head = peds::head_of(lib, testman);
    check::that(has_head && ix.entries[head.entry].size == 1050000, "the largest head is used");
    let names = piece_names(lib, ix, testman);
    check::that(find(names, "hair") < 0, "hair is skipped");
    check::eq(testman.piece_count, 6, "testman pieces");
    for p in peds::pieces_of(lib, testman) {
        let n = index::name(ix, ix.entries[p.entry]);
        if ends_with(n, "_eyes_full") { check::that(p.slot == peds::PedSlot.Eyes, "eyes slot"); }
        if n == "hand_mr1_000_nude_cull" || n == "feet_mr1_000_nude_cull" { check::that(p.slot == peds::PedSlot.Skin, "base skin slot"); }
    }
    check::that(names == "cs_testman_head_mr1_lat_000_m_full|cs_testman_head_mr1_lat_000_m_eyes_full|cs_testman_pantsjeans_mr1_000_slim_mw_long_full|cs_testman_shirtcasual_mr1_000_regular_h_oc_tu_short_full|hand_mr1_000_nude_cull|feet_mr1_000_nude_cull|",
                str("testman piece order: ", names));
    check::that(lib.characters[1].body == "mr1" && lib.characters[1].kind == peds::PedKind.World, "world ped");
    check::that(piece_names(lib, ix, lib.characters[2]) == "crm_critter_sample_m_00_body_00|crm_critter_sample_m_00_eye_00|", "animal pieces");
    check::eq(peds::find_character(lib, "CS_TESTMAN__"), 0, "find character by name");
    check::eq(peds::find_character(lib, "nobody"), -1, "unknown character");

    // The archive is not there: nothing loads, and nothing breaks.
    var set = model::MeshSet { .. };
    var catalog = model::TextureCatalog { .. };
    var faces = peds::FacePresets { .. };
    var source: u8[>..] = [];
    let no_game = check::tmp("crabforge_no_game");
    peds::assemble_ped(set, lib, testman, ix, no_game, catalog, faces, source);
    check::that(set.meshes.len == 0 && source.len == 0 && peds::textured(set) == 0, "assembling without the game is empty");
    peds::load_face_presets(faces, ix, no_game);
    check::eq(peds::face_count(faces), 0, "no face presets without the game");
}

fn test_textures() {
    var face: u8[>..] = [];
    for y in 10 { for x in 10 { face.push(if x >= 3 && x < 7 && y >= 2 && y < 4 { 200 } else { 10 }); face.push(100); face.push(50); face.push(255); } }
    var tone: u8[>..] = [];
    peds::skin_tone(face, 10, 10, 7, tone);
    check::that(tone.len == 64 && tone[0] == 200 && tone[1] == 100 && tone[2] == 50 && tone[3] == 255, "skin tone is the face's median");
    let mask: u8[8] = [0, 100, 0, 0, 0, 255, 0, 0];
    var shade: u8[>..] = [];
    peds::cloth(mask, shade);
    check::that(shade.len == 8 && shade[0] == 110 && shade[3] == 255 && shade[4] == 206, str("cloth shade: ", shade));
}


let CATALOG_HASH: u64 = 0x1111222233334444;   // the 32x32 RGBA8 texture in data/ttpf_store.bin
let HEAD = "cs_testguy_head_mr1_lat_000_m_full";

fn test_assemble() {
    let root = check::tmp("crabforge_peds_test");
    fixtures::remove_tree(root);
    assert(make_dir(root));
    let game = str(root, "/game");
    let textures = str(root, "/textures");
    assert(make_dir(game) && make_dir(textures));

    // Every piece is the synthetic drawable; the head and hand have no texture of their own.
    var file: u8[>..] = [];
    fixtures::rpf_begin(file);
    let names = [HEAD, "cs_testguy_shirtcasual_mr1_000_full", "hand_mr1_000_nude_cull", "feet_mr1_000_nude_cull"];
    for n, k in names {
        var sys: u8[>..] = [];
        var gfx: u8[>..] = [];
        fixtures::named_drawable(sys, gfx, n, k == 1 || k == 3);
        fixtures::rpf_add(file, sys, gfx);
    }
    assert(write_file(str(game, "/peds.rpf"), file));
    var ix = index::Index { .. };
    index::index_game(ix, game, str(root, "/index")) { msg => };
    check::eq(ix.entries.len, 4, "ped game entries");

    var lib = peds::PedLibrary { .. };
    peds::build_peds(lib, ix);
    check::eq(lib.characters.len, 1, "ped game characters");
    if lib.characters.len != 1 { return; }
    let c = lib.characters[0];
    check::that(peds::character_name(lib, c) == "cs_testguy" && c.body == "mr1", "ped game character");
    check::that(piece_names(lib, ix, c) == str(HEAD, "|cs_testguy_shirtcasual_mr1_000_full|hand_mr1_000_nude_cull|feet_mr1_000_nude_cull|"),
                str("ped game pieces: ", piece_names(lib, ix, c)));

    assert(write_file(str(textures, "/a.ttpf"), embed_file("data/ttpf_store.bin")));
    var catalog = model::TextureCatalog { .. };
    model::build_catalog(catalog, textures, 0);
    var faces = peds::FacePresets { .. };
    faces.by_drawable.insert(hashing::joaat(HEAD), peds::FaceTextures { albedo: CATALOG_HASH, normal: 0 });

    var set = model::MeshSet { .. };
    var source: u8[>..] = [];
    peds::assemble_ped(set, lib, c, ix, game, catalog, faces, source);
    check::eq(set.meshes.len, 4, "every piece loaded");
    var groups_ok = set.meshes.len == 4;
    for m, k in set.meshes { if m.group != k { groups_ok = false; } }
    check::that(groups_ok, "each mesh's group is its piece");
    check::that(source == HEAD, "the head wears its own face");
    check::eq(peds::textured(set), 4, "every piece ends up textured");
    if set.meshes.len == 4 {
        let head = set.meshes[0];
        check::that(head.texture >= 0 && head.texture_hash == CATALOG_HASH && set.textures[head.texture].key == CATALOG_HASH,
                    "the face preset's albedo is on the head");
        let hand = set.meshes[2];
        check::that(hand.texture >= 0 && hand.texture_hash == (peds::SKIN_KEY ^ CATALOG_HASH) && set.textures[hand.texture].width == 4,
                    "bare skin gets the face's skin tone");
        check::that(set.meshes[1].texture_name == "test_tex" && set.meshes[3].texture_name == "test_tex", "textured pieces keep their own");
    }
    fixtures::remove_tree(root);
}

fn ::test_peds() {
    peds_test::test_faces();
    peds_test::test_split();
    peds_test::test_library();
    peds_test::test_textures();
    peds_test::test_assemble();
}
