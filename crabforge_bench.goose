// Index benchmark (tools/bench): goose build crabforge_bench.goose -o <exe>
//   <exe> gen <dir> <entries> <archives>    write a synthetic game under <dir>
//   <exe> run <dir> <operation> [reps]      time one operation in this process
import std;
import os;
import tools.bench.gen;
import tools.bench.ops;

fn main() {
    let a = args();
    if a.len >= 5 && a[1] == "gen" {
        let n, ok = parse_int(a[3]);
        let k, ok2 = parse_int(a[4]);
        let t = clock();
        if !ok || !ok2 || !bench::generate(a[2], n, k) { print("generation failed"); exit(1); }
        print("generated ", n, " entries in ", k, " archives in ", clock() - t, " s");
        return;
    }
    if a.len >= 4 && a[1] == "run" {
        var reps = 1;
        if a.len >= 5 { let r, ok = parse_int(a[4]); if ok { reps = r; } }
        exit(bench::run_op(a[2], a[3], reps));
    }
    print("usage: crabforge_bench gen <dir> <entries> <archives> | run <dir> <operation> [reps]");
    exit(2);
}
