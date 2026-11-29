// Bindings to native/platform.c (listed in each root's .build sidecar).

import std;
namespace platform;

extern fn cf_stat(path: const u8&, size: i64&, mtime_ns: i64&) -> i32;

struct FileInfo { size: i64, mtime_ns: i64 }

// False for a missing path or one that is not a regular file.
fn stat(path: const u8[:]) -> FileInfo, bool {
    var z: u8[>..] = [];
    z.append(path);
    z.push(0);
    var info = FileInfo { size: 0, mtime_ns: 0 };
    let ok = cf_stat(z[0], info.size, info.mtime_ns) != 0;
    return info, ok;
}
