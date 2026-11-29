// Characters assembled from the index's drawables by name: a human is an
// owner's head, eyes, one garment per clothing family and base skin; a
// world ped is one full-body drawable; an animal is its parts.

import std;
import dictionary;
import core.world.ordinal;
import core.index.game_index;
namespace peds;

enum PedKind { Cutscene, Story, Unique, Special, Player, World, Animal }

enum PedSlot { Head, Eyes, Clothing, Skin, Part }

struct PedPiece { entry: i64, slot: PedSlot }

// Its name is PedLibrary.names text; its pieces are a PedLibrary.pieces run.
struct PedCharacter { name_at: i64, name_len: i64, kind: PedKind, body: u8[..8], first_piece: i64, piece_count: i64 }

root struct PedLibrary {
    characters: PedCharacter[>..] = [],
    pieces: PedPiece[>..] = [],
    names: u8[>..] = [],
}

let STUB_SIZE: u64 = 4096;

fn kind_label(k: PedKind) -> const u8[:] {
    match k {
        Cutscene => "Cutscene", Story => "Story", Unique => "Unique", Special => "Special",
        Player => "Player", World => "World ped", _ => "Animal",
    }
}

fn character_name(lib: PedLibrary&, c: PedCharacter) -> const u8[:] { lib.names[c.name_at..c.name_at + c.name_len] }

fn pieces_of(lib: PedLibrary&, c: PedCharacter) -> const PedPiece[:] { lib.pieces[c.first_piece..c.first_piece + c.piece_count] }

fn head_of(lib: PedLibrary&, c: PedCharacter) -> PedPiece, bool {
    for p in pieces_of(lib, c) { if p.slot == PedSlot.Head { return p, true; } }
    return PedPiece { entry: -1, slot: PedSlot.Head }, false;
}

fn upper(c: u8) -> u8 { if c >= 'a' && c <= 'z' { c - 32 } else { c } }

// StringComparer.OrdinalIgnoreCase over ASCII: both sides upper-cased.
fn compare_ci(a: const u8[:], b: const u8[:]) -> i64 {
    for i in min(a.len, b.len) {
        let x = upper(a[i]);
        let y = upper(b[i]);
        if x != y { return if x < y { -1 } else { 1 }; }
    }
    return if a.len < b.len { -1 } else if a.len > b.len { 1 } else { 0 };
}

fn equals_ci(a: const u8[:], b: const u8[:]) -> bool { a.len == b.len && compare_ci(a, b) == 0 }

fn is_digit(c: u8) -> bool { c >= '0' && c <= '9' }
fn is_lower(c: u8) -> bool { c >= 'a' && c <= 'z' }

// ^[mf][a-z]{1,2}\d$
fn is_body_token(t: const u8[:]) -> bool {
    if t.len < 3 || t.len > 4 || (t[0] != 'm' && t[0] != 'f') || !is_digit(t[t.len - 1]) { return false; }
    for c in t[1..t.len - 1] { if !is_lower(c) { return false; } }
    return true;
}

// "<owner>_<type>_<body>_<tail>" at the first body token after the second
// '_'-separated part. Slices of `name`.
fn split_piece(name: const u8[:]) -> const u8[:], const u8[:], const u8[:], const u8[:], bool {
    let t = split(name, '_');
    var at = t[0].len + 1;
    var prev = 0;
    for b in 1..t.len {
        let here = at;
        at += t[b].len + 1;
        if !is_body_token(t[b]) { prev = here; continue; }
        if b < 2 { break; }
        let tail = if b + 1 < t.len { name[at..] } else { name[name.len..] };
        return name[..prev - 1], t[b - 1], t[b], tail, true;
    }
    return name[0..0], name[0..0], name[0..0], name[0..0], false;
}

fn kind_of(owner: const u8[:]) -> PedKind, bool {
    if starts_with(owner, "cs_") { return PedKind.Cutscene, true; }
    if starts_with(owner, "player_") { return PedKind.Player, true; }
    if starts_with(owner, "u_") { return PedKind.Unique, true; }
    if starts_with(owner, "sc_") { return PedKind.Special, true; }
    if starts_with(owner, "hc_") { return PedKind.Story, true; }
    return PedKind.Animal, false;
}

let SKIPPED_TYPES = ["hair", "beard", "brows", "lashes", "armpithair", "bodyhair", "stubble", "eyecap"];
let OUTER = ["jacket", "coat", "hoodie", "blazer", "parka", "cardigan", "poncho", "cape", "trenchcoat", "raincoat"];
let TOP = ["shirt", "tshirt", "tanktop", "sweatshirt", "sweater", "polo", "blouse", "top", "crop", "tube", "corset", "bodysuit"];
let BOTTOM = ["pants", "shorts", "skirt", "jeans", "leggings", "trousers", "joggers", "chinos", "basebottoms"];
let FULL = ["dress", "fullbody", "jumpsuit", "overalls", "romper", "robe", "gown", "boilersuit", "swimsuit", "onesie"];
let BRA = ["bra"];
let FEET = ["shoes", "boots", "sneakers", "sandals", "heels", "slippers", "flipflops", "trainers", "loafers"];

fn starts_any(s: const u8[:], words: const u8[:][:]) -> bool {
    for w in words { if starts_with(s, w) { return true; } }
    return false;
}

fn family_of(t: const u8[:]) -> const u8[:] {
    if starts_any(t, OUTER) { return "outer"; }
    if starts_any(t, TOP) { return "top"; }
    if starts_any(t, BOTTOM) { return "bottom"; }
    if starts_any(t, FULL) { return "full"; }
    if starts_any(t, BRA) { return "bra"; }
    if starts_any(t, FEET) { return "feet"; }
    return t;
}

fn preference(name: const u8[:]) -> i64 {
    (if ends_with(name, "_full") { 0 } else { 2 }) + (if find(name, "_alt_") >= 0 || find(name, "_cull_") >= 0 { 1 } else { 0 })
}

// The drawables a character can use: per name (any case) the biggest, if
// it is more than a streaming stub.
root struct Drawables {
    lower: u8[>..] = [],
    by_name: dictionary<const u8[:], i64> = dictionary<const u8[:], i64> {},
    order: i64[>..] = [],
}

fn find_drawable(d: Drawables&, name: const u8[:]) -> i64 {
    var lo: u8[>..] = [];
    lo.append(name);
    to_lower(lo);
    let e = d.by_name.get(lo);
    return if e { e } else { -1 };
}

fn collect_drawables(d: Drawables&, ix: index::Index&) {
    var first: i64[>..] = [];
    for e, i in ix.entries {
        if e.tag != "dr" { continue; }
        let at = d.lower.len;
        d.lower.append(index::name(ix, e));
        to_lower(d.lower[at..]);
        let key = d.lower[at..];
        let known = d.by_name.get(key);
        if known {
            if e.size > ix.entries[known].size { d.by_name.insert(key, i); }
        } else {
            d.by_name.insert(key, i);
            first.push(i);
        }
    }
    for i in first {
        let best = find_drawable(d, index::name(ix, ix.entries[i]));
        if best >= 0 && ix.entries[best].size >= STUB_SIZE { d.order.push(best); }
    }
}

struct HumanPart { entry: i64, owner: i64, kind: const u8[:], body: const u8[:], tail: const u8[:] }

fn add_character(lib: PedLibrary&, text: const u8[:], kind: PedKind, body: const u8[:], first_piece: i64) {
    let at = lib.names.len;
    lib.names.append(text);
    var c = PedCharacter { name_at: at, name_len: text.len, kind: kind, body: [], first_piece: first_piece,
                           piece_count: lib.pieces.len - first_piece };
    c.body.append(body[..min(body.len, c.body.cap)]);
    lib.characters.push(c);
}

fn is_head(p: HumanPart) -> bool { p.kind == "head" && find(p.tail, "eyes") < 0 && find(p.tail, "eyecap") < 0 }
fn is_eyes(p: HumanPart) -> bool { p.kind == "head" && find(p.tail, "eyes") >= 0 }

fn humans(lib: PedLibrary&, ix: index::Index&, d: Drawables&) {
    var parts: HumanPart[>..] = [];
    var owner_keys: u8[>..] = [];
    var owner_index = dictionary<const u8[:], i64> {};
    var owner_names: const u8[:][>..] = [];
    for e in d.order {
        let n = index::name(ix, ix.entries[e]);
        let owner, kind, body, tail, ok = split_piece(n);
        let k, known = kind_of(owner);
        if !ok || !known { continue; }
        let at = owner_keys.len;
        owner_keys.append(owner);
        to_lower(owner_keys[at..]);
        let next = owner_names.len;
        let o = owner_index.get_or_insert(owner_keys[at..], next);
        if o == next { owner_names.push(owner); }
        parts.push(HumanPart { entry: e, owner: o, kind: kind, body: body, tail: tail });
    }
    fn owner_of(text: const u8[:]) -> i64 {
        var lo: u8[>..] = [];
        lo.append(text);
        to_lower(lo);
        let o = owner_index.get(lo);
        return if o { o } else { -1 };
    }
    fn name_of(p: i64) -> const u8[:] { index::name(ix, ix.entries[parts[p].entry]) }
    // The best part by (key, name), first wins ties.
    fn pick_head(list: const i64[:]) -> i64 {
        var best = -1;
        for p in list {
            if best < 0 { best = p; continue; }
            let a = preference(name_of(p));
            let b = preference(name_of(best));
            if a < b || (a == b && compare(name_of(p), name_of(best)) < 0) { best = p; }
        }
        return best;
    }

    // Each owner's parts as one run of `by_owner`, in their original order.
    var by_owner: i64[>..] = [];
    for k in parts.len { by_owner.push(k); }
    stable_sort(by_owner) { a, b => parts[a].owner < parts[b].owner };
    var run_start: i64[>..] = [];
    run_start.resize(owner_names.len + 1, 0);
    for k in by_owner { run_start[parts[k].owner + 1] += 1; }
    for o in owner_names.len { run_start[o + 1] += run_start[o]; }
    fn members(o: i64) -> const i64[:] { by_owner[run_start[o]..run_start[o + 1]] }

    for owner, o in owner_names {
        if starts_with(owner, "hc_cs_") && owner_of(owner[3..]) >= 0 { continue; }
        var heads: i64[>..] = [];
        var eyes: i64[>..] = [];
        var clothing: i64[>..] = [];
        for k in members(o) {
            let p = parts[k];
            if is_head(p) { heads.push(k); }
            if is_eyes(p) { eyes.push(k); }
            if p.kind != "head" && !starts_any(p.kind, SKIPPED_TYPES) { clothing.push(k); }
        }
        if starts_with(owner, "cs_") {
            let donor = owner_of(str("hc_", owner));
            if donor >= 0 {
                let no_heads = heads.len == 0;
                let no_eyes = eyes.len == 0;
                for k in members(donor) {
                    let p = parts[k];
                    if no_heads && is_head(p) { heads.push(k); }
                    if no_eyes && is_eyes(p) { eyes.push(k); }
                }
            }
        }
        if clothing.len == 0 { continue; }

        let first_piece = lib.pieces.len;
        let head = pick_head(heads);
        if head >= 0 {
            lib.pieces.push(PedPiece { entry: parts[head].entry, slot: PedSlot.Head });
            let hn = name_of(head);
            let stem = if ends_with(hn, "_full") { hn[..hn.len - 5] } else { hn };
            let want = str(stem, "_eyes");
            var eye = -1;
            var eye_rank = 0;
            for p in eyes {
                let rank = (if starts_with(name_of(p), want) { 0 } else { 10 }) + preference(name_of(p));
                if eye < 0 || rank < eye_rank { eye = p; eye_rank = rank; }
            }
            if eye >= 0 { lib.pieces.push(PedPiece { entry: parts[eye].entry, slot: PedSlot.Eyes }); }
        }

        stable_sort(clothing) { a, b =>
            preference(name_of(a)) < preference(name_of(b))
            || (preference(name_of(a)) == preference(name_of(b)) && compare(name_of(a), name_of(b)) < 0)
        };
        var chosen: i64[>..] = [];
        var families: const u8[:][>..] = [];
        for p in clothing {
            let f = family_of(parts[p].kind);
            if !contains(families, f) { families.push(f); chosen.push(p); }
        }
        if contains(families, "full") && (contains(families, "top") || contains(families, "bottom")) {
            let k = position(families, "full");
            remove_at(chosen, k);
        }
        stable_sort(chosen) { a, b => compare(name_of(a), name_of(b)) < 0 };
        var has_body = false;
        var has_hands = false;
        var has_feet = false;
        for p in chosen {
            let t = parts[p].kind;
            let skin = starts_with(t, "body");
            lib.pieces.push(PedPiece { entry: parts[p].entry, slot: if skin { PedSlot.Skin } else { PedSlot.Clothing } });
            has_body = has_body || skin;
            has_hands = has_hands || t == "hand" || t == "hands" || starts_with(t, "glove");
            has_feet = has_feet || t == "feet";
        }

        var body = if head >= 0 { parts[head].body } else { most_common_body(parts, members(o)) };
        if !has_body {
            if !has_hands {
                let hand = base_skin(d, "hand", body);
                if hand >= 0 { lib.pieces.push(PedPiece { entry: hand, slot: PedSlot.Skin }); }
            }
            if !has_feet {
                let feet = base_skin(d, "feet", body);
                if feet >= 0 { lib.pieces.push(PedPiece { entry: feet, slot: PedSlot.Skin }); }
            }
        }
        let k, known = kind_of(owner);
        add_character(lib, owner, k, body, first_piece);
    }
}

// The body token most of these parts use, the first one on a tie.
fn most_common_body(parts: const HumanPart[:], members: const i64[:]) -> const u8[:] {
    var counts = dictionary<const u8[:], i64> {};
    for k in members { counts.update(parts[k].body, 0) { it += 1; }; }
    var best = -1;
    var best_count = 0;
    for k in members {
        let n = counts.get(parts[k].body);
        if n && n > best_count { best = k; best_count = n; }
    }
    return if best >= 0 { parts[best].body } else { "" };
}

fn base_skin(d: Drawables&, part: const u8[:], body: const u8[:]) -> i64 {
    for suffix in ["nude_cull", "nude_full"] {
        let e = find_drawable(d, str(part, "_", body, "_000_", suffix));
        if e >= 0 { return e; }
    }
    return -1;
}

fn all_digits(s: const u8[:]) -> bool {
    for c in s { if !is_digit(c) { return false; } }
    return s.len > 0;
}

// ^legacypedworld_([mf][a-z]\d)_\d+_fullbody_ws00_full$: the body token.
fn world_ped_body(n: const u8[:]) -> const u8[:], bool {
    let head = "legacypedworld_";
    let tail = "_fullbody_ws00_full";
    if !starts_with(n, head) || !ends_with(n, tail) || n.len < head.len + 5 + tail.len { return n[0..0], false; }
    let b = n[head.len..head.len + 3];
    if (b[0] != 'm' && b[0] != 'f') || !is_lower(b[1]) || !is_digit(b[2]) || n[head.len + 3] != '_' { return n[0..0], false; }
    if !all_digits(n[head.len + 4..n.len - tail.len]) { return n[0..0], false; }
    return b, true;
}

fn world_peds(lib: PedLibrary&, ix: index::Index&, d: Drawables&) {
    for e in d.order {
        let n = index::name(ix, ix.entries[e]);
        let body, ok = world_ped_body(n);
        if !ok { continue; }
        let first = lib.pieces.len;
        lib.pieces.push(PedPiece { entry: e, slot: PedSlot.Part });
        add_character(lib, n[..find(n, "_fullbody")], PedKind.World, body, first);
    }
}

// ^(cr[a-z](?:_[a-z0-9]+)+?_[mf]_\d\d)_([a-z]+)_00$: the animal's name.
// The part type is the last token before "_00", so the split is unique.
fn animal_of(n: const u8[:]) -> const u8[:], bool {
    if !ends_with(n, "_00") { return n[0..0], false; }
    let rest = n[..n.len - 3];
    let cut = rfind(rest, "_");
    if cut < 0 || cut == rest.len - 1 { return n[0..0], false; }
    for c in rest[cut + 1..] { if !is_lower(c) { return n[0..0], false; } }
    let g = rest[..cut];
    if g.len < 3 + 2 + 5 || g[0] != 'c' || g[1] != 'r' || !is_lower(g[2]) { return n[0..0], false; }
    let sex = g[g.len - 5..];
    if sex[0] != '_' || (sex[1] != 'm' && sex[1] != 'f') || sex[2] != '_' || !is_digit(sex[3]) || !is_digit(sex[4]) {
        return n[0..0], false;
    }
    let middle = g[3..g.len - 5];
    if middle.len < 2 || middle[0] != '_' || middle[middle.len - 1] == '_' { return n[0..0], false; }
    for c, i in middle {
        if c == '_' { if i > 0 && middle[i - 1] == '_' { return n[0..0], false; } continue; }
        if !is_lower(c) && !is_digit(c) { return n[0..0], false; }
    }
    return g, true;
}

fn animals(lib: PedLibrary&, ix: index::Index&, d: Drawables&) {
    var groups = dictionary<const u8[:], i64> {};
    var names: const u8[:][>..] = [];
    var members: PedPiece[>..] = [];
    var group_of: i64[>..] = [];
    for e in d.order {
        let n = index::name(ix, ix.entries[e]);
        let g, ok = animal_of(n);
        if !ok { continue; }
        let next = names.len;
        let k = groups.get_or_insert(g, next);
        if k == next { names.push(g); }
        members.push(PedPiece { entry: e, slot: PedSlot.Part });
        group_of.push(k);
    }
    var by_group: i64[>..] = [];
    for i in members.len { by_group.push(i); }
    stable_sort(by_group) { a, b => group_of[a] < group_of[b] };
    var at = 0;
    for g, k in names {
        var list: PedPiece[>..] = [];
        var has_body = false;
        while at < by_group.len && group_of[by_group[at]] == k {
            let m = members[by_group[at]];
            list.push(m);
            has_body = has_body || ends_with(index::name(ix, ix.entries[m.entry]), "_body_00");
            at++;
        }
        if !has_body { continue; }
        stable_sort(list) { a, b => compare(index::name(ix, ix.entries[a.entry]), index::name(ix, ix.entries[b.entry])) < 0 };
        let first = lib.pieces.len;
        lib.pieces.append(list);
        add_character(lib, g, PedKind.Animal, "", first);
    }
}

// C# PedLibrary.Build: humans, world peds and animals, by kind then name.
fn build_peds(lib: PedLibrary&, ix: index::Index&) {
    lib.characters.clear();
    lib.pieces.clear();
    lib.names.clear();
    var d = Drawables { .. };
    collect_drawables(d, ix);
    humans(lib, ix, d);
    world_peds(lib, ix, d);
    animals(lib, ix, d);
    stable_sort(lib.characters) { a, b =>
        world::ord(a.kind) < world::ord(b.kind)
        || (a.kind == b.kind && compare_ci(character_name(lib, a), character_name(lib, b)) < 0)
    };
}

// The character called `text` (any case, or without trailing '_'s); -1 if none.
fn find_character(lib: PedLibrary&, text: const u8[:]) -> i64 {
    for c, i in lib.characters { if equals_ci(character_name(lib, c), text) { return i; } }
    var n = text.len;
    while n > 0 && text[n - 1] == '_' { n--; }
    for c, i in lib.characters { if equals_ci(character_name(lib, c), text[..n]) { return i; } }
    return -1;
}
