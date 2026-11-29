#!/usr/bin/env bash
# End-to-end check of the CLI: builds it, makes a synthetic game folder
# (archives carved like tests/*_test.goose build them, the TTPF fixture of
# tests/data), indexes it into a temporary XDG_DATA_HOME and compares what
# each command prints. Exits nonzero when a check fails.
#
#   cli/test_cli.sh            (from anywhere; needs goose and python3)

set -u
repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d /tmp/crabforge_cli.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

(cd "$repo" && goose build crabforge.goose -o "$tmp/crabforge") || { echo "FAIL build"; exit 1; }

python3 -I - "$tmp/game" "$repo/tests/data/ttpf_store.bin" <<'PY' || { echo "FAIL fixture"; exit 1; }
import os, struct, sys, zlib

game, ttpf = sys.argv[1], sys.argv[2]


def joaat(text):
    h = 0
    for c in text.lower().encode():
        h = (h + c) & 0xffffffff
        h = (h + (h << 10)) & 0xffffffff
        h ^= h >> 6
    h = (h + (h << 3)) & 0xffffffff
    h ^= h >> 11
    return (h + (h << 15)) & 0xffffffff


def archive(streams, header=None):
    f = bytearray(0x140)
    f[0:4] = b"9FPR"
    struct.pack_into("<I", f, 4, 0x100)
    if header:
        header(f)
    for at, data in streams:
        f += bytes(at - len(f))
        f[at:at + len(data)] = data
    return bytes(f + bytes(16))


def resource(fill, size=0x400):
    sys_page = bytearray(size)
    sys_page[0x10:0x18] = b"0DRP" + struct.pack("<I", 0x2b)
    fill(sys_page)
    return zlib.compress(bytes(sys_page))


def named(name):
    def fill(p):
        p[0x100:0x100 + len(name)] = name
    return fill


def placement(p):
    struct.pack_into("<Q12xH", p, 0x38, 0x50000100, 1)
    struct.pack_into("<IIQ", p, 0x100, 0xce501483, 2 * 0x90, 0x50000200)
    for i in range(2):
        b = 0x200 + i * 0x90
        struct.pack_into("<fffI", p, b + 0x38, 10.0 + 20 * i, 20.0 + 20 * i, 30.0, joaat("xa_tower_big_01"))
        struct.pack_into("<f", p, b + 0x1c, 1.0)
        struct.pack_into("<ffI", p, b + 0x54, 1.0, 1.0, 0xffffffff)


# synthetic_drawable of tests/model_test.goose: one textured quad (embedded
# 16x16 texture "test_tex") as a system page and a graphics page.
def drawable(name):
    sp = lambda o: 0x50000000 | o
    gp = lambda o: 0x60000000 | o
    s, g = bytearray(0xc00), bytearray(0x600)
    s[0x10:0x18] = b"0DRP" + struct.pack("<I", 0x2b)
    s[0xb00:0xb00 + len(name)] = name
    u32 = lambda b, o, v: struct.pack_into("<I", b, o, v)
    u16 = lambda b, o, v: struct.pack_into("<H", b, o, v)
    u64 = lambda b, o, v: struct.pack_into("<Q", b, o, v)
    f32 = lambda b, o, v: struct.pack_into("<f", b, o, v)
    u32(g, 0, 0x3063)
    u32(g, 4, ((0xc0 // 2) << 8) | 0x26)
    u32(g, 8, ((0x90 // 2) << 8) | 0x21)
    u32(g, 12, ((0xa0 // 2) << 8) | 0x42)
    for i, v in enumerate([0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0]):
        f32(g, 0x60 + 4 * i, v)
    up = 0x80000000 | 511 | (511 << 10)
    for o, v in [(0x90, up), (0x94, up), (0x98, up), (0x9c, 0)]:
        u32(g, o, v)
    for i, v in enumerate([0, 0, 1, 0, 1, 1, 0, 1]):
        f32(g, 0xa0 + 4 * i, v)
    for i in range(4):
        u32(g, 0xc0 + 4 * i, 0xff0000ff)
    u16(g, 0x100, 1); u16(g, 0x104, 3); u16(g, 0x108, 4); u16(g, 0x110, 0)
    tri = lambda a, b, c: a | b << 7 | c << 14
    u32(g, 0x11c, tri(0, 1, 2)); u32(g, 0x120, tri(0, 3, 2)); u32(g, 0x124, tri(1, 1, 2))
    for i in range(4):
        u16(g, 0x128 + 2 * i, i)
    for i in range(256):
        u32(g, 0x200 + 4 * i, 0xff0000ff)
    u32(s, 0x108, 0xd0 // 4); u16(s, 0x10c, 4); u16(s, 0x10e, 8); u64(s, 0x118, gp(0))
    u32(s, 0x148, 0x30 // 4); u16(s, 0x14c, 4); u16(s, 0x14e, 9); u64(s, 0x158, gp(0x100))
    u64(s, 0x200, sp(0x100)); u64(s, 0x238, sp(0x280)); u64(s, 0x280, sp(0x140))
    s[0x304:0x308] = b"atem"
    u32(s, 0x300, 0x12345678); u64(s, 0x310, sp(0x800)); u64(s, 0x320, sp(0x480)); u64(s, 0x400, sp(0x300))
    s[0x481] = 2
    u32(s, 0x488, 0xc8e8c282); u32(s, 0x48c, 0); u32(s, 0x490, 0xdeadbeef); u32(s, 0x494, 4)
    u64(s, 0x800, sp(0x680))
    f32(s, 0x808, 0.5); f32(s, 0x80c, -2.25); f32(s, 0x810, 1.0 / 3.0)
    u64(s, 0x508, sp(0x600)); u64(s, 0x510, sp(0x400)); u16(s, 0x518, 1)
    u64(s, 0x630, sp(0x640)); u16(s, 0x638, 1); u64(s, 0x640, sp(0x680)); u64(s, 0x698, gp(0x200))
    u64(s, 0x6b0, sp(0x700)); u16(s, 0x6b8, 16); u16(s, 0x6ba, 16)
    s[0x6bf] = 28
    s[0x6c2] = 1
    s[0x700:0x708] = b"test_tex"
    u64(s, 0x910, sp(0x500)); u64(s, 0x950, sp(0xa00)); u64(s, 0xa00, sp(0xa40)); u16(s, 0xa08, 1)
    u64(s, 0xa40, sp(0xa80)); u64(s, 0xa88, sp(0xac0)); u16(s, 0xa90, 1); u64(s, 0xac0, sp(0x1f8))
    zs = zlib.compress(bytes(s))
    pad = (-len(zs)) % 16
    return zs + bytes(pad) + zlib.compress(bytes(g))


def header(f):
    struct.pack_into("<III", f, 4, 0x100, 0x40, 0x1234)
    struct.pack_into(">Q", f, 0x10, 0x0123456789abcdef)
    struct.pack_into("<IIHHIIII", f, 0x18, 293376, 336, 0, 0, 5, 0xdeadbeef, 2, 16)


bk2 = bytearray(2048)
bk2[0:4] = b"KB2g"
struct.pack_into("<IIIIIIII", bk2, 4, len(bk2) - 8, 30, 0, 30, 640, 360, 30000, 1001)

data = archive([
    (0x1000, zlib.compress(b'<?xml version="1.0"?>\n<root>hello crab</root>\n')),
    (0x2000, zlib.compress(b"This is a plain text file for the CrabForge CLI test.\n" * 3)),
    (0x3000, zlib.compress(bytes([0xfe, 0xed, 0xfa, 0xce]) + bytes(range(256)) * 2)),
    (0x4000, drawable(b"xa_tower_big_01.#dr")),
    (0x5000, resource(named(b"bench_textures.#td"))),
    (0x6000, bytes(bk2)),
    (0x7000, resource(placement)),
    (0x8000, resource(named(b"legacypedworld_ma1_01_fullbody_ws00_full.#dr"), 0x1000)),
    (0x9000, resource(named(b"crc_deer_m_01_head_00.#dr"), 0x1000)),
    (0xa000, resource(named(b"crc_deer_m_01_body_00.#dr"), 0x1000)),
], header)

# Rdna2/Ps09 sample cache of tests/shaders_test.goose (sample_cache).
def words(ws):
    return b"".join(struct.pack("<I", w) for w in ws)


code = words([0, 0, 0, 0, 0, 0, 0xd5800000, 0x03fe0100, 0,
              0x7e0002ff, 0x3f800000, 0x06020300, 0xbf8cc07f, 0xf8001811, 0x80808007, 0xbf810000])
c1 = 0x80 + 0x70
c2 = c1 + 0x18
c3 = c2 + 16
meta = c3 + 16
ps = bytearray(meta + 0x40) + code + code
ps[0:14] = b"PS\0\t  cache-7 "
ps[0x24:0x2c] = b"AMD 23.1"
p32 = lambda o, v: struct.pack_into("<I", ps, o, v)
for o, v in [(0x50, 1), (0x54, 1), (0x58, 2), (0x5c, 2), (0x60, 0x40), (c1 + 8, 0), (c1 + 16, 0), (c1 + 20, 1),
             (c2, 0), (c2 + 4, 0x20), (c2 + 8, 0x20), (c2 + 12, 0x20), (meta + 12, 8 | 8 << 16), (meta + 16, 1),
             (meta + 0x20, 0x41), (meta + 0x24, 0x0302), (meta + 0x28, 0x40), (meta + 0x2c, 3), (meta + 0x30, 16),
             (c3, 0), (c3 + 4, len(code)), (c3 + 8, len(code)), (c3 + 12, len(code))]:
    p32(o, v)
struct.pack_into("<Q", ps, 0x80, 0x1111222233334444)
for slot in range(7):
    p32(0x80 + 0x38 + slot * 8, 1 if slot == 0 else 0xffffffff)
    p32(0x80 + 0x3c + slot * 8, 0xffffffff)
struct.pack_into("<Q", ps, c1, 0xabcdef0012345678)

os.makedirs(game + "/x64/data")
os.makedirs(game + "/textures")
open(game + "/x64/data/test.rpf", "wb").write(data)
open(game + "/shaders.rpf", "wb").write(archive([(0x1000, zlib.compress(bytes(ps)))]))
open(game + "/textures/store.ttpf", "wb").write(open(ttpf, "rb").read())
PY

export XDG_DATA_HOME="$tmp/xdg"
unset RAGEFORGE_RAW CRABFORGE_RAW
export LC_ALL=C
cd "$tmp"
fails=0

# run <args...>: stdout in $out, stderr in $err, exit code in $rc.
run() {
    out=$(./crabforge "$@" 2>"$tmp/stderr")
    rc=$?
    err=$(cat "$tmp/stderr")
}

same() {
    if [[ "$2" == "$3" ]]; then
        echo "ok   $1"
    else
        echo "FAIL $1"
        diff <(printf '%s\n' "$2") <(printf '%s\n' "$3") | sed 's/^/     /'
        fails=$((fails + 1))
    fi
}

# check <label> <exit code> <stdout> <stderr> <args...>
check() {
    local label=$1 want_rc=$2 want_out=$3 want_err=$4
    shift 4
    run "$@"
    same "$label: stdout" "$want_out" "$out"
    same "$label: stderr" "$want_err" "$err"
    same "$label: exit code" "$want_rc" "$rc"
}

# file_is <label> <path> <expected bytes as printf format>
file_is() {
    if [[ -f "$2" ]] && cmp -s "$2" <(printf "$3"); then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}

exists() {
    if [[ -e "$2" ]]; then echo "ok   $1"; else echo "FAIL $1 ($2 missing)"; fails=$((fails + 1)); fi
}

# --- program ---------------------------------------------------------------

run
same "usage: exit code" 0 "$rc"
same "usage: first line" "CrabForge - RAGE engine archive toolkit (RPF9 / TTPF)" "$(printf '%s\n' "$out" | head -n 1)"
same "usage: categories" "Categories: Vehicles, AirSea, Weapons, Characters, Clothing, Animals, Props, World, OtherModels, TextureDicts, Audio, Video, Configs, UiText, Resources, Binary, Shaders, Interiors, MapPlacements" "$(printf '%s\n' "$out" | tail -n 1)"
run bogus
same "unknown command: exit code" 1 "$rc"
run export-area game somewhere -5 out
same "export-area bad radius: usage" "CrabForge - RAGE engine archive toolkit (RPF9 / TTPF) 1" "$(printf '%s\n' "$out" | head -n 1) $rc"
version=$(sed -n 's/^let VERSION = "\(.*\)";$/\1/p' "$repo/core/update/updater.goose")
check "version" 0 "CrabForge $version" "" version
# Offline on purpose: a dead proxy makes curl fail at once, so the check finds nothing.
export https_proxy=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9
check "update --check offline" 0 "Checking for updates...
CrabForge $version is up to date" "" update --check
unset https_proxy HTTPS_PROXY

# --- browse ----------------------------------------------------------------

check "no index yet" 1 "" "No index for 'game'. Run 'crabforge index game' first." categories game
check "index: missing folder" 1 "" "Folder not found: nowhere" index nowhere

run index game
same "index: exit code" 0 "$rc"
same "index: categories" "  Animals                      2
  Other models                 2
  Texture dicts                1
  Video                        1
  Configs (XML/PSO)            1
  UI & Text                    1
  Binary                       1
  Shaders (RDNA2)              1
  Map placements               1" "$(printf '%s\n' "$out" | head -n -1)"
[[ "$(printf '%s\n' "$out" | tail -n 1)" =~ ^11\ entries\ in\ [0-9]+\.[0-9]\ min$ ]]
same "index: summary line" 0 $?
[[ "$err" == *"Indexed 11 entries in 2 archives."* ]]
same "index: progress on stderr" 0 $?
exists "index: cache written" "$tmp/xdg/CrabForge/index/x64_data_test.rpf.rfx"

check "categories" 0 "Animals                         2   (Animals)
Binary                          1   (Binary)
Configs (XML/PSO)               1   (Configs)
Map placements                  1   (MapPlacements)
Other models                    2   (OtherModels)
Shaders (RDNA2)                 1   (Shaders)
Texture dicts                   1   (TextureDicts)
UI & Text                       1   (UiText)
Video                           1   (Video)" "" categories game

check "archives" 0 "shaders.rpf                                       1
x64/data/test.rpf                                10" "" archives game

check "list" 0 "psocache_1000                                      Shaders (RDNA2)    shaders.rpf
xml_1000                                           Configs (XML/PSO)  x64/data/test.rpf
txt_2000                                           UI & Text          x64/data/test.rpf" "" list game unknown 3

check "list category" 0 "crc_deer_m_01_head_00.#dr                          Animals            x64/data/test.rpf
crc_deer_m_01_body_00.#dr                          Animals            x64/data/test.rpf" "" list game animals

check "list numeric category" 0 "xa_tower_big_7000.#mp                              Map placements     x64/data/test.rpf" "" list game 18
check "list category past the enum" 0 "" "" list game 99

check "search" 0 "psocache_1000                                      Shaders (RDNA2)         488 B shaders.rpf
xa_tower_big_01.#dr                                Other models           4.5 KB x64/data/test.rpf
bench_textures.#td                                 Texture dicts          1.0 KB x64/data/test.rpf
8 matches (3 shown)" "" search game E 3

check "search none" 0 "0 matches" "" search game nothing

check "show xml" 0 'xml_1000    Configs (XML/PSO)    46 B    x64/data/test.rpf @ 0x1000
<?xml version="1.0"?>
<root>hello crab</root>' "" show game XML_1000

check "show text" 0 "txt_2000    UI & Text    162 B    x64/data/test.rpf @ 0x2000
This is a plain text file for the CrabForge CLI test.
This is a plain text file for the CrabForge CLI test.
This is a plain text file for the CrabForge CLI test." "" show game txt_2000

run show game bin_3000
same "show binary: hex dump" "bin_3000    Binary    516 B    x64/data/test.rpf @ 0x3000
  00000000  feedface000102030405060708090a0b  ................
  00000010  0c0d0e0f101112131415161718191a1b  ................
  00000020  1c1d1e1f202122232425262728292a2b  .... !\"#\$%&'()*+" "$(printf '%s\n' "$out" | head -n 4)"
same "show binary: 512 bytes" "33   000001f0  ecedeeeff0f1f2f3f4f5f6f7f8f9fafb  ................" \
    "$(printf '%s\n' "$out" | wc -l) $(printf '%s\n' "$out" | tail -n 1)"

check "show model" 0 "xa_tower_big_01.#dr    Other models    4.5 KB    x64/data/test.rpf @ 0x4000
Model: 1 meshes (1 textured), 4 vertices, 2 triangles
  Opaque         4 vertices   texture test_tex 16x16" "" show game xa_tower_big_01

check "show texture dictionary" 0 "bench_textures.#td    Texture dicts    1.0 KB    x64/data/test.rpf @ 0x5000
Texture dictionary: 0 textures" "" show game bench_textures.#td

check "show video" 0 "video_6000_640x360    Video    2.0 KB    x64/data/test.rpf @ 0x6000
Bink 2 video: 640 x 360, 30 frames, 29.97 fps, 1.0 s" "" show game video_6000_640x360

check "show map block" 0 "xa_tower_big_7000.#mp    Map placements    1.0 KB    x64/data/test.rpf @ 0x7000
Map block: 2 objects, 1 models (1 found), 0 rooms, 0 portals, 0 entity sets
Centre (20.0, 30.0, 30.0), radius 14 m
      2 x xa_tower_big_01" "" show game xa_tower_big_7000.#mp

check "show missing" 1 "" "'nothing' is not in the index. Try 'crabforge search'." show game nothing

check "peds" 0 "legacypedworld_ma1_01                        World ped  ma1     1 pieces   legacypedworld_ma1_01_fullbody_ws00_full
crc_deer_m_01                                Animal             2 pieces   crc_deer_m_01_body_00, crc_deer_m_01_head_00
2 characters" "" peds game

check "peds filter" 0 "crc_deer_m_01                                Animal             2 pieces   crc_deer_m_01_body_00, crc_deer_m_01_head_00
1 characters" "" peds game DEER

# --- export ----------------------------------------------------------------

check "export xml" 0 "xml_1000 -> out/xml_1000.xml" "" export game xml_1000 out
file_is "export xml: bytes" out/xml_1000.xml '<?xml version="1.0"?>\n<root>hello crab</root>\n'
check "export text" 0 "txt_2000 -> out/txt_2000.txt" "" export game txt_2000 out
check "export binary" 0 "bin_3000 -> out/bin_3000.bin" "" export game bin_3000 out
check "export model" 0 "xa_tower_big_01.#dr -> out/xa_tower_big_01.glb" "" export game xa_tower_big_01 out
same "export model: glb magic" "glTF" "$(head -c 4 out/xa_tower_big_01.glb)"
check "export resource without meshes" 0 "legacypedworld_ma1_01_fullbody_ws00_full.#dr -> out/legacypedworld_ma1_01_fullbody_ws00_full.bin" "" \
    export game legacypedworld_ma1_01_fullbody_ws00_full out
check "export video" 0 "video_6000_640x360 -> out/video_6000_640x360.bk2" "" export game video_6000_640x360 out
same "export video: size" "2048" "$(wc -c < out/video_6000_640x360.bk2)"
check "export empty texture dictionary" 1 "bench_textures.#td: nothing to export" "" export game bench_textures.#td out
check "export map block" 0 "xa_tower_big_7000.#mp -> out/xa_tower_big_7000.glb" "" export game xa_tower_big_7000 out
same "export map block: glb magic" "glTF" "$(head -c 4 out/xa_tower_big_7000.glb)"

run export-all game othermodels all
same "export-all" "$(printf '\r2/2 exported, 0 failed\n-> all/OtherModels')" "$out"
same "export-all: exit code" 0 "$rc"
exists "export-all: file" all/OtherModels/xa_tower_big_01.glb
check "export-all: unknown category" 1 "" "Unknown category 'cars'. Use one of: Vehicles, AirSea, Weapons, Characters, Clothing, Animals, Props, World, OtherModels, TextureDicts, Audio, Video, Configs, UiText, Resources, Binary, Shaders, Interiors, MapPlacements" export-all game cars all

check "export-area: not a map block" 1 "" "'xml_1000' is not an indexed map block. Try 'crabforge list game MapPlacements'." export-area game xml_1000 50 area
check "export-area" 0 "1 blocks, 2 objects within 50 m
1 models, 2 objects (0 models missing) -> area/xa_tower_big_7000_50m.glb" "" export-area game xa_tower_big_7000 50 area
same "export-area: glb magic" "glTF" "$(head -c 4 area/xa_tower_big_7000_50m.glb)"
check "export-area: nothing in reach" 1 "1 blocks, 0 objects within 2.5 m" "Nothing to export: no mesh has geometry." export-area game xa_tower_big_7000 2.5 area

# --- formats ---------------------------------------------------------------

check "info" 0 "RPF9 archive: test.rpf
  count       : 5
  shape       : hierarchical (flags byte0=0x02)
  key_id      : deadbeef
  toc_end     : 256
  toc_field_b : 64
  names_size  : 4660 (decompressed)
  tail_size   : 192
  toc_hash    : 0123456789abcdef
  layout ok   : True
  toc         : encrypted, not decrypted by CrabForge (entries are located by scanning; paths and file names from the table of contents are unavailable, displayed names come from resource data or are generated)" "" info game/x64/data/test.rpf
check "info: missing" 1 "" "File not found: nope.rpf" info nope.rpf
check "info: not an archive" 1 "" "Not an RPF9 archive: magic mismatch at offset 0." info game/textures/store.ttpf
printf 'short' > short.rpf
check "info: short file" 1 "" "File too small to contain an RPF9 header." info short.rpf

check "ttpf list" 0 "TTPF store: store.ttpf  (5 textures)
    1111222233334444     32x32    R8G8B8A8_UNORM   mips=1 tile=1 size=4096
    5555666677778888     16x16    BC1_UNORM        mips=1 tile=1 size=4096
    0123456789abcdef     16x16    R8G8B8A8_UNORM   mips=1 tile=1 size=4096
    aaaabbbbccccdddd     64x64    R8G8B8A8_UNORM   mips=2 tile=1 size=20480
    feedfacecafebeef      8x8     R8G8B8A8_UNORM   mips=1 tile=1 size=4096" "" ttpf list game/textures/store.ttpf
check "ttpf list: missing" 1 "" "File not found: nope.ttpf" ttpf list nope.ttpf

check "ttpf dump" 0 "Decoded 4 textures, 1 failed -> dump" "" ttpf dump game/textures/store.ttpf dump
same "ttpf dump: files" "1111222233334444.png 5555666677778888.png aaaabbbbccccdddd.png feedfacecafebeef.png" "$(ls dump | tr '\n' ' ' | sed 's/ $//')"
same "ttpf dump: png magic" "89504e47" "$(head -c 4 dump/1111222233334444.png | od -An -tx1 | tr -d ' \n')"
check "ttpf dump: filter reports failures" 0 "Decoded 3 textures, 1 failed -> dump_r8" \
    "0123456789abcdef R8G8B8A8_UNORM 16x16: 4096 bytes in BCPack chunks, no mip outside them (Xbox hardware codec)." \
    ttpf dump game/textures/store.ttpf dump_r8 r8g8
RAGEFORGE_RAW=1 run ttpf dump game/textures/store.ttpf dump_raw BC1
same "ttpf dump RAGEFORGE_RAW" "Decoded 1 textures, 0 failed -> dump_raw|5555666677778888.png 5555666677778888_16x16_m1_t1.raw" \
    "$out|$(ls dump_raw | tr '\n' ' ' | sed 's/ $//')"
CRABFORGE_RAW=1 run ttpf dump game/textures/store.ttpf dump_raw2 BC1
exists "ttpf dump CRABFORGE_RAW" dump_raw2/5555666677778888_16x16_m1_t1.raw

check "ttpf dump-all" 0 "textures/store.ttpf  (4 ok, 1 failed)
Done: 4 textures from 1 stores (1 failed) -> dall" "" ttpf dump-all game dall
exists "ttpf dump-all: png" dall/textures/store/aaaabbbbccccdddd.png
check "ttpf dump-all: missing folder" 1 "" "Folder not found: nowhere" ttpf dump-all nowhere dall

check "shaders" 0 "id cache-7  driver AMD 23.1  graphics PSOs 1  compute PSOs 1  code base 0x168
  Compute            1
  Pixel              1
2 shaders" "" shaders game/shaders.rpf
check "shaders listing" 0 "; shader #0  stage Compute  size 64 bytes  pso 0xabcdef0012345678
; numthreads(8, 8, 1)
; CBV      slot 3  offset 0x40  dwords 16

  0024:  7e0002ff 3f800000                   v_mov_b32                v0, 0x3f800000
  002c:  06020300                            v_add_f32                v1, v0, v1
  0030:  bf8cc07f                            s_waitcnt                lgkmcnt(0)
  0034:  f8001811 80808007                   exp                      mrt1 v7, off, off, off done vm
  003c:  bf810000                            s_endpgm                 " "" shaders game/shaders.rpf 0
check "shaders hlsl" 0 "void PSMain()  // shader #1, lifted from GFX10.3 ISA
{
    v0 = 0x3f800000;
    v1 = v0 + v1;
    // s_waitcnt lgkmcnt(0)
    OUT.mrt1 = (v7, off, off, off);
    return;
}" "" shaders game/shaders.rpf 1 --hlsl
check "shaders coverage" 0 "10 instructions, 0 unresolved (0.000%)" "" shaders game/shaders.rpf --coverage
check "shaders: none in the archive" 1 "" "No PS09 pipeline cache found." shaders game/x64/data/test.rpf

check "materials" 0 "shaders 1, embedded dictionary 0x600 (1 textures)
shader 0 name 0x12345678 pass 0
  param 0xc8e8c282 code 0: embedded 'test_tex' dxgi 28 16x16
  param 0xdeadbeef code 4: value (0.5, -2.25, 0.3333, 0)" "" materials game xa_tower_big_01
check "materials: not a model" 1 "" "'xml_1000' not in the index." materials game xml_1000

if (( fails > 0 )); then echo "$fails check(s) failed"; exit 1; fi
echo "all checks passed"
