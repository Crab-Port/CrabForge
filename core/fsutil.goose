// Directory walking: Directory.EnumerateFiles(root, "*.ext", recursive).

import std;
import os;
import core.platform;
namespace fsutil;

fn join(out: u8[>..]&, dir: const u8[:], name: const u8[:]) {
    out.append(dir);
    if dir.len > 0 && dir[dir.len - 1] != '/' && dir[dir.len - 1] != '\\' { out.push('/'); }
    out.append(name);
}

fn ends_with_ci(s: const u8[:], suffix: const u8[:]) -> bool {
    if s.len < suffix.len { return false; }
    for c, i in suffix {
        var a = s[s.len - suffix.len + i];
        if a >= 'A' && a <= 'Z' { a += 32; }
        if a != c { return false; }
    }
    return true;
}

// GameIndexer.FindFiles: Directory.EnumerateFiles(root, "*" + suffix) with
// subdirectories and inaccessible ones skipped, walked as .NET walks it.
// Each directory's entries come in the file system's own order, files as
// they come and subdirectories queued (breadth first); hidden entries are
// skipped; the suffix (lowercase) matches by case except on Windows, as
// .NET's default MatchCasing does. Appends one path per line.
fn find_files(root: const u8[:], suffix: const u8[:], out: u8[>..]&) {
    let any_case = platform::is_windows();
    // Pending directories are lines of `queue`, read from `at`.
    var queue: u8[>..] = [];
    queue.append(root);
    queue.push('\n');
    var at = 0;
    var names: u8[>..] = [];
    var path: u8[>..] = [];
    while at < queue.len {
        let nl = at + find(queue[at..], "\n");
        names.clear();
        if platform::list_dir_raw(queue[at..nl], names) {
            each_split(names, '\n') {
                if it.len > 1 {
                    let name = it[1..];
                    path.clear();
                    join(path, queue[at..nl], name);
                    if it[0] == 'd' {
                        queue.append(path);
                        queue.push('\n');
                    } else if (any_case && ends_with_ci(name, suffix)) || (!any_case && ends_with(name, suffix)) {
                        out.append(path);
                        out.push('\n');
                    }
                }
            };
        }
        at = nl + 1;
    }
}
