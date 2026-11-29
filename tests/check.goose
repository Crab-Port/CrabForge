// The smallest test harness: count failures, name each one, exit nonzero.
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
