# Index benchmark

Times the game index against the C# `GameIndexer` on identical synthetic
games: loading, exact lookup, substring search, category counts and the
ModelLookup and PedLibrary builds.

```sh
tools/bench/run.sh 1000000 3000000      # ROUNDS=3 by default
```

`crabforge_bench.goose` (repo root) is the Goose side:

```sh
goose build crabforge_bench.goose -o ~/.cache/crabforge-bench/cfbench
cfbench gen <dir> <entries> <archives>  # synthetic game: .rpf stubs + RFIX v9 caches
cfbench run <dir> <operation> [reps]    # one operation, timed, in this process
```

`gen` writes the game the way `index` would have left it: small `.rpf`
stubs, and RFIX v9 caches whose length and stamp match them, so
`load_cached` and the C# `GameIndexer.LoadCached` both accept the caches.
It also writes `queries.txt` (1000 lookups, the searches) and
`archives.txt` (the archive order the Goose loader uses; the C# directory
walk lists files in another order and `Find` answers with the first
match, so the C# bench reorders its list by it before timing). Data goes
under `~/.cache/crabforge-bench`, never `/tmp`.

Operations: `load_cached`, `load_game` (index, ModelLookup and
PedLibrary, through the snapshot), `snapshot_write`, `query_build`,
`lookup`, `search`, `categories`, `model_lookup`, `peds`. Each prints
`<side> <op> run=<k> ms=<t> peak_mb=<VmHWM> result=<...>`; results do not
depend on archive order, so the two sides' results can be compared.

The C# side is a console project kept outside the repo (it links the C#
sources under their own licence): `/tmp/cf_cs_bench`, referencing a
checkout of the C# `RageForge.Core` at `/tmp/cf_cs`, with the same
operations and output (`Program.cs` there). Build it with
`dotnet build -c Release` (.NET 10, `DOTNET_ROOT` set); `run.sh` uses it
when it is there.
