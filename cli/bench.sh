#!/usr/bin/env bash
# Speed of the Goose CLI against the C# CLI (rageforge) on a large synthetic
# game. cli/fixture.py bench writes the game once under
# ~/.cache/crabforge-bench/cli (on disk on purpose: /tmp is RAM on some
# machines), and the index benchmark's generator (tools/bench) a 1M-entry
# index; each command then runs 3 times per CLI, the two CLIs taking turns,
# and the medians of wall time, CPU time and peak RSS are printed as a
# markdown table. Before timing, every file of the game is read once, so all
# runs see a warm OS file cache; `index` runs cold in the sense that both
# CLIs' index caches are deleted before each run.
#
#   cli/bench.sh [gigabytes]        default 2.5
#
# Needs the C# CLI (RAGEFORGE_CLI) and a .NET runtime (DOTNET_ROOT), as
# cli/parity.sh; without them it says so and exits 0. Wall time, CPU time and
# peak RSS come from a small fork/exec/wait4 helper built here: the numbers
# GNU time -v prints, without needing it installed.

set -u
repo=$(cd "$(dirname "$0")/.." && pwd)
cs=${RAGEFORGE_CLI:-/tmp/cf_cs/src/RageForge.Cli/bin/Release/net10.0/rageforge}
export DOTNET_ROOT=${DOTNET_ROOT:-$HOME/.dotnet} DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
if [[ ! -x "$cs" ]] || ! "$cs" >/dev/null 2>&1; then
    echo "bench: skipped: no runnable C# CLI at $cs (set RAGEFORGE_CLI, and DOTNET_ROOT to a .NET 10 runtime)"
    exit 0
fi
gb=${1:-2.5}
bench=${CRABFORGE_BENCH_DIR:-$HOME/.cache/crabforge-bench/cli}
mkdir -p "$bench"
game="$bench/game-$gb"
go="$bench/crabforge"
(cd "$repo" && goose build crabforge.goose -o "$go" >/dev/null) || { echo "FAIL build"; exit 1; }
if [[ ! -e "$game/.complete" ]]; then
    rm -rf "$game"
    echo "writing a $gb GB game to $game ..."
    python3 -I "$repo/cli/fixture.py" bench "$game" "$gb" || { echo "FAIL fixture"; exit 1; }
    touch "$game/.complete"
fi
# A game-sized index as well: 1M entries over 300 archive stubs with their
# RFIX caches, from the index benchmark's generator (tools/bench).
big="$bench/index-1m"
if [[ ! -e "$big/.complete" ]]; then
    rm -rf "$big"
    (cd "$repo" && goose build crabforge_bench.goose -o "$bench/cfbench" >/dev/null) || { echo "FAIL build cfbench"; exit 1; }
    "$bench/cfbench" gen "$big" 1000000 300 > /dev/null || { echo "FAIL index generator"; exit 1; }
    touch "$big/.complete"
fi

# GNU time's numbers without GNU time: fork, exec, wait4. Measured from a
# small process, so the peak RSS is the command's own (a child forked from
# the Python below would start out with Python's).
cat > "$bench/memtime.c" <<'C'
#include <stdio.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
int main(int argc, char **argv)
{
    struct timespec a, b;
    clock_gettime(CLOCK_MONOTONIC, &a);
    pid_t pid = fork();
    if (pid == 0) { execv(argv[2], argv + 2); _exit(127); }
    int status;
    struct rusage ru;
    wait4(pid, &status, 0, &ru);
    clock_gettime(CLOCK_MONOTONIC, &b);
    FILE *f = fopen(argv[1], "w");
    fprintf(f, "%.6f %.6f %ld %d\n", (b.tv_sec - a.tv_sec) + (b.tv_nsec - a.tv_nsec) / 1e9,
            ru.ru_utime.tv_sec + ru.ru_stime.tv_sec + (ru.ru_utime.tv_usec + ru.ru_stime.tv_usec) / 1e6,
            ru.ru_maxrss, WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status));
    fclose(f);
    return 0;
}
C
cc -O2 -o "$bench/memtime" "$bench/memtime.c" || { echo "FAIL memtime"; exit 1; }

python3 -I - "$go" "$cs" "$game" "$bench" "$big" <<'PY'
import os, shutil, statistics, subprocess, sys

go, cs, game, bench, big = sys.argv[1:6]
runs = 3
env = dict(os.environ, LC_ALL="C")
work = {"Goose": os.path.join(bench, "run-goose"), "C#": os.path.join(bench, "run-cs")}
clis = {"Goose": go, "C#": cs}
for w in work.values():
    shutil.rmtree(w, ignore_errors=True)
    os.makedirs(os.path.join(w, "xdg"))
    os.symlink(game, os.path.join(w, "game"))
    # The 1M-entry index: its game folder, and its caches as each CLI's own.
    os.symlink(os.path.join(big, "game"), os.path.join(w, "big"))
    for app in ("CrabForge", "RageForge"):
        os.makedirs(os.path.join(w, "xdg-big", app))
        os.symlink(os.path.join(big, "index"), os.path.join(w, "xdg-big", app, "index"))


memtime = os.path.join(bench, "memtime")


def run(cli, args, xdg="xdg"):
    """Wall seconds, CPU seconds, peak RSS in MB and stdout of one run."""
    w = work[cli]
    stats = os.path.join(w, "stats")
    with open(os.path.join(w, "stdout"), "wb") as out:
        subprocess.run([memtime, stats, clis[cli]] + args, cwd=w, stdout=out, stderr=subprocess.DEVNULL,
                       env=dict(env, XDG_DATA_HOME=os.path.join(w, xdg)))
    wall, cpu, rss, code = open(stats).read().split()
    text = open(os.path.join(w, "stdout"), "rb").read()
    return float(wall), float(cpu), int(rss) / 1024.0, int(code), text


def clean(cli, index=False):
    w = work[cli]
    shutil.rmtree(os.path.join(w, "out"), ignore_errors=True)
    if index:
        for d in ("CrabForge", "RageForge"):
            shutil.rmtree(os.path.join(w, "xdg", d), ignore_errors=True)


print("load average before: %.2f %.2f %.2f" % os.getloadavg(), flush=True)

# A warm OS file cache for everybody.
size = 0
for d, _, names in list(os.walk(game)) + list(os.walk(os.path.join(big, "index"))):
    for n in names:
        with open(os.path.join(d, n), "rb") as f:
            while True:
                b = f.read(1 << 24)
                if not b:
                    break
                if d.startswith(game):
                    size += len(b)

rows = []


def bench_cmd(label, args, index=False, xdg="xdg"):
    # The CLIs take turns, so load from elsewhere on the machine hits both alike.
    res = {"Goose": [], "C#": []}
    for _ in range(runs):
        for cli in ("Goose", "C#"):
            clean(cli, index)
            res[cli].append(run(cli, args, xdg))
    stats = {}
    outs = {}
    for cli, rs in res.items():
        outs[cli] = rs[-1][4]
        stats[cli] = (statistics.median(r[0] for r in rs), statistics.median(r[1] for r in rs),
                      statistics.median(r[2] for r in rs), {r[3] for r in rs})
    same = "yes"
    if label.startswith("index"):
        strip = lambda t: b"\n".join(l for l in t.splitlines() if b" entries in " not in l)
        same = "yes" if strip(outs["Goose"]) == strip(outs["C#"]) else "NO"
    elif outs["Goose"] != outs["C#"]:
        same = "NO"
    rows.append((label, stats, same))
    g, c = stats["Goose"], stats["C#"]
    print("%-34s Goose %7.2f s %7.2f cpu %7.0f MB   C# %7.2f s %7.2f cpu %7.0f MB   same output: %s"
          % (label, g[0], g[1], g[2], c[0], c[1], c[2], same), flush=True)


bench_cmd("index (cold cache)", ["index", "game"], index=True)
# The index stays for the rest.
for cli in clis:
    run(cli, ["index", "game"])
listing = run("Goose", ["list", "game", "x", "100000000"])[4].decode().splitlines()
names = [l.split()[0] for l in listing]
model = next(n for n in names if n.endswith(".#dr"))
td = next(n for n in names if n.endswith(".#td"))
bench_cmd("categories", ["categories", "game"])
bench_cmd("search (all names with \"_0\")", ["search", "game", "_0", "100000000"])
bench_cmd("show (a drawable)", ["show", "game", model])
bench_cmd("show (a texture dictionary)", ["show", "game", td])
bench_cmd("peds", ["peds", "game"])
bench_cmd("export-all TextureDicts", ["export-all", "game", "TextureDicts", "out"])
bench_cmd("export-all Props", ["export-all", "game", "Props", "out"])
bench_cmd("ttpf dump (big store, mixed)", ["ttpf", "dump", "game/textures/big.ttpf", "out"])
bench_cmd("ttpf dump (24 RGBA8 1024x1024)", ["ttpf", "dump", "game/textures/rgba8.ttpf", "out"])
bench_cmd("ttpf dump (24 BC7 2048x2048)", ["ttpf", "dump", "game/textures/bc7.ttpf", "out"])
huge = next(n for n, l in zip(names, listing) if l.rstrip().endswith("huge_text.rpf"))
bench_cmd("show (256 MiB text: inflate)", ["show", "game", huge])
bench_cmd("export (256 MiB text)", ["export", "game", huge, "out"])
bench_cmd("1M index: categories", ["categories", "big"], xdg="xdg-big")
bench_cmd("1M index: search \"_LOD\"", ["search", "big", "_LOD"], xdg="xdg-big")
bench_cmd("1M index: list Props 20", ["list", "big", "Props", "20"], xdg="xdg-big")
bench_cmd("1M index: peds", ["peds", "big"], xdg="xdg-big")
for cli in clis:
    clean(cli)

entries = len(names)
print("load average after: %.2f %.2f %.2f" % os.getloadavg())
print()
print("%.2f GB in %d .rpf/.ttpf files, %d index entries; the 1M index: %d caches; medians of %d runs"
      % (size / 2**30, sum(len(n) for _, _, n in os.walk(game)) - 1, entries,
         len(os.listdir(os.path.join(big, "index"))), runs))
print()
print("| Command | Goose wall | C# wall | Speedup (C# / Goose) | Goose CPU | C# CPU | Goose peak RSS | C# peak RSS | Same output |")
print("|---|---:|---:|---:|---:|---:|---:|---:|:---:|")
for label, s, same in rows:
    g, c = s["Goose"], s["C#"]
    ratio = c[0] / g[0] if g[0] > 0 else float("inf")
    print("| %s | %.2f s | %.2f s | %.2fx | %.2f s | %.2f s | %.0f MB | %.0f MB | %s |"
          % (label, g[0], c[0], ratio, g[1], c[1], g[2], c[2], same))
PY
