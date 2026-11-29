// PNG writer: 8-bit RGBA, no filtering, one zlib-compressed IDAT.

import std;
import os;
import binary;
import core.deflate;
namespace imaging;

fn crc_table() -> u32[256] {
    var t: u32[256] = [0; 256];
    for n in 256 {
        var c = n as u32;
        for k in 8 { c = if (c & 1) != 0 { (c >> 1) ^ 0xedb88320 } else { c >> 1 }; }
        t[n] = c;
    }
    return t;
}

let CRC_TABLE: u32[256] = crc_table();

fn crc32_update(crc: u32, data: const u8[:]) -> u32 {
    var c = crc;
    for b in data { c = CRC_TABLE[((c ^ b) & 0xff) as i64] ^ (c >> 8); }
    return c;
}

fn write_chunk(out: u8[>..]&, kind: const u8[:], data: const u8[:]) {
    binary::write_u32be(out, data.len as u32);
    out.append(kind);
    out.append(data);
    let crc = crc32_update(crc32_update(0xffffffff, kind), data) ^ 0xffffffff;
    binary::write_u32be(out, crc);
}

// Appends a PNG of the width x height RGBA8 image to `out`. False (and
// nothing appended) when `rgba` is shorter than the image.
fn png_write_to(out: u8[>..]&, rgba: const u8[:], width: u32, height: u32) -> bool {
    let stride = (width as i64) * 4;
    if rgba.len < stride * height { return false; }
    out.append([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);

    var ihdr: u8[>..] = [];
    binary::write_u32be(ihdr, width);
    binary::write_u32be(ihdr, height);
    ihdr.append([8, 6, 0, 0, 0]);       // 8 bits, RGBA, deflate, no filter, no interlace
    write_chunk(out, "IHDR", ihdr);

    var raw: u8[>..] = [];
    for y in height {
        raw.push(0);
        raw.append(rgba[y * stride..(y + 1) * stride]);
    }
    // The row length tells the compressor where the pixel above each one is.
    var idat: u8[>..] = [];
    zlib::compress(raw, idat, stride + 1);
    write_chunk(out, "IDAT", idat);
    write_chunk(out, "IEND", "");
    return true;
}

fn png_write(path: const u8[:], rgba: const u8[:], width: u32, height: u32) -> bool {
    var png: u8[>..] = [];
    return png_write_to(png, rgba, width, height) && write_file(path, png);
}
