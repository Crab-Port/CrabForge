# Porting CrabForge from C# to Goose

The C# edition is on the `legacy` branch: `src/`, `tests/RageForge.Core.Tests/`
and `tools/RageForge.Probe/` there were the reference for this port. Port behaviour exactly: same
formats, same heuristics, same constants, same output text. Where C# relied
on a library, the Goose side either reimplements it in Goose or binds the
system C library through `extern "lib" { }`.

## Toolchain

* Compiler: `goose` (on PATH, built from `~/projects/crabforge/goose`).
* Language docs: `~/projects/crabforge/goose/docs/tutorial.md` (read first),
  `reference.md` (look things up), `stdlib.md` (library), `goose_spec.md`.
* Run all tests: `goose crabforge_tests.goose` from the repo root.
* To compare with the C#, check out `legacy` into a separate worktree and run
  it with the .NET 10 SDK; `cli/parity.sh` does that for every CLI command.

## Layout

```
crabforge.goose            CLI root (fn main)
crabforge_gui.goose        GUI root
crabforge_tests.goose      test root: imports tests/*_test.goose, calls each test_<area>()
core/bytes.goose           bounds-safe LE/BE reads, half floats, C strings  (namespace bytes)
core/zlib.goose            zlib/DEFLATE decoder                             (namespace zlib)
core/<area>/<file>.goose   one Goose file per C# file, roughly             (namespace <area>)
tests/check.goose          check::that / check::eq / check::finish
tests/<area>_test.goose    fn test_<area>() { ... }
tests/data/                small synthetic fixtures (never game files)
```

Imports are resolved from the repo root, because every root file sits there:
`import core.ttpf.store;`, `import tests.check;`.

Namespaces, one per C# folder: `rpf9`, `carve`, `ttpf`, `imaging`, `awc`
(Audio; `audio` is taken by the gfx package), `model`, `peds`, `world`,
`shaders`, `index`, `video`, `hashing`.

## Conventions

* **Untrusted input never aborts.** Indexing out of range aborts a Goose
  program; C# threw and something caught it. Read file data only through
  `bytes::u32le(d, at)` and friends (0 when out of range) or check
  `bytes::fits(d, at, n)` before slicing or indexing with a value that came
  from the file. A parse that C# would have failed with an exception returns
  `false` (trailing `bool`) or an empty result instead.
* **Classes become structs + free functions.** Methods become `fn
  name(self: T&, ...)`, called with UFCS. `List<T>` is `T[>..]`; a string is
  `u8[>..]` while built and `u8[]` (or `u8[..N]` when it must be indexable
  inside an array element) when stored. `string?` is an empty string.
  Nullable results are `T?` (a reference) or a trailing `bool`.
* **Exceptions:** `throw new InvalidDataException(msg)` in a parser becomes
  returning `false`; where the message reaches the user (CLI), return it as a
  `u8[>..]` error string alongside the result.
* **Formatting:** C# `x.ToString("x")` is `format_uint(out, x, 16)` or
  similar in `std` (see stdlib.md "Rendering text"); keep the same output text.
* **Parallel.For / threads:** port sequentially first unless the brief says
  otherwise. Goose threads (`thread_fn`) need `goose build`, not `goose run`.
* **Syntax traps** found so far:
  * `x as u32 & m` parses `u32&` as a reference type: write `(x as u32) & m`.
  * A local declared without a value is "used before assigned": write
    `var h = default<Huff>();`.
  * Redundant casts warn; keep the build warning-free.
  * `return v from f` must be provably inside `f` on every compile-time path;
    a status flag is often simpler.
  * Root files share one global namespace: two test files each defining
    `fn put32` collide. Put a test file's helpers in a namespace of its own
    (`namespace model_test;`) or in `check::`.
  * Any `thread_fn` reachable from main makes `goose run` refuse the whole
    program. Keep core sequential; parallel variants live in their own file
    (`core/carve/parallel.goose`) imported only by the CLI and GUI roots.
  * `a[x as i64..y]` parses `i64..` as a type: write `a[(x as i64)..y]`.
  * A namespaced function hides every global overload of its name inside
    that namespace (a `hash` or `contains` or `format` of yours breaks
    dictionary and print there); rename it or call `::hash(x)`.
  * `block` is a keyword. C-like enums have no `as u8` and no `<`.
  * A global function in a namespaced file is declared `fn ::test_x()`.
  * `let e: const T[:] = [];` is rooted at a temporary; slice a named empty array.
  * `export` is a keyword: no file or function may be named `export`.
  * A function-value parameter cannot be called with a trailing block; pass
    a nested fn (it may capture locals) or a named function.
  * A block's `return` returns from the lexically enclosing function, not
    from the block or the iterator calling it.
  * A trailing block in a `for` header is read as the loop body: bind the
    call's result to a `let` first.
  * A block literal can only be passed as the trailing argument; anywhere
    else, pass a nested fn.
  * `continue` is not allowed inside a block (an iterator's body): skip the
    rest of the item with `if`.
  * In debug builds every `as` is checked, and a float-to-int `as` that drops
    a fraction aborts ("as conversion changes the value"); release truncates.
    Where the C# truncated with `(int)`, write `as!`; where it rounded, round
    first. Run the suites with `--debug` before calling anything done.
  * A struct holds at most one resizable field (the last); use `u8[]`
    fields or a root struct, and a root struct cannot contain another root.
  * Shifts do not check: `(1 << 30) << 36` silently overflows in release.
  * Clamping a float to `2147483647.0` before an `i32` cast still overflows:
    in f32 that constant is 2^31. Saturate the way .NET does
    (`world::cell_coord`).
  * Iterate a dictionary with `d.each() { k, v => ... }`.
  * `args()` is `u8[:][>..]`: declare parameters `u8[:][:]` to pass `args()[1..]`.
  * A builder passed into a struct field, array literal or `thread_spawn`
    needs `copy()`; a temporary cannot bind to a `const T&` parameter.
  * `os` functions are global: `read_file(...)`, not `os::read_file(...)`.
* **Native C** lives in `native/platform.c`, bound in `core/platform.goose`
  (`platform::stat(path) -> FileInfo { size, mtime_ns }, bool`). Every root
  file needs the sidecar: copy `crabforge_tests.build` to `<root>.build`
  (drop its `dylibs_*` lines if the root does not import core/awc/decoder).
* Comment the why, never the what. No banner comments, no commented-out code.
* Every ported module gets tests in `tests/<area>_test.goose`: port the C#
  xunit tests that cover it, plus a check for each non-trivial parser on a
  synthetic fixture.

## Core APIs already ported

* `core/carve/carver.goose`: `carve::Entry` (offset, csize, usize, raw_size,
  first, count, kind, sub, ext), `carve::ZStream`, `carve::Kind`,
  `carve::scan_archive(path, entries&, table&) { done, total => ... }`.
  An entry's streams are `table[e.first..e.first + e.count]`.
* `core/carve/resource.goose`: `carve::load(path, streams, sys&, gfx&,
  with_gfx)`, `carve::read_all(path, entry, table, out&)`, `carve::Res {
  sys, gfx }` (views) with `u16at/u32at/u64at/f32at/sys_off/gfx_off` (offset
  or -1), `carve::find_resource_name(sys) -> name, tag` (empty when absent).
  The C# `RageResource res` parameter becomes `r: carve::Res`.
* `core/fsutil.goose`: `fsutil::find_files(root, ".ttpf", out&)` appends
  matching paths one per line; `fsutil::join(out&, dir, name)`.
* `core/hashing/joaat.goose`: `hashing::joaat(text) -> u32`.
* `core/awc/*`, `core/shaders/*`, `core/video/bk2.goose`, `core/ttpf/*`,
  `core/imaging/*`: see the signatures at the top of each file.

## GUI (Avalonia -> goose_gfx `gfx` + `ui`)

The GUI is immediate mode: Nuklear widgets (`import ui;`) drawn through
SDL3's GPU API (`import gfx;`); 3D through gfx pipelines with GLSL from
`embed_shader`; sound through `import audio;` (PCM voices). API references:
`~/projects/crabforge/goose/build/pkg/src/gfx/v2/{gfx,ui,audio}.goose` and
`docs/{gfx,ui,audio}.md` there, `stdlib.md` sections gfx/ui/audio, and the
samples `27_gfx_cube`, `29_ui_todo`, `30_mini_minecraft`, `31_mini_doom` in
`~/projects/crabforge/goose/samples/`.

* Root: `crabforge_gui.goose`; main window: `gui/app.goose` (menu bar, mode
  strip, status bar, dispatch to pages); shared state: `gui/game.goose`
  (`game::ix` the index, `game::root`, `game::set_status`, background
  indexing, `game::generation` bumped when the index changes);
  `gui/theme.goose` (`theme::pal` colours from the original App.axaml,
  `theme::Fonts`); `gui/icons.goose` (Lucide glyphs merged into the text
  font: write `str(icons::FOLDER, "  ", "Name")` in any label);
  `gui/settings.goose` (`settings::load/save(name)` for the JSON stores, with
  the RageForge-folder fallback).
* Each page/feature keeps its own state as globals in its own namespace (the
  GUI is single-threaded), so agents never edit the same struct.
* The GUI uses threads (background work in `thread_fn` workers talking
  through `qput`/`qpoll`), so it must be built AOT:
  `goose build crabforge_gui.goose -o /tmp/cfg && /tmp/cfg`. Headless check:
  `GOOSE_GFX_HEADLESS=1 /tmp/cfg --frames 5 --screenshot /tmp/shot.png`, then
  look at the PNG. Workers cannot touch non-flat globals or call gfx/ui/audio.
* Subprocesses (radvideo64, ffmpeg, git, curl, opening a URL or folder):
  `platform::spawn/wait/run/kill` in `core/platform.goose`.
* Design: port the original layout and behaviour (read the .axaml and the
  view models), keep its palette and density. User rules that are hard
  requirements: no emoji (Lucide glyphs only), no decorative badges or
  labels that carry no information, no gradients/glassmorphism, no filler
  copy, no em dashes in UI text. Every label carries real information.
* Synthetic data only for tests and screenshots; no game files exist here.
* Nuklear traps: Lucide glyphs exist only in the text font (an icon inside
  a bold label renders "?"); `ui::spacing` as the last column of a row, or
  in a one-column row, starts a new row (use `ui::spacer`); `list_view_begin`
  needs a row slot of its own; `ui::draw_text` draws at the top of its
  rect; a scissor set with `push_scissor` stays set for the following
  widgets; menus do not nest; combo boxes abort inside popups.
* Tests that write settings run with `settings::base_override` pointed at a
  scratch folder (crabforge_tests.goose and crabforge_gui_tests.goose do it
  in `main`), so they never touch a real profile.
* GUI tests that reach threads or the gfx packages go in
  `crabforge_gui_tests.goose`, built AOT; the rest stay in
  `crabforge_tests.goose`, which runs in-process with `goose`.
