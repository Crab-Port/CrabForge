// Directory walking: Directory.EnumerateFiles(root, "*.ext", recursive).

import std;
import os;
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

// Appends the path of every file under `root` whose name ends with
// `suffix` (lowercase, compared case-insensitively), one per line, sorted
// within each directory. Unreadable directories are skipped.
fn find_files(root: const u8[:], suffix: const u8[:], out: u8[>..]&) {
    // Breadth-first: pending directories are lines of `queue`, read from `at`.
    var queue: u8[>..] = [];
    queue.append(root);
    queue.push('\n');
    var at = 0;
    var names: u8[>..] = [];
    var path: u8[>..] = [];
    while at < queue.len {
        let nl = at + find(queue[at..], "\n");
        names.clear();
        let ok = list_dir(queue[at..nl], names);
        if ok {
            each_split(names, '\n') {
                if it.len > 0 {
                    path.clear();
                    join(path, queue[at..nl], it);
                    if is_dir(path) {
                        queue.append(path);
                        queue.push('\n');
                    } else if ends_with_ci(it, suffix) {
                        out.append(path);
                        out.push('\n');
                    }
                }
            };
        }
        at = nl + 1;
    }
}
