import std;
import core.rpf9.header;
import core.rpf9.archive;
import tests.check;

fn put64be(b: u8[:], at: i64, v: u64) { for k in 8 { b[at + 7 - k] = ((v >> (8 * k)) & 0xff) as! u8; } }

fn header_bytes(toc_end: u32, toc_field_b: u32, flags: u32) -> u8[64] {
    var h: u8[64] = [0; 64];
    for c, i in rpf9::MAGIC { h[i] = c; }
    check::put32(h, 0x04, toc_end);
    check::put32(h, 0x08, toc_field_b);
    check::put32(h, 0x0c, 96);
    put64be(h, 0x10, 0x0123456789abcdef);
    check::put32(h, 0x18, rpf9::EXPECTED_CONST_18);
    check::put32(h, 0x1c, rpf9::EXPECTED_CONST_1C);
    check::put32(h, 0x24, 5);
    check::put32(h, 0x28, 0x12345678);
    check::put32(h, 0x2c, flags);
    check::put32(h, 0x30, rpf9::EXPECTED_CONST_30);
    return h;
}

fn test_rpf9() {
    let bytes = header_bytes(704, 672, 0x01020001);
    let h, ok = rpf9::read_header(bytes);
    check::that(ok, "rpf9 header parses");
    check::eq(h.toc_end, 704, "rpf9 toc_end");
    check::eq(h.toc_field_b, 672, "rpf9 toc_field_b");
    check::eq(h.names_size, 96, "rpf9 names_size");
    check::that(rpf9::toc_hash_hex(h) == "0123456789abcdef", "rpf9 toc hash hex");
    check::eq(h.count, 5, "rpf9 count");
    check::eq(h.key_id, 0x12345678, "rpf9 key_id");
    check::that(rpf9::constants_match(h), "rpf9 constants hold");

    let h2, ok2 = rpf9::read_header(header_bytes(608, 576, 0x0002));
    check::eq(rpf9::shape(h2), 2, "rpf9 shape");
    check::eq(rpf9::tail_size(h2), 32, "rpf9 tail size");

    var changed = bytes;
    check::put32(changed, 0x30, 17);
    let h3, ok3 = rpf9::read_header(changed);
    check::that(!rpf9::constants_match(h3), "rpf9 changed constant detected");

    let zero: u8[64] = [0; 64];
    let h4, ok4 = rpf9::read_header(zero);
    check::that(!ok4, "rpf9 rejects non-rpf9 data");
    let h5, ok5 = rpf9::read_header(bytes[..16]);
    check::that(!ok5, "rpf9 rejects short buffer");

    var arch: u8[>..] = [];
    arch.append(header_bytes(608, 0, 0));
    for i in 608 { arch.push(((i * 31 + 7) & 0xff) as! u8); }
    let a, aok = rpf9::read_archive(arch);
    check::that(aok, "rpf9 archive reads");
    check::eq(a.toc.len, 608, "rpf9 raw toc length");
    check::eq(a.toc[0], 7, "rpf9 raw toc first byte");
    check::eq(a.toc[607], 136, "rpf9 raw toc last byte");
    let t, tok = rpf9::read_archive(arch[..rpf9::HEADER_SIZE + 100]);
    check::that(!tok, "rpf9 rejects truncated toc");
}
