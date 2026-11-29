import std;
import os;
import core.platform;
import core.rpf9.header;
import core.carve.kind;
import core.carve.carver;
import core.carve.resource;
import tests.check;

let TOC_END = 0x200;


fn archive(toc_end: u32, toc_stream: i64, data_stream: i64, valid_magic: bool) -> u8[>..] {
    var file: u8[>..] = [];
    for i in 0x2000 { file.push(0); }
    if valid_magic { for c, i in rpf9::MAGIC { file[i] = c; } }
    check::put32(file, 0x04, toc_end);
    let z1 = embed_file("data/carve_z1.z");
    let z2 = embed_file("data/carve_z2.z");
    for c, i in z1 { file[toc_stream + i] = c; }
    for c, i in z2 { file[data_stream + i] = c; }
    return file;
}


fn scan(TMP: const u8[:], data: const u8[:], entries: carve::Entry[>..]&, table: carve::ZStream[>..]&) {
    assert(write_file(TMP, data));
    carve::scan_archive(TMP, entries, table) { done, total => };
}

fn test_carve() {
    let TMP = check::tmp("crabforge_carver_test.rpf");
    var entries: carve::Entry[>..] = [];
    var table: carve::ZStream[>..] = [];

    let good = archive(TOC_END, 0x100, 0x400, true);
    assert(write_file(TMP, good));
    let start, sok = carve::data_start(TMP);
    check::that(sok, "carve data_start found");
    check::eq(start, rpf9::HEADER_SIZE + TOC_END, "carve data starts after the toc");

    scan(TMP, good, entries, table);
    check::eq(entries.len, 1, "carve toc streams are never scanned");
    if entries.len == 1 {
        check::eq(entries[0].offset, 0x400, "carve entry offset");
        check::eq(entries[0].count, 1, "carve entry has one stream");
        check::eq(entries[0].usize, 4096, "carve entry usize");
        var out: u8[>..] = [];
        check::that(carve::read_all(TMP, entries[0], table, out), "carve read_all inflates");
        check::eq(out.len, 4096, "carve read_all size");
        check::eq(out[10], 72, "carve read_all content");
    }

    entries.clear();
    table.clear();
    let bad = archive(TOC_END, 0x100, 0x400, false);
    assert(write_file(TMP, bad));
    let s2, ok2 = carve::data_start(TMP);
    check::that(!ok2, "carve invalid header has no data start");
    scan(TMP, bad, entries, table);
    check::eq(entries.len, 0, "carve invalid header scans nothing");

    let past = archive(0x100000, 0x100, 0x400, true);
    assert(write_file(TMP, past));
    let s3, ok3 = carve::data_start(TMP);
    check::that(!ok3, "carve toc past eof has no data start");
    scan(TMP, past, entries, table);
    check::eq(entries.len, 0, "carve toc past eof scans nothing");

    var short: u8[40] = [0; 40];
    for c, i in rpf9::MAGIC { short[i] = c; }
    assert(write_file(TMP, short));
    let s4, ok4 = carve::data_start(TMP);
    check::that(!ok4, "carve truncated header has no data start");
    scan(TMP, short, entries, table);
    check::eq(entries.len, 0, "carve truncated header scans nothing");

    let cut = 0x400 + embed_file("data/carve_z2.z").len / 2;
    scan(TMP, good[..cut], entries, table);
    check::eq(entries.len, 0, "carve stream cut by eof is not indexed");

    var noise: u8[>..] = [];
    var state: u64 = 0x9E3779B97F4A7C15;
    for i in 0x40000 {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        noise.push((state & 0xff) as! u8);
    }
    for c, i in rpf9::MAGIC { noise[i] = c; }
    check::put32(noise, 0x04, TOC_END);
    scan(TMP, noise, entries, table);
    check::eq(entries.len, 0, "carve encrypted data yields no entries");

    let k, t = carve::kind_of("RBF0xxxx");
    check::that(k == carve::Kind.Rbf, "carve kind rbf");
    let name, tag = carve::find_resource_name("....\0prop_bench_01.#dr\0....");
    check::that(name == "prop_bench_01" && tag == "dr", "carve resource name");
    let n2, t2 = carve::find_resource_name("x.#DR y.#a");
    check::eq(n2.len, 0, "carve no resource name");
    delete_file(TMP);
}
