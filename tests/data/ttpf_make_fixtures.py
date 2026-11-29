"""Builds the synthetic TTPF stores tests/ttpf_test.goose opens.

Run from the repo root: python3 -I tests/data/ttpf_make_fixtures.py
Only struct and zlib are used. The GFX10 addressing below is written from
the C# Gfx10Layout, independently of the Goose port, so a decode that
returns the pictures drawn here checks the untiling end to end.
"""
import struct
import zlib

S4K_EQ = {  # (is_x, bit) per address bit, standard 4 KB swizzle
    4: [(1, 0), (1, 1), (0, 0), (0, 1), (0, 2), (1, 2), (0, 3), (1, 3), (0, 4), (1, 4)],
    8: [(1, 0), (0, 0), (0, 1), (1, 1), (1, 2), (0, 2), (1, 3), (0, 3), (1, 4)],
}


def s4k_layout(w, h, mips, bpe):
    eq = S4K_EQ[bpe]
    nx = sum(e[0] for e in eq)
    bw, bh = 1 << nx, 1 << (len(eq) - nx)
    bs = bw * bh * bpe
    log2 = bs.bit_length() - 1
    max_tail = 1 + (1 << (log2 - 9)) if log2 <= 11 else log2 - 4
    dims = [(max(w >> i, 1), max(h >> i, 1)) for i in range(mips)]
    first = mips
    for i, (mw, mh) in enumerate(dims):
        if mw <= bw // 2 and mh <= bh and mips - i <= max_tail:
            first = i
            break
    places = [dict(w=mw, h=mh, off=0, tail=False, tx=0, ty=0) for mw, mh in dims]
    off = bs if first < mips else 0
    for i in range(first - 1, -1, -1):
        mw, mh = dims[i]
        places[i]['off'] = off
        off += (-(-mw // bw) * bw) * (-(-mh // bh) * bh) * bpe
    b256 = {16: (4, 4), 8: (8, 4), 4: (8, 8), 2: (16, 8)}.get(bpe, (16, 16))
    for k in range(first, mips):
        m = max_tail - 1 - (k - first)
        mo = 16 << m if m > 6 else m << 8
        mx = sum(((mo >> (9 + 2 * b)) & 1) << b for b in range(6))
        my = sum(((mo >> (8 + 2 * b)) & 1) << b for b in range(6))
        places[k].update(tail=True, tx=mx * b256[0], ty=my * b256[1])
    return dict(eq=eq, bw=bw, bh=bh, bs=bs, bpe=bpe, mips=places, total=off)


def addr(l, m, x, y):
    def in_block(px, py):
        return sum((((px if isx else py) >> bit) & 1) << k for k, (isx, bit) in enumerate(l['eq']))
    p = l['mips'][m]
    if p['tail']:
        return in_block(x + p['tx'], y + p['ty']) * l['bpe']
    pitch = -(-p['w'] // l['bw'])
    blk = (y // l['bh']) * pitch + x // l['bw']
    return p['off'] + blk * l['bs'] + in_block(x % l['bw'], y % l['bh']) * l['bpe']


def tile(l, m, elem):
    """elem(x, y) -> bytes of one element; returns the tiled level image."""
    out = bytearray(l['total'])
    p = l['mips'][m]
    for y in range(p['h']):
        for x in range(p['w']):
            a = addr(l, m, x, y)
            out[a:a + l['bpe']] = elem(x, y)
    return bytes(out)


def rgba_pixel(x, y):
    return bytes([x * 8, y * 8, (x ^ y) & 0xff, 255 - x])


def bc1_block(bx, by):
    # c0 > c1 and every index 0: the block is c0, flat.
    c0 = 0x8000 | (bx * 9 + by * 3) << 5 | (bx + by * 7) & 31
    return struct.pack('<HHI', c0, 0, 0)


def texture(w, h, dxgi, tile_mode, mips_field, virt):
    d0 = (w - 1) | (h - 1) << 14 | mips_field << 28
    d1 = dxgi << 3 | tile_mode << 24
    loc = (virt - 0x1000) // 0x1000
    return d0, d1, loc


def store(bad_zlib=False):
    rgba = tile(s4k_layout(32, 32, 1, 4), 0, rgba_pixel)          # texture A, 4096 bytes
    bc1 = tile(s4k_layout(4, 4, 1, 8), 0, bc1_block)              # texture B, 4096 bytes
    packed = bytes(range(256)) * 4                                # texture C: an unknown BCPack codec
    z = bytearray(zlib.compress(bc1, 9))
    if bad_zlib:
        z[len(z) // 2] ^= 0x55
    # chunk: (file offset, sub-4K virtual offset, codec flags, payload)
    # The BCPack chunk is not the last one: bcpack_bytes never counts the last chunk.
    chunks = [(0x200, 0, 0x00, rgba), (0x1200, 1, 0x01, bytes(z)), (0x1a00, 2, 0x08, packed),
              (0x1e00, 3, 0x00, bytes(256))]
    table = b''
    for foff, sub, flags, _ in chunks:
        a = (foff >> 8) | ((flags | sub << 6) << 24)
        table += struct.pack('<II', a, 0)
    table += struct.pack('<II', 0, 0)                             # terminator
    n = len(chunks) + 1
    head = b'RDS5' + struct.pack('<II', n, 0x18000) + bytes(12)
    eoff = (0x10 + 8 * n + 0xff) & ~0xff
    textures = [
        (0x1111222233334444, texture(32, 32, 28, 1, 0, 0x1000)),  # A: RGBA8, S4K
        (0x5555666677778888, texture(16, 16, 71, 1, 0, 0x2000)),  # B: BC1, S4K, in the zlib chunk
        (0x0123456789abcdef, texture(16, 16, 28, 1, 0, 0x3000)),  # C: in the BCPack chunk
        (0xaaaabbbbccccdddd, texture(64, 64, 28, 1, 0, 0x10000)), # D: claims 1 mip, spaced for 2
        (0xfeedfacecafebeef, texture(8, 8, 28, 1, 0, 0x15000)),   # E: ends D's span
    ]
    etpf = b'ETPF' + struct.pack('<III', 0, len(textures), 0)
    body = b''.join(struct.pack('<IIQ', *t) for _, t in textures)
    body += b''.join(struct.pack('<Q', hsh) for hsh, _ in textures)
    out = bytearray(head + table)
    out += bytes(eoff - len(out)) + etpf + body
    for foff, _, _, payload in chunks:
        assert len(out) <= foff
        out += bytes(foff - len(out)) + payload
    return bytes(out)


open('tests/data/ttpf_store.bin', 'wb').write(store())
open('tests/data/ttpf_badzlib.bin', 'wb').write(store(bad_zlib=True))
open('tests/data/ttpf_short.bin', 'wb').write(b'RDS5' + struct.pack('<I', 40))
