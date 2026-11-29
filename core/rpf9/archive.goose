// An RPF9 archive as far as it can be read without its key: the header and
// the raw (encrypted) table of contents that follows it.

import std;
import os;
import core.rpf9.header;
namespace rpf9;

struct Archive { header: Header, toc: u8[] }

// False when the data is not RPF9 or is shorter than the TOC it declares.
fn read_archive(d: const u8[:]) -> Archive, bool {
    let h, ok = read_header(d);
    let toc_end = HEADER_SIZE + h.toc_end;
    if !ok || d.len < toc_end { return Archive { header: h, toc: [] }, false; }
    return Archive { header: h, toc: d[HEADER_SIZE..toc_end] }, true;
}

fn open_archive(path: const u8[:]) -> Archive, bool {
    var head: u8[>..] = [];
    if read_file(path, 0, HEADER_SIZE, head) < HEADER_SIZE { return Archive { header: default<Header>(), toc: [] }, false; }
    let h, ok = read_header(head);
    if !ok { return Archive { header: h, toc: [] }, false; }
    var toc: u8[>..] = [];
    if read_file(path, HEADER_SIZE, h.toc_end, toc) < h.toc_end {
        return Archive { header: h, toc: [] }, false;
    }
    return Archive { header: h, toc: toc }, true;
}
