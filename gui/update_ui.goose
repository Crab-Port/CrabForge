// The updater in the GUI: a check in the background at start-up (and from
// Settings > Check for Updates), the green update button when one is
// found, and installing it in a worker with progress in the status bar,
// then restarting. The C# MainViewModel's update commands.

import std;
import os;
import core.update.updater;
import gui.game;
namespace update_ui;

struct CheckJob { current: u8[..32], manual: bool }
struct CheckDone { info: update::Info, manual: bool }
struct InstallProgress { text: u8[..200], finished: bool, error: u8[..300] }

thread_fn check_worker(job: CheckJob) {
    qput(CheckDone { info: update::check(job.current), manual: job.manual });
}

thread_fn install_worker(info: update::Info) {
    let err = update::apply(info) { msg =>
        var p = InstallProgress { text: [], finished: false, error: [] };
        p.text.append(msg[..min(msg.len, 200)]);
        qput(p);
    };
    var done = InstallProgress { text: [], finished: true, error: [] };
    done.error.append(err[..min(err.len, 300)]);
    qput(done);
}

var info = update::Info { .. };
var checking = false;
var installing = false;
var restart_requested = false;

fn start_check(manual: bool) {
    if checking || installing { return; }
    checking = true;
    var job = CheckJob { current: [], manual: manual };
    job.current.append(update::VERSION);
    thread_spawn(check_worker, job);
    if manual { game::set_status("Checking for updates..."); }
}

fn start_install() {
    if !info.found || installing { return; }
    installing = true;
    thread_spawn(install_worker, info);
}

// Once per frame. True when the program should quit so the new one starts.
fn poll() -> bool {
    let done, got = qpoll<CheckDone>();
    if got {
        checking = false;
        info = done.info;
        if info.found {
            game::set_status(str("Update available: ", info.tag));
        } else if done.manual {
            game::set_status(str("CrabForge ", update::VERSION, " is up to date"));
        }
    }
    loop {
        let p, more = qpoll<InstallProgress>();
        if !more { break; }
        if !p.finished { game::set_status(p.text); continue; }
        installing = false;
        if p.error.len > 0 {
            game::set_status(str("Update failed: ", p.error));
        } else if restart() {
            restart_requested = true;
        } else {
            game::set_status("Updated; restart CrabForge to use the new version");
        }
    }
    return restart_requested;
}

fn restart() -> bool {
    let none: (const u8[:])[>..] = [];
    return update::restart(none);
}

// What the update is called: its version, or the git commit count.
fn update_name() -> const u8[:] { if info.git { info.tag[..] } else { info.version[..] } }

// The update button's text, empty when there is nothing to install.
fn badge() -> u8[>..] {
    var s: u8[>..] = [];
    if installing { s.append("Updating..."); }
    else if info.found { format(s, "Update to ", update_name()); }
    return s;
}

fn tip() -> u8[>..] {
    if info.git { str("Pull ", info.behind, " new commit(s) with git, rebuild and restart") }
    else { str("Download ", info.tag, ", install it and restart") }
}

// Settings menu texts, as the C# shows them.
fn check_menu_text() -> const u8[:] { if checking { "Checking for Updates..." } else { "Check for Updates" } }
fn install_menu_text() -> u8[>..] {
    if info.found { str("Install Update (", update_name(), ")") } else { str("No Update Available") }
}

// Removes the .old executables an update left behind; called at start-up.
fn startup() {
    var dir: u8[>..] = [];
    if update::app_dir(dir) { update::clean_old(dir); }
    start_check(false);
}
