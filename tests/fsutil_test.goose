// fsutil::find_files walks as .NET's Directory.EnumerateFiles does: the file
// system's own entry order, breadth first, hidden entries skipped, the
// suffix matched by case except on Windows.

import std;
import os;
import core.fsutil;
import core.platform;
import tests.check;
namespace fsutil_test;

fn touch(dir: const u8[:], name: const u8[:]) { assert(write_file(str(dir, "/", name), "x")); }

fn ::test_fsutil() {
    let root = check::tmp("crabforge_fsutil_test");
    let sub = str(root, "/sub");
    make_dir(root);
    make_dir(sub);
    for name in ["z.rpf", "a.rpf", "B.RPF", "c.rpfx"] { fsutil_test::touch(root, name); }
    fsutil_test::touch(sub, "m.rpf");
    // A leading dot hides an entry from .NET only where the OS calls it
    // hidden: on Linux and macOS. Windows hides by attribute instead, which
    // the native lister checks, so dot names are created only elsewhere.
    if !platform::is_windows() {
        make_dir(str(root, "/.hid"));
        make_dir(str(sub, "/.hidden"));
        fsutil_test::touch(root, ".h.rpf");
        fsutil_test::touch(str(sub, "/.hidden"), "x.rpf");
        fsutil_test::touch(str(root, "/.hid"), "h.rpf");
    }

    var raw: u8[>..] = [];
    check::that(platform::list_dir_raw(root, raw), "fsutil raw listing reads the folder");
    let any_case = platform::is_windows();
    var top: const u8[:][>..] = [];
    var hidden = 0;
    each_split(raw, '\n') {
        if it.len > 1 && it[1] == '.' { hidden++; }
        if it.len > 1 && it[0] == 'f' && (ends_with(it[1..], ".rpf") || (any_case && it[1..] == "B.RPF")) {
            top.push(it[1..]);
        }
    };
    check::eq(hidden, 0, "fsutil raw listing leaves hidden entries out");

    var listing: u8[>..] = [];
    fsutil::find_files(root, ".rpf", listing);
    var got: const u8[:][>..] = [];
    each_split(listing, '\n') { if it.len > root.len { got.push(it[root.len + 1..]); } };
    let want_top = if any_case { 3 } else { 2 };
    check::eq(top.len, want_top, "fsutil root files matched by case");
    check::eq(got.len, want_top + 1, "fsutil finds the visible files only");
    if got.len == want_top + 1 && top.len == want_top {
        // The root's files first, as the file system lists them; then the subfolder's.
        for t, i in top { check::that(got[i] == t, str("fsutil root file ", i, " in listing order")); }
        check::that(got[want_top] == "sub/m.rpf", "fsutil subfolder files after the root's");
    }
}
