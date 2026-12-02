# RageForge

Independent open-source research, visualization, and extraction toolkit for next-generation RAGE engine archives (`RPF9` archives and `TTPF` texture stores). GUI + CLI, Windows x64.

> **Two editions.** This is the main CrabForge, the C# edition (.NET 10 and Avalonia, Windows). A port to Goose that runs natively on Linux and Windows is in development on the [`goose-port`](https://github.com/Crab-Port/CrabForge/tree/goose-port) branch, with its own `goose-v` releases. Both editions read and write the same index caches and settings. This edition's updater installs only its own `v` releases, and a git checkout updates from the branch it is on (`update.cmd`, or the update item in the Settings menu).

> **Disclaimer:** This repository contains **source code only**. It contains **no copyrighted game files, game assets, encryption keys, or proprietary third-party binaries**. All tests use synthetic data. Users are solely responsible for ensuring they only inspect lawfully accessible local files.

## Credits & Lineage

This edition combines the latest upstream viewer/assembler improvements with restored export capabilities and new quality-of-life features:

- **[nullbrik/RageForge](https://github.com/nullbrik/RageForge) (`v0.7.271126`)** — Upstream base: RPF9 carving & TTPF decoding core, 3D World streaming viewer, 3D Peds character/animal assembler, Xbox BCPack BC1 support, RDNA2 shader disassembler, unit test suite, and safe browser-only update check.
- **[Ahmet-Dedeler/bcpack-rs](https://github.com/Ahmet-Dedeler/bcpack-rs)** — Clean-room BCPack BC7 block rebuild and constant tables (MIT OR Apache-2.0), used for full-size BC7 textures stored in Xbox BCPack chunks.
- **[zsy-miao/RageForge](https://github.com/zsy-miao/RageForge) (`v0.4.1`)** — Restored export & extraction layer: `Png` writer, `GltfExport` (`.glb`), `SceneExport`, `AwcDecoder.WriteWav`, GUI raw/batch texture export, and CLI export commands (`export`, `export-all`, `export-area`, `ttpf dump`, `ttpf dump-all`).

### Added in this Fork

- **In-App Bink 2 Video Player:** Play `.bk2` videos directly inside the viewer window with synchronized audio, Play/Stop (`Space`), time display, and a 1:1 clickable/draggable timeline scrub bar (uses locally installed `radvideo64.exe` from RAD Video Tools).
- **Video Export to `.mp4` / `.mov`:** Export `.bk2` videos directly to H.264/AAC `.mp4` or `.mov` (when `radvideo64.exe` and `ffmpeg.exe` are available locally), or raw `.bk2`.
- **Live Volume Slider & Mute:** Real-time volume control (`0–100%`) and Mute (`M`) in the viewer toolbar for both audio and video playback, persisted locally.
- **Viewer Arrow-Key Navigation:** Browse through files in the current folder/archive directly inside the viewer using `<` / `>` buttons or `Left`/`Right`/`PageUp`/`PageDown` (and `Up`/`Down` for models, videos, and single images).
- **Image Scroll-Wheel Zoom:** Smooth zoom (`10%–1600%`), left-drag panning, and double-click / `Fit` reset for textures and images.
- **Peds `.glb` Export:** Export assembled 3D characters and animals directly from the **Peds** tab.
- **Favorites & Archive Notes:**
  - Dedicated **Favorites** tab (`Ctrl+6`) and **Favorites** root node in the Explorer tree.
  - Star (`Ctrl+D` / `F2`) and assign custom names to any resource or texture from the Explorer or Viewer.
  - Add custom notes to archives and folders in the Explorer tree (double-click, `F2`, or right-click).

## Features

- **Explorer (`Ctrl+1`):** Browse indexed resources by category, archive, texture store, or favorites, with search and sortable columns.
- **World (`Ctrl+2`):** Fly over the map in 3D with native LOD hierarchy streaming (HD, LOD, SLOD1-3) up to 6 km, sky, time of day, fog, and water.
- **Peds (`Ctrl+3`):** Assemble modular characters and animals in 3D with face textures and export as `.glb`.
- **Audio (`Ctrl+4`):** Every AWC archive, grouped automatically (music and long streams, stems, engines, dialogue, SFX banks), with a shared preview pane.
- **Radio (`Ctrl+5`):** Radio stations, music banks, mixes, and songs with their titles and durations.
- **Favorites (`Ctrl+6`):** Search, filter by type, rename, open, and organize starred assets.
- **3D Viewer (GPU):** Textured models, orbit / pan / zoom, export to `.glb`.
- **Textures (`.ttpf`):** AMD Gfx10/RDNA2 detiling + BC1–BC7 + Xbox BCPack BC1/BC7, export to `.png`.
- **Audio (`AWC` / Opus):** Play audio with live volume control and export to `.wav`.
- **Video (`Bink 2`):** Header inspection, in-app playback (requires `radvideo64.exe` from RAD Video Tools), and export to `.mp4`, `.mov` (requires `radvideo64.exe` + `ffmpeg.exe`), or raw `.bk2`.
- **Shaders:** RDNA2 pipeline cache disassembly (GFX10.3 ISA and pseudo-HLSL).

## Optional External Tools (Not Bundled)

To comply with third-party licenses, no proprietary binaries are included in this repository or its releases:

- **RAD Video Tools (`radvideo64.exe`):** Required for in-app `.bk2` video playback and `.mp4`/`.mov` video conversion. Download officially from [radgametools.com](https://www.radgametools.com/bnkdown.htm) and either install RAD Video Tools or place `radvideo64.exe` in the same folder as `RageForge.Gui.exe`.
- **FFmpeg (`ffmpeg.exe`):** Required only for `.mp4` / `.mov` video encoding (must be in `PATH` or in the same folder as `RageForge.Gui.exe`). Raw `.bk2` export works without external tools.

## CLI

```
rageforge index <gameRoot>                        Index every archive (cached)
rageforge categories <gameRoot>                   Categories with item counts
rageforge archives <gameRoot>                     Archives with item counts
rageforge list <gameRoot> [category] [n]          List indexed files of a category
rageforge search <gameRoot> <text> [n]            Search every archive by name
rageforge show <gameRoot> <name>                  Describe a model, textures, audio, video, place or text
rageforge peds <gameRoot> [filter]                Characters and animals with their pieces
rageforge export <gameRoot> <name> <out>          Export .glb, .png, .wav, .bk2, text, or raw
rageforge export-all <gameRoot> <category> <out>  Export every file of a category
rageforge export-area <gameRoot> <block> <radius> <out>  Export a map area as one .glb
rageforge info <archive.rpf>                      Show an RPF9 header
rageforge ttpf list <store.ttpf>                  List textures in a store
rageforge ttpf dump <store.ttpf> <out> [format]   Decode every texture to PNG
rageforge ttpf dump-all <gameRoot> <out>          Decode every store of the game
rageforge shaders <shaders.rpf> [n] [--hlsl]      Shader cache summary or one shader's disassembly
rageforge materials <gameRoot> <model>            Shader parameters and textures of a model
```

## Local Files & Privacy

RageForge opens archives read-only and never modifies original files. It stores only local user data under `%LOCALAPPDATA%\RageForge\`:

- `index\` — cached scan metadata
- `favorites.json` / `notes.json` — user-created favorites and archive/folder notes
- `lastfolder.txt`, `theme.txt`, `volume.txt` — UI preferences
- `crash.log` — local error log

## Build from Source

Requires the .NET 10 SDK.

```
git clone https://github.com/Crab-Port/CrabForge.git
cd CrabForge
dotnet build RageForge.slnx -c Release
dotnet test -c Release
```

## License

RageForge is licensed under the [GNU Lesser General Public License v3.0](LICENSE) (`LGPL-3.0-only`). The LGPL supplements the [GNU GPL v3.0](COPYING), included as required. Third-party notices are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

This project is independent and is not affiliated with or endorsed by Rockstar Games, Take-Two Interactive, or Epic Games.
