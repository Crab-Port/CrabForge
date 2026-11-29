// ChangelogStore: the release notes the Changelog dialog lists, and
// lastversion.txt, which decides whether it opens after an update.

import std;
import gui.stores.textmap;
namespace stores;

struct Release { version: const u8[:], date: const u8[:], title: const u8[:], first: i64, count: i64 }

let RELEASES = [
    Release { version: "v0.9.1", date: "Current Release", title: "Audio Switching Stability & Radio Tab Polish", first: 0, count: 3 },
    Release { version: "v0.9.0", date: "Previous Release", title: "CrabForge Rebrand, Standalone Audio & Radio Tabs", first: 3, count: 4 },
    Release { version: "v0.8.3.5", date: "Previous Release", title: "Find in List, Reveal in Archive, Rename Hotkey & Audio Fix", first: 7, count: 4 },
    Release { version: "v0.8.3.4", date: "Previous Release", title: "Presets, Tag Packs, 3D Mesh Filter & Audio Auto-Start", first: 11, count: 5 },
    Release { version: "v0.8.3.3", date: "Previous Release", title: "Silent Updater & Update Check Cooldown", first: 16, count: 2 },
    Release { version: "v0.8.3.2", date: "Previous Release", title: "Audio Waveform, Batch Rename & Color Tags", first: 18, count: 3 },
    Release { version: "v0.8.3.1", date: "Previous Release", title: "Two-Step Updater & Explorer Polish", first: 21, count: 3 },
    Release { version: "v0.8.3", date: "Previous Release", title: "Visual Gallery Browser, Datamining Tools & Disk Cache", first: 24, count: 5 },
    Release { version: "v0.8.2", date: "Previous Release", title: "Virtualized Gallery, #td Thumbnails & Extension Filter Chips", first: 29, count: 4 },
    Release { version: "v0.8.1", date: "Previous Release", title: "Gallery Mode, Explorer Polish & Inline Audio/Video Preview", first: 33, count: 3 },
    Release { version: "v0.8.0", date: "Previous Release", title: "3D World Streaming, Ped Assembly & Favorites Manager", first: 36, count: 3 },
];

// Each release's highlights are HIGHLIGHTS[first..first + count].
let HIGHLIGHTS = [
    "Fixed crashes and UI-thread hangs when rapidly switching audio archives by serializing WinMM playback/teardown on a dedicated background worker, removing cross-thread waveOutGetPosition calls, and making Opus decoding cancellable.",
    "Optimized waveform peak/RMS calculation for instant rendering on long tracks.",
    "Replaced the Radio station sort dropdown with clickable column header sorting (#, Title, Artist, Kind, Duration, Size, Archive) and removed the redundant bottom Radio player bar.",
    "Rebranded to CrabForge while keeping existing local indexes, favorites, labels, colors, presets, and auto-updates fully compatible.",
    "Added standalone Audio tab (Ctrl+4) with fast AWC header inspection, automatic grouping (Music & Long Streams, Multichannel/Stems, Engines & Granular, Dialogue & Voice, SFX Banks), persistent header cache, and shared waveform preview.",
    "Added standalone Radio tab (Ctrl+5) with dynamic station registry parsing, playable Music Banks & Mixes, All Songs view with real song titles & durations, persistent song scan cache, optional user-supplied radio catalog support, sequential Play Station player, and ordered WAV export.",
    "Updated Favorites tab shortcut to Ctrl+6; all custom labels, colors, presets, and R/F2 rename hotkeys stay synced across Explorer, Audio, Radio, and Favorites.",
    "Added non-filtering Find in List (Ctrl+G, F3 / Shift+F3) to jump directly between matching files while keeping all surrounding archive rows visible.",
    "Added Reveal in Archive (right-click menu & Edit menu) to jump from any search/filtered result to its exact place inside the unfiltered archive.",
    "Added R hotkey for quick single and batch renaming (F2 continues to work as well).",
    "Fixed intermittent audio auto-play stops when stepping up/down tracks inside an archive.",
    "Added Rename & Color Presets with configurable keybinds (Settings > Rename & Color Presets..., Edit > Apply Preset, and right-click menu) with instant in-place updates.",
    "Made custom rename numbering globally consistent across all archives: repeated names automatically continue from the highest existing (N).",
    "Added portable Tag Pack export/import (Tools > Export/Import Labels & Colors...) and global/per-category tag visibility toggles (View > Custom Tags).",
    "Added 3D Viewer Sub-Mesh filter panel (Meshes toggle) to show/hide individual sub-meshes and cycle through texture slots.",
    "Added Audio Auto-Start checkbox next to Auto-Play to automatically play audio archives on selection, plus automatic RAD Video Tools (Bink 2) detection with setup/download links.",
    "Check for Updates now immediately scans fresh release info and enforces a 15-second cooldown while scanning/waiting.",
    "Applying a staged update now runs completely silently without opening a visible Command Prompt window before restarting RageForge.",
    "Added interactive audio waveform display (peak + RMS envelope with live playhead and click/drag scrubbing) in both the Explorer preview pane and standalone Audio Viewer.",
    "Added batch rename for multi-selected items (Shift+Click / Ctrl+Click, F2 or Rename...) with automatic (1), (2), (3) numbering.",
    "Added persistent color tagging for single or multiple items via Edit > Set Color and the right-click menu in both List and Gallery views.",
    "Update checks now run 3 seconds after startup with a clean top-bar Update pill visible across all tabs.",
    "Split updating into two explicit steps: Download/Prepare first, then Apply & Restart only when you click it.",
    "Removed the duplicate Favorites node from the left Files tree (Favorites remains available in the top tab bar).",
    "Added visual Gallery / List browser with virtualized rows, size slider, and alpha checkerboard (credit @dvckie for the gallery idea).",
    "Added lazy thumbnails (#td, .ttpf, .png) with persistent 256 MB thumbnail disk cache (Tools > Clear Thumbnail Cache) and parallel .ttpf loading.",
    "Unified left Files tree hierarchy (.rpf + .ttpf) with Expand / Collapse buttons, live tree filter, and visual file-extension filter chips.",
    "Added Image Viewer RGBA channel toggles (R/G/B/A + Reset), Hex/ASCII binary inspector, Tools > Load Hash Names..., and Edit > Batch Export Converted....",
    "Added Set radvideo64.exe... picker, fixed WASD / arrow navigation in #td / audio viewers, cohesive UI pass, new crab app icon, and post-update Changelog.",
    "Virtualized row-chunked Gallery view eliminates UI freezes on folders and texture stores with thousands of items.",
    "Added lazy thumbnail decoding for Texture Dictionary (#td) entries directly in Gallery view.",
    "Added visual file-extension filter chips below the toolbar to filter folders and categories by type.",
    "Added post-update Changelog popup and Settings > Changelog menu entry.",
    "Added Gallery / List view toggle with adjustable tile size and transparency checkerboard.",
    "Added customizable column visibility, column resizing, and tree filtering in Explorer.",
    "Improved inline Audio & Bink 2 Video preview pane with scrubbing, volume persistence, and keyboard navigation.",
    "Added interactive 3D World mode with streaming map blocks, interiors, time-of-day presets, and water toggle.",
    "Added Peds mode to inspect assembled characters and animals in 3D and export them as .glb.",
    "Added Favorites manager with custom labels, folder notes, and fast search.",
];

struct Version4 { a: i64, b: i64, c: i64, d: i64 }

// System.Version.TryParse: two to four dot-separated non-negative numbers;
// missing parts are -1 as in .NET, which Normalize turns to 0.
fn parse_version(text: const u8[:]) -> Version4, bool {
    var v = Version4 { a: 0, b: 0, c: -1, d: -1 };
    let parts = split(trim(text), '.');
    if parts.len < 2 || parts.len > 4 { return v, false; }
    for p, i in parts {
        let n, ok = parse_int(p);
        if !ok || n < 0 { return v, false; }
        match i { 0 => { v.a = n; }, 1 => { v.b = n; }, 2 => { v.c = n; }, _ => { v.d = n; } }
    }
    return v, true;
}

fn normalized(v: Version4) -> Version4 { Version4 { a: v.a, b: v.b, c: max(0, v.c), d: max(0, v.d) } }

fn version_greater(x: Version4, y: Version4) -> bool {
    if x.a != y.a { return x.a > y.a; }
    if x.b != y.b { return x.b > y.b; }
    if x.c != y.c { return x.c > y.c; }
    return x.d > y.d;
}

// ShouldShowAfterUpdate: a development build (0.0.0) never shows it.
fn changelog_due(current: Version4) -> bool {
    if current.a == 0 && current.b == 0 && current.c <= 0 { return false; }
    var text: u8[>..] = [];
    if !load_file("lastversion.txt", text) { return true; }
    let last, ok = parse_version(text);
    if !ok { return true; }
    return version_greater(normalized(current), normalized(last));
}

fn mark_changelog_seen(current: Version4) {
    let n = normalized(current);
    save_file("lastversion.txt", str(n.a, ".", n.b, ".", n.c, ".", n.d));
}
