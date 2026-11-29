// `crabforge version` and `crabforge update [--check]`, through the
// updater the GUI uses (core/update/updater.goose holds the version).

import std;
import core.update.updater;
namespace cli;

fn cmd_version() -> i32 {
    print("CrabForge ", update::VERSION);
    return 0;
}

fn cmd_update(check_only: bool) -> i32 {
    print("Checking for updates...");
    let info = update::check(update::VERSION);
    if !info.found {
        print("CrabForge ", update::VERSION, " is up to date");
        return 0;
    }
    if info.git {
        print("Update available: ", info.tag, " on this checkout's branch");
    } else {
        print("Update available: ", info.tag, "  ", info.page);
    }
    if check_only { return 0; }
    let err = update::apply(info) { msg => print(msg); };
    if err.len > 0 {
        write_stderr(str("Update failed: ", err, "\n"));
        return 1;
    }
    print("Updated. Run crabforge again to use ", if info.git { info.tag[..] } else { info.version[..] }, ".");
    return 0;
}
