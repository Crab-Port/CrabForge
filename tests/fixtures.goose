// Synthetic game data shared by the tests: a drawable that
// model::extract_meshes decodes, and RPF9 archives built from resource
// pages the way the carver finds them.

import std;
import os;
import binary;
import core.zlib;
import core.rpf9.header;
import tests.check;
namespace fixtures;

let SYS: u64 = 0x50000000;
let GFX: u64 = 0x60000000;

fn put16(b: u8[:], at: i64, v: u16) { for k in 2 { b[at + k] = ((v >> (8 * k)) & 0xff) as! u8; } }
fn put32(b: u8[:], at: i64, v: u32) { check::put32(b, at, v); }
fn put64(b: u8[:], at: i64, v: u64) { for k in 8 { b[at + k] = ((v >> (8 * k)) & 0xff) as! u8; } }
fn putf(b: u8[:], at: i64, v: f32) { put32(b, at, binary::bits_of_f32(v)); }
fn sp(o: i64) -> u64 { SYS | o as u64 }
fn gp(o: i64) -> u64 { GFX | o as u64 }

// A one-mesh drawable: float positions, normals (one invalid), floats uvs,
// colours, a meshlet index buffer with one flipped and one degenerate
// triangle, one shader with an embedded 16x16 RGBA8 texture, and a
// drawable struct (at 0x900) whose high LOD names the geometry.
fn synthetic_drawable(sys: u8[>..]&, gfx: u8[>..]&) {
    sys.resize(0xc00, 0);
    gfx.resize(0x600, 0);

    // Vertex blob at gfx 0.
    put32(gfx, 0, 0x3063);
    put32(gfx, 1 * 4, ((0xc0 / 2) << 8) | 0x26);
    put32(gfx, 2 * 4, ((0x90 / 2) << 8) | 0x21);
    put32(gfx, 3 * 4, ((0xa0 / 2) << 8) | 0x42);
    let pos: f32[12] = [0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0, 1.0, 0.0];
    for v, i in pos { putf(gfx, 0x60 + 4 * i, v); }
    let up: u32 = 0x80000000 | 511 | (511 << 10);
    put32(gfx, 0x90, up); put32(gfx, 0x94, up); put32(gfx, 0x98, up); put32(gfx, 0x9c, 0);
    let uv: f32[8] = [0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0];
    for v, i in uv { putf(gfx, 0xa0 + 4 * i, v); }
    for i in 4 { put32(gfx, 0xc0 + 4 * i, 0xff0000ff); }

    // Index buffer at gfx 0x100: one meshlet, three triangles, four remaps.
    put16(gfx, 0x100, 1);
    put16(gfx, 0x104, 3);
    put16(gfx, 0x108, 4);
    put16(gfx, 0x110, 0);
    fn tri(a: u32, b: u32, c: u32) -> u32 { a | b << 7 | c << 14 }
    put32(gfx, 0x11c, tri(0, 1, 2));
    put32(gfx, 0x120, tri(0, 3, 2));
    put32(gfx, 0x124, tri(1, 1, 2));
    for i in 4 { put16(gfx, 0x128 + 2 * i, i as u16); }

    // Texture texels at gfx 0x200: opaque red.
    for i in 256 { put32(gfx, 0x200 + 4 * i, 0xff0000ff); }

    // Buffer structs.
    put32(sys, 0x100 + 8, 0xd0 / 4); put16(sys, 0x10c, 4); put16(sys, 0x10e, 8); put64(sys, 0x118, gp(0));
    put32(sys, 0x140 + 8, 0x30 / 4); put16(sys, 0x14c, 4); put16(sys, 0x14e, 9); put64(sys, 0x158, gp(0x100));
    // Geometry record and its index buffer holder.
    put64(sys, 0x200, sp(0x100));
    put64(sys, 0x238, sp(0x280));
    put64(sys, 0x280, sp(0x140));

    // Shader, its array, parameters and slots.
    sys[0x304] = 'a'; sys[0x305] = 't'; sys[0x306] = 'e'; sys[0x307] = 'm';
    put32(sys, 0x300, 0x12345678);
    put64(sys, 0x310, sp(0x800));
    put64(sys, 0x320, sp(0x480));
    put64(sys, 0x400, sp(0x300));
    sys[0x481] = 2;
    put32(sys, 0x488, 0xc8e8c282);          // DiffuseTex
    put32(sys, 0x48c, 0);
    put32(sys, 0x490, 0xdeadbeef);          // a vector value
    put32(sys, 0x494, 4);
    put64(sys, 0x800, sp(0x680));
    putf(sys, 0x808, 0.5); putf(sys, 0x80c, -2.25); putf(sys, 0x810, 1.0 / 3.0);

    // Shader group with the embedded dictionary.
    put64(sys, 0x508, sp(0x600));
    put64(sys, 0x510, sp(0x400));
    put16(sys, 0x518, 1);
    put64(sys, 0x630, sp(0x640));
    put16(sys, 0x638, 1);
    put64(sys, 0x640, sp(0x680));
    put64(sys, 0x698, gp(0x200));
    put64(sys, 0x6b0, sp(0x700));
    put16(sys, 0x6b8, 16);
    put16(sys, 0x6ba, 16);
    sys[0x6bf] = 28;
    sys[0x6c2] = 1;
    for c, i in "test_tex" { sys[0x700 + i] = c; }

    // Drawable struct: shader group and a high LOD naming the geometry (record - 8).
    put64(sys, 0x910, sp(0x500));
    put64(sys, 0x950, sp(0xa00));
    put64(sys, 0xa00, sp(0xa40));
    put16(sys, 0xa08, 1);
    put64(sys, 0xa40, sp(0xa80));
    put64(sys, 0xa88, sp(0xac0));
    put16(sys, 0xa90, 1);
    put64(sys, 0xac0, sp(0x1f8));
}

// The bytes a carved resource page starts with: "0DRP" at 0x10, then the
// resource version, which makes the carver call the stream a resource.
fn resource_head(sys: u8[:], version: u32) {
    for c, i in "0DRP" { sys[0x10 + i] = c; }
    put32(sys, 0x14, version);
}

// The synthetic drawable as an indexed resource called "<name>.#dr". With
// `textured` false its embedded texture is too small to use, so the mesh
// has none.
fn named_drawable(sys: u8[>..]&, gfx: u8[>..]&, name: const u8[:], textured: bool = true) {
    synthetic_drawable(sys, gfx);
    resource_head(sys, 0x2b);
    if !textured { put16(sys, 0x6b8, 4); }
    sys.resize(0xc40, 0);
    for c, i in name { sys[0xc00 + i] = c; }
    for c, i in ".#dr" { sys[0xc00 + name.len + i] = c; }
}

// A zlib stream of stored blocks, which the carver inflates like any other.
fn zstored(data: const u8[:]) -> u8[>..] {
    var z: u8[>..] = [];
    z.push(0x78);
    z.push(0x01);
    var at = 0;
    loop {
        let n = min(data.len - at, 65535);
        z.push(if at + n == data.len { 1 } else { 0 });
        binary::write_u16le(z, n as u16);
        binary::write_u16le(z, (~n & 0xffff) as u16);
        z.append(data[at..at + n]);
        at += n;
        if at == data.len { break; }
    }
    binary::write_u32be(z, zlib::adler32(data));
    return z;
}

fn pad_to(file: u8[>..]&, align: i64) { file.resize((file.len + align - 1) / align * align, 0); }

// An RPF9 header and an empty TOC: the data region starts at 0x200.
fn rpf_begin(file: u8[>..]&) {
    file.clear();
    file.resize(0x1000, 0);
    for c, i in rpf9::MAGIC { file[i] = c; }
    put32(file, 0x04, 0x1c0);
}

// Appends a resource 4 KiB-aligned: its system page as one stream and, if
// there is one, its graphics page as the next stream right behind it, as
// the carver glues them. Returns the resource's offset.
fn rpf_add(file: u8[>..]&, sys: const u8[:], gfx: const u8[:]) -> i64 {
    pad_to(file, 0x1000);
    let at = file.len;
    file.append(zstored(sys));
    if gfx.len > 0 {
        pad_to(file, 16);
        file.append(zstored(gfx));
    }
    file.resize(file.len + 0x100, 0);
    return at;
}

// Deletes `root` and everything under it.
fn remove_tree(root: const u8[:]) {
    var dirs: u8[>..] = [];
    var names: u8[>..] = [];
    var queue: u8[>..] = [];
    queue.append(root);
    queue.push('\n');
    var at = 0;
    while at < queue.len {
        let nl = at + find(queue[at..], "\n");
        dirs.append(queue[at..nl]);
        dirs.push('\n');
        names.clear();
        if list_dir(queue[at..nl], names) {
            each_split(names, '\n') {
                if it.len > 0 {
                    let p = str(queue[at..nl], "/", it);
                    if is_dir(p) { queue.append(p); queue.push('\n'); } else { delete_file(p); }
                }
            };
        }
        at = nl + 1;
    }
    let parts = split(dirs, '\n');
    var k = parts.len - 1;
    while k >= 0 { if parts[k].len > 0 { delete_dir(parts[k]); } k--; }
}
