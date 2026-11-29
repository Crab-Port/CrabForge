// The browser's categories, judged from an entry's kind, resource tag and
// name (or, for a fragment, the bone names in its skeleton).

import std;
import core.carve.kind;
import core.world.ordinal;
namespace index;

// The order is persisted: an entry's category is saved as its position.
enum Category {
    Vehicles,
    AirSea,
    Weapons,
    Characters,
    Clothing,
    Animals,
    Props,
    World,
    OtherModels,
    TextureDicts,
    Audio,
    Video,
    Configs,
    UiText,
    Resources,
    Binary,
    Shaders,
    Interiors,
    MapPlacements,
}

fn label(c: Category) -> const u8[:] {
    match c {
        Vehicles => "Vehicles",
        AirSea => "Air & Sea",
        Weapons => "Weapons",
        Characters => "Characters",
        Clothing => "Clothing",
        Animals => "Animals",
        Props => "Props",
        World => "World / Map",
        OtherModels => "Other models",
        TextureDicts => "Texture dicts",
        Audio => "Audio",
        Video => "Video",
        Configs => "Configs (XML/PSO)",
        UiText => "UI & Text",
        Resources => "Resources",
        Shaders => "Shaders (RDNA2)",
        Interiors => "Interiors",
        MapPlacements => "Map placements",
        _ => "Binary",
    }
}

fn is_model(c: Category) -> bool { world::ord(c) <= world::ord(Category.OtherModels) }

let ANIMAL_PREFIXES = ["crm_", "crb_", "crf_", "crr_", "cra_", "crc_", "cri_", "a_c_"];
let WEAPON_PREFIXES = ["w_", "wpn_", "weapon_", "weap_"];
let CHARACTER_PREFIXES = ["a_m_", "a_f_", "s_m_", "s_f_", "u_m_", "u_f_", "g_m_", "g_f_", "cs_", "ig_", "mp_",
                          "player_", "head_", "hc_", "char_"];
let PED_RIG_TAGS = ["_mr1_", "_fr1_", "_mb1_", "_fb1_", "_mo1_", "_fo1_"];
let HAIR_BODY_WORDS = ["hair", "beard", "brow", "eyelash", "teeth", "head", "body", "torso", "face"];
let WORLD_PREFIXES = ["int_", "mint_", "veg_", "prefab_", "maptile_", "des_", "glass_", "lo_", "sea_"];
let AIR_SEA_WORDS = ["heli", "plane", "boat", "jet", "yacht", "dinghy", "seashark", "maverick", "buzzard", "cargobob",
                     "frogger", "lazer", "luxor", "shamal", "dodo", "cuban", "mallard", "duster", "titan", "blimp",
                     "submersible", "tug", "jetski", "ship", "helicopter", "airplane", "speedboat", "seaplane"];
let VEHICLE_PARTS = ["_bumper", "_bonnet", "_spoiler", "_exhaust", "_grille", "_skirt", "_fender", "_chassis",
                     "_wheel", "_rim", "_livery", "_windscreen", "_dash", "_steer"];
let VEHICLE_WORDS = ["car", "truck", "bus", "taxi", "police", "van", "bike", "moto", "trailer", "tractor",
                     "ambulance", "firetruck", "coach", "sedan", "coupe", "suv", "pickup", "forklift", "tanker"];
let PROP_WORDS = ["chair", "table", "lamp", "sign", "phone", "laptop", "bottle", "crate", "barrel", "bench", "bin",
                  "trash", "vending", "atm", "sofa", "couch", "stool", "cabinet", "door", "box", "bag", "cup",
                  "plant", "light"];
let PART_TOKENS = ["_dmg", "_livery", "_spoiler", "_exhaust", "_bumper", "_skirt", "_bonnet", "_door_", "_mirror",
                   "_wing_", "_badge", "_trim"];

fn starts_any(s: const u8[:], words: const u8[:][:]) -> bool {
    for w in words { if starts_with(s, w) { return true; } }
    return false;
}

fn has_any(s: const u8[:], words: const u8[:][:]) -> bool {
    for w in words { if find(s, w) >= 0 { return true; } }
    return false;
}

fn is_any(s: const u8[:], words: const u8[:][:]) -> bool {
    for w in words { if s == w { return true; } }
    return false;
}

fn is_digit(c: u8) -> bool { c >= '0' && c <= '9' }
fn is_lower(c: u8) -> bool { c >= 'a' && c <= 'z' }

// ^[a-z]{1,2}_?\d{1,3}[a-z]?_ , every way the regex could backtrack.
fn is_map_zone(s: const u8[:]) -> bool {
    for letters in 1..3 {
        if s.len < letters || !is_lower(s[0]) || (letters == 2 && !is_lower(s[1])) { continue; }
        for under in 0..2 {
            var at = letters;
            if under == 1 { if at >= s.len || s[at] != '_' { continue; } at += 1; }
            for digits in 1..4 {
                var ok = at + digits <= s.len;
                for k in digits { if ok && !is_digit(s[at + k]) { ok = false; } }
                if !ok { continue; }
                let after = at + digits;
                if after < s.len && s[after] == '_' { return true; }
                if after + 1 < s.len && is_lower(s[after]) && s[after + 1] == '_' { return true; }
            }
        }
    }
    return false;
}

fn trim_digits(t: const u8[:]) -> const u8[:] {
    var n = t.len;
    while n > 0 && is_digit(t[n - 1]) { n--; }
    return t[..n];
}

// `name` lowercased (ASCII, which is all a resource name holds).
fn model_category(name: const u8[:]) -> Category {
    var lo: u8[>..] = [];
    lo.append(name);
    to_lower(lo);

    if starts_any(lo, ANIMAL_PREFIXES) { return Category.Animals; }
    if starts_any(lo, WEAPON_PREFIXES) || find(lo, "_weapon") >= 0 || find(lo, "_weap_") >= 0 { return Category.Weapons; }
    if starts_with(lo, "prop_") { return Category.Props; }

    let ped_rig = has_any(lo, PED_RIG_TAGS);
    if starts_with(lo, "gmt_") { return Category.Clothing; }
    if starts_any(lo, CHARACTER_PREFIXES) { return Category.Characters; }
    if ped_rig { return if has_any(lo, HAIR_BODY_WORDS) { Category.Characters } else { Category.Clothing }; }

    if starts_any(lo, WORLD_PREFIXES) || is_map_zone(lo) || find(lo, "_int_") >= 0 || ends_with(lo, "_int") {
        return Category.World;
    }

    var first_token: const u8[:] = lo[0..0];
    var air_sea = false;
    var token_index = 0;
    var start = 0;
    for i in 0..lo.len + 1 {
        if i < lo.len && lo[i] != '_' && lo[i] != '.' { continue; }
        let t = trim_digits(lo[start..i]);
        if token_index == 0 { first_token = t; }
        if is_any(t, AIR_SEA_WORDS) { air_sea = true; }
        token_index++;
        start = i + 1;
    }
    if air_sea { return Category.AirSea; }
    if has_any(lo, VEHICLE_PARTS) || is_any(first_token, VEHICLE_WORDS) { return Category.Vehicles; }
    if has_any(lo, PROP_WORDS) { return Category.Props; }
    return Category.OtherModels;
}

// A fragment big enough to be a whole vehicle, judged by its bone names.
// False for parts and anything without vehicle bones.
fn vehicle_from_skeleton(sys: const u8[:], name: const u8[:]) -> Category, bool {
    var lo: u8[>..] = [];
    lo.append(name);
    to_lower(lo);
    if sys.len < 28000 || has_any(lo, PART_TOKENS) { return Category.Binary, false; }
    if find(sys, "rotor_main") >= 0 || find(sys, "rudder") >= 0 || find(sys, "propeller") >= 0 {
        return Category.AirSea, true;
    }
    if find(sys, "chassis") >= 0 || find(sys, "wheel_lf") >= 0 || find(sys, "bodyshell") >= 0 {
        return Category.Vehicles, true;
    }
    return Category.Binary, false;
}

// An empty tag is C#'s null; `has_skel` says whether `skel` (a skeleton's
// verdict) overrides the name.
fn category_of(kind: carve::Kind, name: const u8[:], tag: const u8[:], skel: Category, has_skel: bool) -> Category {
    match kind {
        Shader => { return Category.Shaders; },
        Audio => { return Category.Audio; },
        Video => { return Category.Video; },
        Xml, Pso => { return Category.Configs; },
        Rbf, Gfx, Text => { return Category.UiText; },
        Dds, Png => { return Category.TextureDicts; },
        _ => {},
    }
    if tag == "td" { return Category.TextureDicts; }
    if tag == "it" { return Category.Interiors; }
    if tag == "mp" { return Category.MapPlacements; }
    if tag != "dr" && tag != "ft" {
        return match kind { Resource, RageObj => Category.Resources, _ => Category.Binary };
    }
    return if has_skel { skel } else { model_category(name) };
}
