// The game's archives as the index sees them: every .rpf under the game
// root with its length and .NET modification stamp.

import std;
import os;
import core.platform;
import core.fsutil;
namespace index;

// .NET DateTime ticks (100 ns since 0001-01-01) of a Unix time in ns.
fn ticks_of(mtime_ns: i64) -> i64 { div_euclid(mtime_ns, 100) + 621355968000000000 }

// The archive's path below `root`, with '/' separators.
fn relative_to(out: u8[>..]&, root: const u8[:], path: const u8[:]) {
    var rest = path;
    if starts_with(path, root) {
        rest = path[root.len..];
        if rest.len > 0 && (rest[0] == '/' || rest[0] == '\\') { rest = rest[1..]; }
    }
    for c in rest { out.push(if c == '\\' { '/' } else { c }); }
}

struct RpfFile { at: i64, len: i64, size: i64, stamp: i64 }

// Every .rpf under `root` that can be stat'ed, in the order found; `list`
// holds their paths, one per line.
fn find_archives(root: const u8[:], list: u8[>..]&, files: RpfFile[>..]&) {
    fsutil::find_files(root, ".rpf", list);
    var at = 0;
    while at < list.len {
        let nl = at + find(list[at..], "\n");
        let info, ok = platform::stat(list[at..nl]);
        if ok { files.push(RpfFile { at: at, len: nl - at, size: info.size, stamp: ticks_of(info.mtime_ns) }); }
        at = nl + 1;
    }
}
