#!/usr/bin/env bash
# Index benchmark: Goose (crabforge_bench) against the C# GameIndexer on the
# same synthetic games, every operation in fresh processes.
#
#   tools/bench/run.sh [entries...]     e.g. tools/bench/run.sh 1000000 3000000
#
# Games are generated once under ~/.cache/crabforge-bench/<entries> (300
# archives each). The C# side needs the console project in /tmp/cf_cs_bench
# (see tools/bench/README.md) and DOTNET_ROOT; without it only Goose runs.
# Each cell is the median over ROUNDS processes of the first (cold)
# repetition, and of the best of the warm repetitions in brackets.

set -u
repo=$(cd "$(dirname "$0")/../.." && pwd)
data=${CRABFORGE_BENCH:-$HOME/.cache/crabforge-bench}
rounds=${ROUNDS:-3}
mkdir -p "$data"
(cd "$repo" && goose build crabforge_bench.goose -o "$data/cfbench") >/dev/null || { echo "goose build failed"; exit 1; }

cs=""
if [ -f /tmp/cf_cs_bench/bin/Release/net10.0/cf_cs_bench.dll ] && [ -n "${DOTNET_ROOT:-}" ]; then
    cs="$DOTNET_ROOT/dotnet /tmp/cf_cs_bench/bin/Release/net10.0/cf_cs_bench.dll"
fi

log="$data/results.log"
: > "$log"
for n in "${@:-1000000}"; do
    dir="$data/$n"
    [ -f "$dir/queries.txt" ] || "$data/cfbench" gen "$dir" "$n" 300 || exit 1
    "$data/cfbench" run "$dir" snapshot_write 1 >> "$log"
    for op in load_cached load_game query_build lookup search categories model_lookup peds; do
        for r in $(seq "$rounds"); do echo "n=$n $("$data/cfbench" run "$dir" $op 3 | tr '\n' '|')" >> "$log"; done
    done
    if [ -n "$cs" ]; then
        for op in load_cached load_game search categories model_lookup peds; do
            for r in $(seq "$rounds"); do echo "n=$n $($cs "$dir" $op 3 | tr '\n' '|')" >> "$log"; done
        done
        echo "n=$n $($cs "$dir" lookup 1 | tr '\n' '|')" >> "$log"
    fi
done

python3 -I - "$log" <<'PY'
import re, statistics, sys
rows = {}
for line in open(sys.argv[1]):
    m = re.match(r"n=(\d+) (.*)", line)
    if not m:
        continue
    n, runs = m.group(1), [r for r in m.group(2).split("|") if r.strip()]
    for r in runs:
        f = re.match(r"(\w+) (\w+) run=(\d+) ms=([\d.]+) peak_mb=(\d+) result=(.*)", r.strip())
        if f:
            side, op, run, ms, peak, result = f.groups()
            cell = rows.setdefault((n, op, side), {"cold": [], "warm": [], "peak": [], "result": result})
            (cell["cold"] if run == "0" else cell["warm"]).append(float(ms))
            if run == "0": cell["peak"].append(int(peak))
names = {"load_cached": "load index (RFIX caches)",
         "load_game": "load index + ModelLookup + PedLibrary", "query_build": "query tables (first lookup)",
         "lookup": "exact lookup x1000", "search": "substring search x6", "categories": "category counts",
         "model_lookup": "ModelLookup build", "peds": "PedLibrary build"}
def fmt(c):
    if not c: return "-"
    s = f"{statistics.median(c['cold']):.0f} ms"
    if c["warm"]: s += f" ({min(c['warm']):.0f})"
    return s + f", {statistics.median(c['peak']):.0f} MB"
for n in sorted({k[0] for k in rows}, key=int):
    print(f"\n{int(n):,} entries\n")
    print("| operation | C# | Goose | same result |")
    print("|---|---|---|---|")
    for op, label in names.items():
        g = rows.get((n, op, "goose"))
        c = rows.get((n, op, "csharp"))
        same = "-" if not (g and c) else ("yes" if g["result"] == c["result"] else f"NO: {c['result']} / {g['result']}")
        print(f"| {label} | {fmt(c)} | {fmt(g)} | {same} |")
PY
