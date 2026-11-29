"""Builds a tiny synthetic game folder for test_probe.sh.

Usage: python3 -I tools/probe/make_fixture.py <out_dir> <ttpf_store.bin>

<out_dir>/fix.rpf holds two drawables (a tower and its LOD model), an HD map
block whose entities link to the LOD block's entity, the LOD block, and an
archetype definition file. The TTPF store is copied in as tex.ttpf. Only
struct and zlib are used. Prints the names the index will give the blocks.
"""
import os
import shutil
import struct
import sys
import zlib

SYS = 0x50000000
GFX = 0x60000000


def joaat(text):
    h = 0
    for ch in text:
        c = ord(ch)
        if ord('A') <= c <= ord('Z'):
            c += 32
        h = (h + c) & 0xffffffff
        h = (h + (h << 10)) & 0xffffffff
        h ^= h >> 6
    h = (h + (h << 3)) & 0xffffffff
    h ^= h >> 11
    h = (h + (h << 15)) & 0xffffffff
    return h


class Page:
    def __init__(self, size):
        self.b = bytearray(size)

    def u8(self, at, v): self.b[at] = v
    def u16(self, at, v): struct.pack_into('<H', self.b, at, v)
    def u32(self, at, v): struct.pack_into('<I', self.b, at, v & 0xffffffff)
    def u64(self, at, v): struct.pack_into('<Q', self.b, at, v)
    def f32(self, at, v): struct.pack_into('<f', self.b, at, v)
    def text(self, at, s): self.b[at:at + len(s)] = s.encode()

    def resource(self, version=0x2b):
        self.text(0x10, '0DRP')
        self.u32(0x14, version)


def drawable(name):
    """The synthetic drawable of tests/model_test.goose, named name.#dr."""
    s, g = Page(0x1100), Page(0x600)
    s.resource()
    s.text(0x1000, name + '.#dr')
    # vertex blob: float positions, colours, normals (one invalid), float uvs
    g.u32(0, 0x3063)
    g.u32(4, ((0xc0 // 2) << 8) | 0x26)
    g.u32(8, ((0x90 // 2) << 8) | 0x21)
    g.u32(12, ((0xa0 // 2) << 8) | 0x42)
    for i, v in enumerate([0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0]):
        g.f32(0x60 + 4 * i, float(v))
    up = 0x80000000 | 511 | (511 << 10)
    for i, w in enumerate([up, up, up, 0]):
        g.u32(0x90 + 4 * i, w)
    for i, v in enumerate([0, 0, 1, 0, 1, 1, 0, 1]):
        g.f32(0xa0 + 4 * i, float(v))
    for i in range(4):
        g.u32(0xc0 + 4 * i, 0xff0000ff)
    # meshlet index buffer: one meshlet, three triangles, four remaps
    g.u16(0x100, 1)
    g.u16(0x104, 3)
    g.u16(0x108, 4)

    def tri(a, b, c): return a | b << 7 | c << 14
    g.u32(0x11c, tri(0, 1, 2))
    g.u32(0x120, tri(0, 3, 2))
    g.u32(0x124, tri(1, 1, 2))
    for i in range(4):
        g.u16(0x128 + 2 * i, i)
    for i in range(256):
        g.u32(0x200 + 4 * i, 0xff0000ff)
    # buffer structs, geometry record and its index buffer holder
    s.u32(0x108, 0xd0 // 4); s.u16(0x10c, 4); s.u16(0x10e, 8); s.u64(0x118, GFX)
    s.u32(0x148, 0x30 // 4); s.u16(0x14c, 4); s.u16(0x14e, 9); s.u64(0x158, GFX | 0x100)
    s.u64(0x200, SYS | 0x100)
    s.u64(0x238, SYS | 0x280)
    s.u64(0x280, SYS | 0x140)
    # shader, its array, parameters and slots
    s.text(0x304, 'atem')
    s.u32(0x300, 0x12345678)
    s.u64(0x310, SYS | 0x800)
    s.u64(0x320, SYS | 0x480)
    s.u64(0x400, SYS | 0x300)
    s.u8(0x481, 2)
    s.u32(0x488, 0xc8e8c282)
    s.u32(0x48c, 0)
    s.u32(0x490, 0xdeadbeef)
    s.u32(0x494, 4)
    s.u64(0x800, SYS | 0x680)
    s.f32(0x808, 0.5); s.f32(0x80c, -2.25); s.f32(0x810, 1.0 / 3.0)
    # shader group with the embedded texture dictionary
    s.u64(0x508, SYS | 0x600)
    s.u64(0x510, SYS | 0x400)
    s.u16(0x518, 1)
    s.u64(0x630, SYS | 0x640)
    s.u16(0x638, 1)
    s.u64(0x640, SYS | 0x680)
    s.u64(0x698, GFX | 0x200)
    s.u64(0x6b0, SYS | 0x700)
    s.u16(0x6b8, 16)
    s.u16(0x6ba, 16)
    s.u8(0x6bf, 28)
    s.u8(0x6c2, 1)
    s.text(0x700, 'test_tex')
    # drawable struct: shader group and a high LOD naming the geometry
    s.u64(0x910, SYS | 0x500)
    s.u64(0x950, SYS | 0xa00)
    s.u64(0xa00, SYS | 0xa40)
    s.u16(0xa08, 1)
    s.u64(0xa40, SYS | 0xa80)
    s.u64(0xa88, SYS | 0xac0)
    s.u16(0xa90, 1)
    s.u64(0xac0, SYS | 0x1f8)
    return bytes(s.b), bytes(g.b)


ENTITIES, BLOCK, PARENTS, PARENTS32 = 0xce501483, 0xd3593fa6, 0x4f, 0x4a


def block(entities, name64, name32, parents):
    """A map block: (pos, archetype, parent link, lod, child lod, level) per entity."""
    s = Page(0x800)
    s.resource()
    fields = [(ENTITIES, 0x90 * len(entities), 0x200), (BLOCK, 0x60, 0x600)]
    if parents:
        fields += [(PARENTS, 8 * len(parents), 0x680), (PARENTS32, 4 * len(parents), 0x6c0)]
    s.u64(0x38, SYS | 0x100)
    s.u16(0x4c, len(fields))
    for k, (h, size, at) in enumerate(fields):
        s.u32(0x100 + 16 * k, h)
        s.u32(0x104 + 16 * k, size)
        s.u64(0x108 + 16 * k, SYS | at)
    for i, (pos, arch, link, lod, child, level) in enumerate(entities):
        b = 0x200 + 0x90 * i
        s.u64(b + 0x08, 0x1000 + i + (name32 << 8))
        s.f32(b + 0x1c, 1.0)
        for k in range(3):
            s.f32(b + 0x38 + 4 * k, pos[k])
        s.u32(b + 0x44, joaat(arch))
        s.u32(b + 0x48, 0x00180090)
        s.f32(b + 0x54, 1.0)
        s.f32(b + 0x58, 1.0)
        s.u32(b + 0x5c, link)
        s.f32(b + 0x60, lod)
        s.f32(b + 0x64, child)
        s.u32(b + 0x70, i)
        s.u8(b + 0x7e, level)
    s.u32(0x608, name32)
    s.u64(0x610, name64)
    s.u32(0x618, len(parents))
    for k, (p64, p32) in enumerate(parents):
        s.u64(0x680 + 8 * k, p64)
        s.u32(0x6c0 + 4 * k, p32)
    return bytes(s.b)


def archetypes(defs):
    s = Page(0x400)
    s.resource()
    s.u64(0x38, SYS | 0x300)
    s.u16(0x4c, 1)
    s.u32(0x300, 0x82d6fc83)
    s.u32(0x304, 0xb8 * len(defs))
    s.u64(0x308, SYS | 0x60)
    for i, (name, lod, radius) in enumerate(defs):
        b = 0x60 + 0xb8 * i
        s.f32(b + 0x38, lod)
        for k, v in enumerate([-1.0, -1.0, 0.0, 1.0, 1.0, 0.0]):
            s.f32(b + 0x40 + 4 * k, v)
        s.f32(b + 0x64, radius)
        s.u32(b + 0x74, joaat(name))
    return bytes(s.b)


def main():
    out, store = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    tower_sys, tower_gfx = drawable('xa_tower_big_01')
    lod_sys, lod_gfx = drawable('xa_tower_lod')
    lod_name, hd_name = 0x1111222233334444, 0x5555666677778888
    hd = block([((10.0, 20.0, 30.0), 'xa_tower_big_01', 0xffff0000, 100.0, 0.0, 0),
                ((30.0, 40.0, 30.0), 'xa_tower_big_01', 0xffff0000, 100.0, 0.0, 0)],
               hd_name, 0x2222, [(lod_name, 0x1111)])
    lod = block([((20.0, 30.0, 30.0), 'xa_tower_lod', 0xffffffff, 500.0, 200.0, 1)], lod_name, 0x1111, [])
    arch = archetypes([('xa_tower_big_01', 150.0, 20.0), ('xa_tower_lod', 1500.0, 60.0)])

    # one file per slot, each a sys stream and, for drawables, a gfx stream right after it
    files = [(tower_sys, tower_gfx), (lod_sys, lod_gfx), (hd, None), (lod, None), (arch, None)]
    slot = 0x4000
    rpf = bytearray(0x400 + slot * len(files))
    rpf[0:4] = b'9FPR'
    struct.pack_into('<I', rpf, 4, 0x1c0)
    offsets = []
    for k, (s, g) in enumerate(files):
        at = 0x400 + slot * k
        offsets.append(at)
        z = zlib.compress(s, 9)
        rpf[at:at + len(z)] = z
        if g is not None:
            gat = (at + len(z) + 15) & ~15
            zg = zlib.compress(g, 9)
            rpf[gat:gat + len(zg)] = zg
    with open(os.path.join(out, 'fix.rpf'), 'wb') as f:
        f.write(rpf)
    shutil.copyfile(store, os.path.join(out, 'tex.ttpf'))
    print(f'hd_block=xa_tower_big_{offsets[2]:x}')
    print(f'lod_block=xa_tower_lod_{offsets[3]:x}')
    print(f'hd_where=fix.rpf@0x{offsets[2]:x}')
    print(f'lod_where=fix.rpf@0x{offsets[3]:x}')
    print(f'arch_where=fix.rpf@0x{offsets[4]:x}')
    print(f'tower_where=fix.rpf@0x{offsets[0]:x}')


main()
