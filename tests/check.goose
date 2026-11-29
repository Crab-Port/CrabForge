// The smallest test harness: count failures, name each one, exit nonzero.
import std;
import core.fsutil;
import core.platform;
namespace check;

var failures = 0;
var passed = 0;

fn that(ok: bool, what: const u8[:]) {
    if ok { passed++; return; }
    failures++;
    print("FAIL ", what);
}

fn eq<T>(got: T, want: T, what: const u8[:]) {
    if got == want { passed++; return; }
    failures++;
    print("FAIL ", what, ": got ", got, ", want ", want);
}

fn finish() {
    print(passed, " passed, ", failures, " failed");
    if failures > 0 { exit(1); }
}

fn put32(b: u8[:], at: i64, v: u32) { for k in 4 { b[at + k] = ((v >> (8 * k)) & 0xff) as! u8; } }

// A path for scratch files in the system's temporary folder.
fn tmp(name: const u8[:]) -> u8[>..] {
    var dir: u8[>..] = [];
    platform::temp_dir(dir);
    var out: u8[>..] = [];
    fsutil::join(out, dir, name);
    return out;
}
