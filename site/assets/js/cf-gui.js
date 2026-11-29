/* 1:1 CrabForge GUI Visualizations (App.axaml, MainWindow.axaml, ViewerWindow.axaml, WaveformControl.cs)
   All fixtures are clean neutral synthetic data (zero game assets, names, textures, or audio). */

(function () {
  "use strict";

  const mqlReduced = window.matchMedia("(prefers-reduced-motion: reduce)");

  // ---- Lucide SVG icons (matching gui/icons.goose, <= 16px) ----
  const SVG_PATHS = {
    folderOpen: '<path d="m6 14 1.5-2.9A2 2 0 0 1 9.24 10H20a2 2 0 0 1 1.94 2.5l-1.54 6a2 2 0 0 1-1.95 1.5H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h3.9a2 2 0 0 1 1.69.9l.81 1.2a2 2 0 0 0 1.67.9H18a2 2 0 0 1 2 2v2"/>',
    folder: '<path d="M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z"/>',
    globe: '<circle cx="12" cy="12" r="10"/><path d="M12 2a14.5 14.5 0 0 0 0 20 14.5 14.5 0 0 0 0-20"/><path d="M2 12h20"/>',
    users: '<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M22 21v-2a4 4 0 0 0-3-3.87"/><path d="M16 3.13a4 4 0 0 1 0 7.75"/>',
    headphones: '<path d="M3 14h3a2 2 0 0 1 2 2v3a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-7a9 9 0 0 1 18 0v7a2 2 0 0 1-2 2h-1a2 2 0 0 1-2-2v-3a2 2 0 0 1 2-2h3"/>',
    radio: '<path d="M4.9 19.1C1 15.2 1 8.8 4.9 4.9"/><path d="M7.8 16.2c-2.3-2.3-2.3-6.1 0-8.5"/><circle cx="12" cy="12" r="2"/><path d="M16.2 7.8c2.3 2.3 2.3 6.1 0 8.5"/><path d="M19.1 4.9C23 8.8 23 15.1 19.1 19"/>',
    star: '<polygon points="12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2"/>',
    starFill: '<polygon fill="currentColor" points="12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2"/>',
    arrowLeft: '<path d="m12 19-7-7 7-7"/><path d="M19 12H5"/>',
    arrowRight: '<path d="M5 12h14"/><path d="m12 5 7 7-7 7"/>',
    arrowUp: '<path d="m5 12 7-7 7 7"/><path d="M12 19V5"/>',
    refresh: '<path d="M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8"/><path d="M21 3v5h-5"/><path d="M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16"/><path d="M8 16H3v5"/>',
    search: '<circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/>',
    chevronDown: '<path d="m6 9 6 6 6-6"/>',
    chevronUp: '<path d="m18 15-6-6-6 6"/>',
    chevronLeft: '<path d="m15 18-6-6 6-6"/>',
    chevronRight: '<path d="m9 18 6-6-6-6"/>',
    grid: '<rect width="7" height="7" x="3" y="3" rx="1"/><rect width="7" height="7" x="14" y="3" rx="1"/><rect width="7" height="7" x="14" y="14" rx="1"/><rect width="7" height="7" x="3" y="14" rx="1"/>',
    list: '<line x1="8" x2="21" y1="6" y2="6"/><line x1="8" x2="21" y1="12" y2="12"/><line x1="8" x2="21" y1="18" y2="18"/><line x1="3" x2="3.01" y1="6" y2="6"/><line x1="3" x2="3.01" y1="12" y2="12"/><line x1="3" x2="3.01" y1="18" y2="18"/>',
    box: '<path d="M21 8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73l7 4a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16Z"/><path d="m3.3 7 8.7 5 8.7-5"/><path d="M12 22V12"/>',
    image: '<rect width="18" height="18" x="3" y="3" rx="2" ry="2"/><circle cx="9" cy="9" r="2"/><path d="m21 15-3.086-3.086a2 2 0 0 0-2.828 0L6 21"/>',
    music: '<path d="M9 18V5l12-2v13"/><circle cx="6" cy="18" r="3"/><circle cx="18" cy="16" r="3"/>',
    film: '<rect width="18" height="18" x="3" y="3" rx="2"/><path d="M7 3v18"/><path d="M3 7.5h4"/><path d="M3 12h18"/><path d="M3 16.5h4"/><path d="M17 3v18"/><path d="M17 7.5h4"/><path d="M17 16.5h4"/>',
    cpu: '<rect width="16" height="16" x="4" y="4" rx="2"/><rect width="6" height="6" x="9" y="9" rx="1"/><path d="M15 2v2"/><path d="M15 20v2"/><path d="M2 15h2"/><path d="M2 9h2"/><path d="M20 15h2"/><path d="M20 9h2"/><path d="M9 2v2"/><path d="M9 20v2"/>',
    archive: '<rect width="20" height="5" x="2" y="3" rx="1"/><path d="M4 8v11a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8"/><path d="M10 12h4"/>',
    layers: '<polygon points="12 2 2 7 12 12 22 7 12 2"/><polyline points="2 17 12 22 22 17"/><polyline points="2 12 12 17 22 12"/>',
    house: '<path d="M15 21v-8a1 1 0 0 0-1-1h-4a1 1 0 0 0-1 1v8"/><path d="M3 10a2 2 0 0 1 .709-1.528l7-5.999a2 2 0 0 1 2.582 0l7 5.999A2 2 0 0 1 21 10v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
    map: '<path d="M14.106 5.553a2 2 0 0 0 1.788 0l3.659-1.83A1 1 0 0 1 21 4.619v12.764a1 1 0 0 1-.553.894l-4.553 2.277a2 2 0 0 1-1.788 0l-4.212-2.106a2 2 0 0 0-1.788 0l-3.659 1.83A1 1 0 0 1 3 19.381V6.618a1 1 0 0 1 .553-.894l4.553-2.277a2 2 0 0 1 1.788 0z"/><path d="M15 5.764v15"/><path d="M9 3.236v15"/>',
    save: '<path d="M15.2 3a2 2 0 0 1 1.4.6l3.8 3.8a2 2 0 0 1 .6 1.4V19a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z"/><path d="M17 21v-7a1 1 0 0 0-1-1H8a1 1 0 0 0-1 1v7"/><path d="M7 3v4a1 1 0 0 0 1 1h7"/>',
    rotateCcw: '<path d="M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8"/><path d="M3 3v5h5"/>',
    maximize: '<polyline points="15 3 21 3 21 9"/><polyline points="9 21 3 21 3 15"/><line x1="21" x2="14" y1="3" y2="10"/><line x1="3" x2="10" y1="21" y2="14"/>',
    play: '<polygon points="6 3 20 12 6 21 6 3"/>',
    pause: '<rect x="14" y="4" width="4" height="16" rx="1"/><rect x="6" y="4" width="4" height="16" rx="1"/>',
    square: '<rect width="14" height="14" x="5" y="5" rx="1"/>',
    vol2: '<polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><path d="M15.54 8.46a5 5 0 0 1 0 7.07"/><path d="M19.07 4.93a10 10 0 0 1 0 14.14"/>',
    volX: '<polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><line x1="22" x2="16" y1="9" y2="15"/><line x1="16" x2="22" y1="9" y2="15"/>',
    x: '<path d="M18 6 6 18"/><path d="m6 6 12 12"/>',
    sun: '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M6.34 17.66l-1.41 1.41M19.07 4.93l-1.41 1.41"/>',
    moon: '<path d="M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z"/>',
    gauge: '<path d="m12 14 4-4"/><path d="M3.34 19a10 10 0 1 1 17.32 0"/>',
    mic: '<path d="M12 2a3 3 0 0 0-3 3v7a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3Z"/><path d="M19 10v2a7 7 0 0 1-14 0v-2"/><line x1="12" x2="12" y1="19" y2="22"/>',
    disc: '<circle cx="12" cy="12" r="10"/><circle cx="12" cy="12" r="2"/>',
    check: '<polyline points="20 6 9 17 4 12"/>',
    dot: '<circle cx="12" cy="12" r="4" fill="currentColor"/>',
  };

  function icon(name, cls = "", size = 13) {
    const p = SVG_PATHS[name] || SVG_PATHS.box;
    return `<svg class="icon ${cls}" width="${size}" height="${size}" viewBox="0 0 24 24" aria-hidden="true">${p}</svg>`;
  }

  function esc(str) {
    return String(str)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function fmtClock(sec) {
    const s = Math.max(0, Math.floor(sec));
    const m = Math.floor(s / 60);
    const r = s % 60;
    return `${String(m).padStart(2, "0")}:${String(r).padStart(2, "0")}`;
  }

  // ---- Neutral Synthetic Fixtures (zero game content) ----
  const EXPLORER_ITEMS = [
    {
      id: "prop_bench_01",
      name: "prop_bench_01.ydr",
      label: "Bench prop reference",
      ext: ".ydr",
      cat: "models",
      archive: "archive_01.rpf",
      type: "Drawable",
      size: "248 KB",
      sizeBytes: 253952,
      kind: "model",
      mesh: "prop_bench_01",
      icon: "box",
      fav: true,
      tag: "amber",
      dims: "4 meshes",
    },
    {
      id: "prop_lantern_02",
      name: "prop_lantern_02.ydr",
      label: "Lantern post study",
      ext: ".ydr",
      cat: "models",
      archive: "archive_01.rpf",
      type: "Drawable",
      size: "186 KB",
      sizeBytes: 190464,
      kind: "model",
      mesh: "prop_lantern_02",
      icon: "box",
      fav: true,
      tag: "",
      dims: "4 meshes",
    },
    {
      id: "texture_0a1b2c",
      name: "texture_0a1b2c",
      label: "Calibration grid tile",
      ext: ".ttpf",
      cat: "textures",
      archive: "store_01.ttpf",
      type: "TTPF Texture",
      size: "512 KB",
      sizeBytes: 524288,
      kind: "image",
      icon: "image",
      fav: true,
      tag: "blue",
      dims: "512x512",
    },
    {
      id: "audio_bank_01",
      name: "audio_bank_01.awc",
      label: "Audio test bank",
      ext: ".awc",
      cat: "audio",
      archive: "audio_01.rpf",
      type: "AWC Audio",
      size: "1.8 MB",
      sizeBytes: 1887436,
      kind: "audio",
      icon: "music",
      fav: true,
      tag: "",
      dims: "4 tracks",
    },
    {
      id: "clip_intro_01",
      name: "clip_intro_01.bk2",
      label: "",
      ext: ".bk2",
      cat: "video",
      archive: "video_01.rpf",
      type: "Bink 2 Video",
      size: "6.4 MB",
      sizeBytes: 6710886,
      kind: "video",
      icon: "film",
      fav: false,
      tag: "",
      dims: "1920x1080",
    },
    {
      id: "pipeline_01",
      name: "pipeline_01.ps09",
      label: "",
      ext: ".ps09",
      cat: "shaders",
      archive: "shaders_01.rpf",
      type: "PS09 Shader Cache",
      size: "312 KB",
      sizeBytes: 319488,
      kind: "shader",
      icon: "cpu",
      fav: false,
      tag: "",
      dims: "4 shaders",
    },
  ];

  const TREE_NODES = [
    { id: "cat_root", parent: null, depth: 0, kind: "root", glyph: "list", name: "Categories", count: 6, size: "" },
    { id: "cat_models", parent: "cat_root", depth: 1, kind: "cat", cat: "models", glyph: "box", name: "Models", count: 2, size: "" },
    { id: "cat_textures", parent: "cat_root", depth: 1, kind: "cat", cat: "textures", glyph: "image", name: "Textures", count: 1, size: "" },
    { id: "cat_audio", parent: "cat_root", depth: 1, kind: "cat", cat: "audio", glyph: "music", name: "Audio", count: 1, size: "" },
    { id: "cat_video", parent: "cat_root", depth: 1, kind: "cat", cat: "video", glyph: "film", name: "Video", count: 1, size: "" },
    { id: "cat_shaders", parent: "cat_root", depth: 1, kind: "cat", cat: "shaders", glyph: "cpu", name: "Shaders", count: 1, size: "" },
    { id: "files_root", parent: null, depth: 0, kind: "root", glyph: "folder", name: "Files", count: 5, size: "" },
    { id: "arc_01", parent: "files_root", depth: 1, kind: "archive", archive: "archive_01.rpf", glyph: "archive", name: "archive_01.rpf", count: 2, size: "434 KB" },
    { id: "arc_store", parent: "files_root", depth: 1, kind: "archive", archive: "store_01.ttpf", glyph: "grid", name: "store_01.ttpf", count: 1, size: "512 KB" },
    { id: "arc_audio", parent: "files_root", depth: 1, kind: "archive", archive: "audio_01.rpf", glyph: "archive", name: "audio_01.rpf", count: 1, size: "1.8 MB" },
    { id: "arc_video", parent: "files_root", depth: 1, kind: "archive", archive: "video_01.rpf", glyph: "archive", name: "video_01.rpf", count: 1, size: "6.4 MB" },
    { id: "arc_shaders", parent: "files_root", depth: 1, kind: "archive", archive: "shaders_01.rpf", glyph: "archive", name: "shaders_01.rpf", count: 1, size: "312 KB" },
  ];

  const WORLD_PLACES = [
    { name: "block_grid_01", kind: "Map", glyph: "map", mesh: "block_grid_01", info: "block_grid_01  ·  Map block  ·  HD + LOD + SLOD rings" },
    { name: "interior_hall_01", kind: "Interior", glyph: "house", mesh: "prop_bench_01", info: "interior_hall_01  ·  Interior  ·  Synthetic reference room" },
    { name: "interior_studio_02", kind: "Interior", glyph: "house", mesh: "prop_lantern_02", info: "interior_studio_02  ·  Interior  ·  Lighting fixture assembly" },
    { name: "block_harbor_02", kind: "Map", glyph: "map", mesh: "block_grid_01", info: "block_harbor_02  ·  Map block  ·  Waterline test sector" },
    { name: "block_ridge_03", kind: "Map", glyph: "map", mesh: "block_grid_01", info: "block_ridge_03  ·  Map block  ·  Outer LOD perimeter" },
  ];

  const PED_ITEMS = [
    { name: "rig_mannequin_01", kind: "Player", pieces: 4, filter: "People" },
    { name: "rig_mannequin_02", kind: "Story", pieces: 4, filter: "People" },
    { name: "rig_figure_03", kind: "World ped", pieces: 3, filter: "People" },
    { name: "rig_quadruped_01", kind: "Animal", pieces: 3, filter: "Animals" },
  ];

  const AUDIO_GROUPS = [
    { id: "all", name: "All Audio", glyph: "music", desc: "Every indexed .awc audio file" },
    { id: "music", name: "Music & Long Streams", glyph: "music", desc: "Stereo / 2ch streams and long tracks" },
    { id: "stems", name: "Multichannel / Stems", glyph: "layers", desc: "3+ channel adaptive score stems" },
    { id: "engines", name: "Engines & Granular", glyph: "gauge", desc: "AWCs containing granular loop chunks" },
    { id: "voice", name: "Dialogue & Voice", glyph: "mic", desc: "32 kHz voice assets or speech chunks" },
    { id: "large_sfx", name: "Large SFX Banks (10+)", glyph: "archive", desc: "48 kHz sound banks with 10+ tracks" },
    { id: "small_sfx", name: "Small Banks (2-9)", glyph: "folder", desc: "48 kHz sound banks with 2 to 9 tracks" },
    { id: "single", name: "Single Short Sounds", glyph: "vol2", desc: "Single-track 48 kHz SFX" },
  ];

  const AUDIO_ROWS = [
    {
      id: "audio_bank_01",
      name: "audio_bank_01.awc",
      group: "music",
      groupLabel: "Music & Long Streams",
      tracks: 4,
      duration: "0:32",
      durationSec: 32,
      format: "Stream · 48kHz",
      stream: true,
      size: "1.8 MB",
      sizeBytes: 1887436,
      archive: "audio_01.rpf",
      fav: true,
      tag: "amber",
      seed: 1,
      trackList: [
        { name: "Track 00", ch: 2, rate: "48 kHz", sec: 32.0 },
        { name: "Track 01", ch: 2, rate: "48 kHz", sec: 28.4 },
        { name: "Track 02", ch: 2, rate: "48 kHz", sec: 19.6 },
        { name: "Track 03", ch: 2, rate: "48 kHz", sec: 14.2 },
      ],
    },
    {
      id: "ambient_loop_01",
      name: "ambient_loop_01.awc",
      group: "stems",
      groupLabel: "Multichannel / Stems",
      tracks: 6,
      duration: "1:15",
      durationSec: 75,
      format: "Stream · 48kHz",
      stream: true,
      size: "3.2 MB",
      sizeBytes: 3355443,
      archive: "audio_01.rpf",
      fav: false,
      tag: "",
      seed: 2,
      trackList: [
        { name: "Track 00", ch: 6, rate: "48 kHz", sec: 75.0 },
        { name: "Track 01", ch: 6, rate: "48 kHz", sec: 64.5 },
        { name: "Track 02", ch: 4, rate: "48 kHz", sec: 52.0 },
      ],
    },
    {
      id: "engine_loop_01",
      name: "engine_loop_01.awc",
      group: "engines",
      groupLabel: "Engines & Granular",
      tracks: 2,
      duration: "0:18",
      durationSec: 18,
      format: "Bank · 48kHz · Granular",
      stream: false,
      size: "640 KB",
      sizeBytes: 655360,
      archive: "audio_02.rpf",
      fav: false,
      tag: "",
      seed: 3,
      trackList: [
        { name: "Track 00", ch: 1, rate: "48 kHz", sec: 18.0 },
        { name: "Track 01", ch: 1, rate: "48 kHz", sec: 12.5 },
      ],
    },
    {
      id: "sfx_bank_02",
      name: "sfx_bank_02.awc",
      group: "large_sfx",
      groupLabel: "Large SFX Banks (10+)",
      tracks: 14,
      duration: "4.2s",
      durationSec: 4.2,
      format: "Bank · 48kHz",
      stream: false,
      size: "912 KB",
      sizeBytes: 933888,
      archive: "audio_02.rpf",
      fav: false,
      tag: "",
      seed: 4,
      trackList: [
        { name: "Track 00", ch: 1, rate: "48 kHz", sec: 4.2 },
        { name: "Track 01", ch: 1, rate: "48 kHz", sec: 2.8 },
        { name: "Track 02", ch: 1, rate: "48 kHz", sec: 1.9 },
      ],
    },
    {
      id: "score_cue_01",
      name: "score_cue_01.awc",
      group: "music",
      groupLabel: "Music & Long Streams",
      tracks: 2,
      duration: "0:48",
      durationSec: 48,
      format: "Stream · 48kHz · Markers",
      stream: true,
      size: "2.4 MB",
      sizeBytes: 2516582,
      archive: "audio_01.rpf",
      fav: true,
      tag: "blue",
      seed: 5,
      trackList: [
        { name: "Track 00", ch: 2, rate: "48 kHz", sec: 48.0 },
        { name: "Track 01", ch: 2, rate: "48 kHz", sec: 36.0 },
      ],
    },
  ];

  const RADIO_BANKS = [
    { id: "rb1", name: "radio_music_01.awc", kind: "Music", type: "Music", tracks: 6, dur: "3:14", size: "8.4 MB", archive: "radio_bank_01.rpf", fav: true, tag: "amber", station: "station_01" },
    { id: "rb2", name: "radio_music_02.awc", kind: "Music", type: "Music", tracks: 4, dur: "2:48", size: "6.1 MB", archive: "radio_bank_01.rpf", fav: false, tag: "", station: "station_02" },
    { id: "rb3", name: "radio_mix_01.awc", kind: "Mix", type: "2-Stream Mix", tracks: 2, dur: "14:20", size: "19.2 MB", archive: "radio_bank_02.rpf", fav: false, tag: "blue", station: "station_01" },
    { id: "rb4", name: "radio_music_03.awc", kind: "Music", type: "Music", tracks: 5, dur: "2:55", size: "7.0 MB", archive: "radio_bank_02.rpf", fav: false, tag: "", station: "station_03" },
  ];

  const RADIO_STATIONS = [
    { id: "station_01", name: "station_01", count: 4 },
    { id: "station_02", name: "station_02", count: 2 },
    { id: "station_03", name: "station_03", count: 2 },
  ];

  const RADIO_TRACKS = [
    { num: 1, station: "station_01", title: "track_01", artist: "artist_01", kind: "Song", dur: "3:14", sec: 194, size: "4.2 MB", archive: "radio_bank_01.rpf", seed: 1 },
    { num: 2, station: "station_01", title: "track_02", artist: "artist_02", kind: "Song", dur: "2:48", sec: 168, size: "3.6 MB", archive: "radio_bank_01.rpf", seed: 2 },
    { num: 3, station: "station_01", title: "intro_clip_01", artist: "host_01", kind: "Speech", dur: "0:18", sec: 18, size: "420 KB", archive: "radio_bank_02.rpf", seed: 3 },
    { num: 4, station: "station_01", title: "stinger_01", artist: "station_01", kind: "Ident", dur: "0:06", sec: 6, size: "148 KB", archive: "radio_bank_02.rpf", seed: 4 },
    { num: 1, station: "station_02", title: "track_03", artist: "artist_03", kind: "Song", dur: "3:02", sec: 182, size: "4.0 MB", archive: "radio_bank_01.rpf", seed: 5 },
    { num: 2, station: "station_02", title: "host_break_01", artist: "host_02", kind: "Speech", dur: "0:24", sec: 24, size: "510 KB", archive: "radio_bank_01.rpf", seed: 6 },
    { num: 1, station: "station_03", title: "track_04", artist: "artist_04", kind: "Song", dur: "2:55", sec: 175, size: "3.8 MB", archive: "radio_bank_02.rpf", seed: 7 },
    { num: 2, station: "station_03", title: "ident_02", artist: "station_03", kind: "Ident", dur: "0:08", sec: 8, size: "192 KB", archive: "radio_bank_02.rpf", seed: 8 },
  ];

  const DICT_TEXTURES = [
    { id: "texture_0a1b2c", name: "texture_0a1b2c", w: 512, h: 512, fmt: "BC7_UNORM", variant: 0 },
    { id: "tile_normal_01", name: "tile_normal_01", w: 512, h: 512, fmt: "BC5_UNORM", variant: 1 },
    { id: "tile_mask_01", name: "tile_mask_01", w: 256, h: 256, fmt: "BC1_UNORM", variant: 2 },
  ];

  const SHADER_ENTRIES = [
    {
      stage: "PS",
      hash: "0x0000A1B2C3D4E5F6",
      size: "1.4 KB",
      display: "PS  0x0000A1B2C3D4E5F6  1.4 KB",
      isa: `; Synthetic RDNA2 GFX10.3 disassembly listing\n; Stage: PS   PSO: 0x0000A1B2C3D4E5F6\ns_clause       0x1\ns_load_dwordx4 s[4:7], s[0:1], 0x00\ns_load_dwordx4 s[8:11], s[0:1], 0x10\ns_waitcnt      lgkmcnt(0)\nv_mul_f32      v0, v0, s4\nv_fma_f32      v1, v1, s5, s8\nv_max_f32      v2, v2, 0.0\nexp            mrt0 v0, v1, v2, v3 done compr vm\ns_endpgm`,
      hlsl: `// Synthetic pseudo-HLSL translation (--hlsl)\n// Stage: PS   PSO: 0x0000A1B2C3D4E5F6\nfloat4 main(float4 texcoord0 : TEXCOORD0) : SV_Target\n{\n    float r = texcoord0.x * cb0[0].x;\n    float g = mad(texcoord0.y, cb0[0].y, cb0[1].x);\n    float b = max(texcoord0.z, 0.0);\n    return float4(r, g, b, texcoord0.w);\n}`,
    },
    {
      stage: "CS",
      hash: "0x00007F8E9D0C1B2A",
      size: "2.1 KB",
      display: "CS  0x00007F8E9D0C1B2A  2.1 KB",
      isa: `; Synthetic RDNA2 GFX10.3 compute listing\n; Stage: CS   PSO: 0x00007F8E9D0C1B2A\ns_load_dwordx2 s[4:5], s[0:1], 0x00\ns_waitcnt      lgkmcnt(0)\nv_lshlrev_b32  v2, 2, v0\nflat_load_dword v3, v[2:3]\ns_waitcnt      vmcnt(0) lgkmcnt(0)\nv_add_f32      v3, v3, s4\nflat_store_dword v[2:3], v3\ns_endpgm`,
      hlsl: `// Synthetic pseudo-HLSL compute translation (--hlsl)\n// Stage: CS   PSO: 0x00007F8E9D0C1B2A\n[numthreads(64, 1, 1)]\nvoid main(uint3 tid : SV_DispatchThreadID)\n{\n    float val = rwBuffer[tid.x];\n    rwBuffer[tid.x] = val + cb0[0].x;\n}`,
    },
    {
      stage: "NGG",
      hash: "0x0000334455667788",
      size: "960 B",
      display: "NGG 0x0000334455667788  960 B",
      isa: `; Synthetic RDNA2 GFX10.3 NGG geometry listing\n; Stage: NGG  PSO: 0x0000334455667788\ns_mov_b32      m0, s2\ns_sendmsg      sendmsg(MSG_GS_ALLOC_REQ)\nv_mul_f32      v4, v0, s8\nv_fma_f32      v4, v1, s9, v4\nexp            pos0 v4, v5, v6, v7 done\ns_endpgm`,
      hlsl: `// Synthetic pseudo-HLSL NGG translation (--hlsl)\n// Stage: NGG  PSO: 0x0000334455667788\nfloat4 main(float3 pos : POSITION) : SV_Position\n{\n    return mul(float4(pos, 1.0), cbViewProj);\n}`,
    },
    {
      stage: "RT",
      hash: "0x000099AABBCCDDEE",
      size: "3.8 KB",
      display: "RT  0x000099AABBCCDDEE  3.8 KB",
      isa: `; Synthetic RDNA2 GFX10.3 ray query listing\n; Stage: RT   PSO: 0x000099AABBCCDDEE\nimage_bvh64_intersect_ray v[4:7], v[8:19], s[8:11]\ns_waitcnt      vmcnt(0)\nv_cmp_gt_f32   vcc_lo, v4, 0.0\ns_cbranch_vccz label_miss\nlabel_miss:\ns_endpgm`,
      hlsl: `// Synthetic pseudo-HLSL ray query translation (--hlsl)\n// Stage: RT   PSO: 0x000099AABBCCDDEE\nbool TraceVisibility(float3 origin, float3 dir)\n{\n    float hitT = IntersectBvh64(accelStruct, origin, dir);\n    return hitT > 0.0;\n}`,
    },
  ];

  // ---- Shared Viewport Registry (so site.js theme toggle redraws them) ----
  const managedViewports = [];
  const managedRedraws = [];

  window.CrabGuiWidgets = {
    redrawAll() {
      managedViewports.forEach((vp) => vp.renderOnce());
      managedRedraws.forEach((fn) => fn());
    },
  };

  function registerViewport(vp) {
    managedViewports.push(vp);
    return vp;
  }

  // ---- Exact WaveformControl.cs Canvas Renderer ----
  function buildBins(seed) {
    const count = 160;
    const bins = [];
    for (let i = 0; i < count; i++) {
      const t = i / count;
      const env = Math.sin(t * Math.PI) * 0.65 + 0.35;
      const a = Math.abs(Math.sin(i * (0.28 + seed * 0.05) + seed * 1.7));
      const b = Math.abs(Math.cos(i * (0.71 + seed * 0.09) - seed * 0.6));
      const c = Math.abs(Math.sin(i * 1.43 + seed * 2.3));
      const peak = Math.min(0.95, (0.24 + 0.42 * a + 0.24 * b + 0.14 * c) * env);
      const rms = peak * (0.48 + 0.16 * b);
      bins.push({ min: -peak * (0.88 + 0.12 * c), max: peak, rms });
    }
    return bins;
  }

  function renderWaveformExact(canvas, bins, progress, gain) {
    const rect = canvas.getBoundingClientRect();
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const w = Math.max(1, Math.round(rect.width * dpr));
    const h = Math.max(1, Math.round(rect.height * dpr));
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = w;
      canvas.height = h;
    }
    const ctx = canvas.getContext("2d");
    if (!ctx) return;

    // WaveformControl.cs exact palette:
    // Bg #141418, Border #333338, Zero #45FFFFFF,
    // PeakUnplayed #4B6399, RmsUnplayed #6E86BC, PeakPlayed #3B82F6, RmsPlayed #93C5FD, Playhead #FFFFFF
    ctx.clearRect(0, 0, w, h);
    ctx.fillStyle = "#141418";
    ctx.fillRect(0, 0, w, h);
    ctx.strokeStyle = "#333338";
    ctx.lineWidth = Math.max(1, dpr);
    ctx.strokeRect(0.5, 0.5, w - 1, h - 1);

    const midY = h * 0.5;
    ctx.strokeStyle = "rgba(255, 255, 255, 0.27)";
    ctx.lineWidth = Math.max(1, dpr);
    ctx.beginPath();
    ctx.moveTo(1, midY);
    ctx.lineTo(w - 1, midY);
    ctx.stroke();

    const ampScale = (h - 6 * dpr) * 0.5 * gain;
    const playX = Math.max(0, Math.min(1, progress)) * w;
    const stepCount = bins.length;
    const lw = Math.max(1.2 * dpr, (w / stepCount) * 0.68);

    for (let i = 0; i < stepCount; i++) {
      const bin = bins[i];
      const x = ((i + 0.5) / stepCount) * w;
      const played = x <= playX && progress > 0.001;

      const yTop = midY - bin.max * ampScale;
      const yBot = midY - bin.min * ampScale;
      ctx.fillStyle = played ? "#3B82F6" : "#4B6399";
      ctx.fillRect(x - lw * 0.5, yTop, lw, Math.max(1 * dpr, yBot - yTop));

      const rmsPx = bin.rms * ampScale;
      if (rmsPx >= 1) {
        ctx.fillStyle = played ? "#93C5FD" : "#6E86BC";
        ctx.fillRect(x - lw * 0.5, midY - rmsPx, lw, rmsPx * 2);
      }
    }

    if (progress > 0.001) {
      ctx.strokeStyle = "#FFFFFF";
      ctx.lineWidth = 1.5 * dpr;
      ctx.beginPath();
      ctx.moveTo(playX, 2 * dpr);
      ctx.lineTo(playX, h - 2 * dpr);
      ctx.stroke();
    }
  }

  // ---- Independent RGBA Channel Texture Renderer (exact ViewerWindow.axaml R/G/B/A toggles) ----
  function drawTextureRGBA(canvas, channels, variant) {
    const ctx = canvas.getContext("2d");
    if (!ctx) return;
    const s = 128;
    canvas.width = s;
    canvas.height = s;
    const img = ctx.createImageData(s, s);
    const data = img.data;

    const cR = channels.r;
    const cG = channels.g;
    const cB = channels.b;
    const cA = channels.a;
    const alphaOnly = !cR && !cG && !cB && cA;

    for (let y = 0; y < s; y++) {
      for (let x = 0; x < s; x++) {
        const idx = (y * s + x) * 4;
        const u = x / (s - 1);
        const v = y / (s - 1);
        const dx = u - 0.5;
        const dy = v - 0.5;
        const dist = Math.hypot(dx, dy);

        let r = 38;
        let g = 40;
        let b = 46;
        let a = 255;

        if (variant === 1) {
          // Synthetic tangent-space normal test tile (neutral geometric bevels)
          const nx = Math.sin(u * Math.PI * 6) * 0.45;
          const ny = Math.sin(v * Math.PI * 6) * 0.45;
          const nz = Math.sqrt(Math.max(0.05, 1 - nx * nx - ny * ny));
          r = Math.round((nx * 0.5 + 0.5) * 255);
          g = Math.round((ny * 0.5 + 0.5) * 255);
          b = Math.round((nz * 0.5 + 0.5) * 255);
          a = dist > 0.48 && (Math.abs(dx) > 0.38 || Math.abs(dy) > 0.38) ? 0 : 255;
        } else if (variant === 2) {
          // Synthetic channel mask tile
          const qx = x < 64;
          const qy = y < 64;
          r = qx && qy ? 220 : 40;
          g = !qx && qy ? 196 : 40;
          b = qx && !qy ? 235 : 40;
          a = !qx && !qy ? Math.round(((x - 64) / 64) * 255) : 255;
          if (x % 16 === 0 || y % 16 === 0) {
            r = Math.min(255, r + 30);
            g = Math.min(255, g + 30);
            b = Math.min(255, b + 30);
          }
        } else {
          // Calibration grid tile with corner transparency cutouts, rings & RGB bars
          const inCutout = dist > 0.48 && (Math.abs(dx) > 0.36 || Math.abs(dy) > 0.36);
          a = inCutout ? 0 : 255;
          if (x % 16 === 0 || y % 16 === 0) {
            r = 72;
            g = 76;
            b = 88;
          }
          if (Math.abs(dist - 0.34) < 0.024) {
            r = 224;
            g = 176;
            b = 80;
          } else if (Math.abs(dist - 0.18) < 0.02) {
            r = 59;
            g = 130;
            b = 246;
          }
          if (y >= 92 && y <= 108 && x >= 18 && x < 110) {
            const t = (x - 18) / 92;
            if (t < 0.33) { r = 220; g = 68; b = 68; }
            else if (t < 0.66) { r = 62; g = 190; b = 115; }
            else { r = 59; g = 130; b = 246; }
          }
          if (y >= 18 && y <= 32 && x >= 18 && x < 110) {
            const t = (x - 18) / 92;
            r = 224;
            g = 176;
            b = 80;
            a = Math.round(t * 255);
          }
        }

        if (alphaOnly) {
          data[idx] = a;
          data[idx + 1] = a;
          data[idx + 2] = a;
          data[idx + 3] = 255;
        } else {
          data[idx] = cR ? r : 0;
          data[idx + 1] = cG ? g : 0;
          data[idx + 2] = cB ? b : 0;
          data[idx + 3] = cA ? a : 255;
        }
      }
    }
    ctx.putImageData(img, 0, 0);
  }

  // ---- Neutral Synthetic Bink 2 Video Test-Frame Renderer ----
  function drawVideoFrame(canvas, progress, playing, title) {
    const rect = canvas.getBoundingClientRect();
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const w = Math.max(1, Math.round(rect.width * dpr));
    const h = Math.max(1, Math.round(rect.height * dpr));
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = w;
      canvas.height = h;
    }
    const ctx = canvas.getContext("2d");
    if (!ctx) return;

    ctx.fillStyle = "#141416";
    ctx.fillRect(0, 0, w, h);

    // Subtle calibration grid
    const step = 28 * dpr;
    ctx.strokeStyle = "rgba(255, 255, 255, 0.05)";
    ctx.lineWidth = Math.max(1, dpr);
    ctx.beginPath();
    for (let x = 0; x < w; x += step) { ctx.moveTo(x, 0); ctx.lineTo(x, h); }
    for (let y = 0; y < h; y += step) { ctx.moveTo(0, y); ctx.lineTo(w, y); }
    ctx.stroke();

    // Neutral rotating synthetic calibration reticle & sweeping scan ring
    const cx = w * 0.5;
    const cy = h * 0.46;
    const rad = Math.min(w, h) * 0.24;
    const angle = progress * Math.PI * 6;

    ctx.strokeStyle = "rgba(127, 167, 220, 0.35)";
    ctx.lineWidth = 1.5 * dpr;
    ctx.beginPath();
    ctx.arc(cx, cy, rad, 0, Math.PI * 2);
    ctx.stroke();

    ctx.strokeStyle = "#E0B050";
    ctx.lineWidth = 2 * dpr;
    ctx.beginPath();
    ctx.arc(cx, cy, rad * 0.68, angle, angle + Math.PI * 0.85);
    ctx.stroke();

    ctx.strokeStyle = "#3B82F6";
    ctx.beginPath();
    ctx.arc(cx, cy, rad * 0.42, -angle * 1.4, -angle * 1.4 + Math.PI * 1.1);
    ctx.stroke();

    // Crosshairs
    ctx.strokeStyle = "rgba(255, 255, 255, 0.16)";
    ctx.lineWidth = 1 * dpr;
    ctx.beginPath();
    ctx.moveTo(cx - rad * 1.25, cy);
    ctx.lineTo(cx + rad * 1.25, cy);
    ctx.moveTo(cx, cy - rad * 1.25);
    ctx.lineTo(cx, cy + rad * 1.25);
    ctx.stroke();

    // Synthetic frame counter (real computed frame from progress at 30fps, 32s clip = 960 frames)
    const frameNo = Math.round(progress * 960);
    ctx.fillStyle = "rgba(255, 255, 255, 0.78)";
    ctx.font = `${Math.round(11 * dpr)}px "JetBrains Mono", monospace`;
    ctx.textAlign = "center";
    ctx.fillText(
      `${title}  ·  Frame ${String(frameNo).padStart(4, "0")} / 0960  ·  ${playing ? "Playing" : "Paused"}`,
      cx,
      cy + rad * 1.38
    );
  }

  // ---- Shared Menu Bar Component (1:1 MainWindow.axaml lines 22-95) ----
  function createMenuBar(opts) {
    const bar = document.createElement("div");
    bar.className = "cf-menubar";
    bar.setAttribute("role", "menubar");
    bar.setAttribute("aria-label", "CrabForge main menu");

    const menus = ["File", "Edit", "View", "Index", "Tools", "Settings"];
    let openMenu = null;

    function closeAll() {
      bar.querySelectorAll(".cf-menu-pop").forEach((p) => { p.hidden = true; });
      bar.querySelectorAll(".cf-menu-btn").forEach((b) => b.setAttribute("aria-expanded", "false"));
      openMenu = null;
    }

    menus.forEach((name) => {
      const wrap = document.createElement("div");
      wrap.className = "cf-menu-wrap";
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "cf-menu-btn";
      btn.setAttribute("role", "menuitem");
      btn.setAttribute("aria-expanded", "false");
      btn.textContent = name;
      wrap.appendChild(btn);

      if (name === "View") {
        const pop = document.createElement("div");
        pop.className = "cf-menu-pop";
        pop.hidden = true;
        pop.innerHTML = `
          <button type="button" class="cf-menu-opt" data-cf-view-dark>
            <span>Dark Theme</span>
            <span class="cf-menu-shortcut" data-cf-dark-check></span>
          </button>
          <div class="cf-menu-sep"></div>
          <div class="cf-menu-group">Time of Day</div>
          <button type="button" class="cf-menu-opt" data-cf-tod="dawn"><span>Dawn</span><span class="cf-menu-shortcut" data-cf-tod-mark="dawn"></span></button>
          <button type="button" class="cf-menu-opt" data-cf-tod="day"><span>Day</span><span class="cf-menu-shortcut" data-cf-tod-mark="day"></span></button>
          <button type="button" class="cf-menu-opt" data-cf-tod="sunset"><span>Sunset</span><span class="cf-menu-shortcut" data-cf-tod-mark="sunset"></span></button>
          <button type="button" class="cf-menu-opt" data-cf-tod="night"><span>Night</span><span class="cf-menu-shortcut" data-cf-tod-mark="night"></span></button>
          <div class="cf-menu-sep"></div>
          <button type="button" class="cf-menu-opt" data-cf-water>
            <span>Show Water</span>
            <span class="cf-menu-shortcut" data-cf-water-mark></span>
          </button>
        `;
        wrap.appendChild(pop);

        function syncViewMarks() {
          const isDark = document.documentElement.getAttribute("data-theme") !== "light";
          const dk = pop.querySelector("[data-cf-dark-check]");
          if (dk) dk.innerHTML = isDark ? icon("check", "", 12) : "";
          const curTod = opts.getTimeOfDay ? opts.getTimeOfDay() : "day";
          pop.querySelectorAll("[data-cf-tod-mark]").forEach((m) => {
            m.innerHTML = m.getAttribute("data-cf-tod-mark") === curTod ? icon("dot", "", 10) : "";
          });
          const wm = pop.querySelector("[data-cf-water-mark]");
          if (wm) wm.innerHTML = (opts.getShowWater ? opts.getShowWater() : true) ? icon("check", "", 12) : "";
        }

        pop.querySelector("[data-cf-view-dark]").addEventListener("click", () => {
          if (window.CrabTheme && typeof window.CrabTheme.toggle === "function") {
            window.CrabTheme.toggle();
          }
          syncViewMarks();
          closeAll();
        });

        pop.querySelectorAll("[data-cf-tod]").forEach((tb) => {
          tb.addEventListener("click", () => {
            const t = tb.getAttribute("data-cf-tod");
            if (opts.onTimeOfDay) opts.onTimeOfDay(t);
            syncViewMarks();
            closeAll();
          });
        });

        pop.querySelector("[data-cf-water]").addEventListener("click", () => {
          if (opts.onToggleWater) opts.onToggleWater();
          syncViewMarks();
          closeAll();
        });

        btn.addEventListener("click", (e) => {
          e.stopPropagation();
          const willOpen = openMenu !== pop;
          closeAll();
          if (willOpen) {
            syncViewMarks();
            pop.hidden = false;
            btn.setAttribute("aria-expanded", "true");
            openMenu = pop;
          }
        });
      } else {
        btn.addEventListener("click", () => {
          closeAll();
          if (opts.onStatus) opts.onStatus(`${name} menu (desktop action)`);
        });
      }

      bar.appendChild(wrap);
    });

    document.addEventListener("click", closeAll);
    return bar;
  }

  // ---- Shared Mode Strip + Explorer Toolbar (1:1 MainWindow.axaml lines 97-187) ----
  function createModeStrip(opts) {
    const strip = document.createElement("div");
    strip.className = "cf-modestrip";

    const modes = document.createElement("div");
    modes.className = "cf-modes";
    modes.setAttribute("role", "tablist");
    modes.setAttribute("aria-label", "CrabForge workspace mode");

    const modeDefs = [
      { id: "explorer", label: "Explorer", ic: "folderOpen", tip: "Browse files (Ctrl+1)" },
      { id: "world", label: "World", ic: "globe", tip: "Walk the map and interiors in 3D (Ctrl+2)" },
      { id: "peds", label: "Peds", ic: "users", tip: "Characters and animals assembled in 3D (Ctrl+3)" },
      { id: "audio", label: "Audio", ic: "headphones", tip: "Automatically grouped audio browser (Ctrl+4)" },
      { id: "radio", label: "Radio", ic: "radio", tip: "Radio stations, banks, and tracks (Ctrl+5)" },
      { id: "favorites", label: "Favorites", ic: "star", tip: "Saved favorites (Ctrl+6)" },
    ];

    const modeIndicator = document.createElement("span");
    modeIndicator.className = "cf-mode-indicator";
    modeIndicator.setAttribute("aria-hidden", "true");
    modes.appendChild(modeIndicator);
    modes.classList.add("has-indicator");

    function placeIndicator(modeId, instant) {
      const targetBtn = modes.querySelector(`[data-cf-mode="${modeId}"]`);
      if (!targetBtn || modes.offsetParent === null) return;
      const w = targetBtn.offsetWidth;
      if (w === 0) return;
      if (instant) modeIndicator.style.transition = "none";
      modeIndicator.style.width = `${w}px`;
      modeIndicator.style.transform = `translate3d(${targetBtn.offsetLeft}px, ${targetBtn.offsetTop}px, 0)`;
      modeIndicator.style.opacity = "1";
      if (instant) {
        void modeIndicator.offsetWidth;
        modeIndicator.style.transition = "";
      }
    }

    modeDefs.forEach((m) => {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "cf-mode-btn";
      btn.setAttribute("role", "tab");
      btn.setAttribute("data-cf-mode", m.id);
      btn.setAttribute("title", m.tip);
      btn.setAttribute("aria-selected", m.id === opts.activeMode ? "true" : "false");
      btn.innerHTML = `${icon(m.ic, "icon-glyph", 13)}<span>${m.label}</span>`;
      if (opts.onModeChange) {
        btn.addEventListener("click", () => opts.onModeChange(m.id));
      } else {
        btn.addEventListener("click", () => {
          const anchor = document.getElementById(m.id);
          if (anchor) anchor.scrollIntoView({ behavior: "smooth", block: "start" });
        });
      }
      modes.appendChild(btn);
    });
    strip.appendChild(modes);

    let currentModeId = opts.activeMode;
    window.addEventListener("resize", () => placeIndicator(currentModeId, true), { passive: true });
    window.requestAnimationFrame(() => placeIndicator(currentModeId, true));
    if (document.fonts && document.fonts.ready) {
      document.fonts.ready.then(() => placeIndicator(currentModeId, true));
    }

    // Explorer Toolbar (visible only when in Explorer mode)
    const expBar = document.createElement("div");
    expBar.className = "cf-explorer-bar";
    expBar.setAttribute("data-cf-exp-bar", "");
    expBar.hidden = opts.activeMode !== "explorer";
    expBar.innerHTML = `
      <button type="button" class="cf-tool-btn" data-cf-back title="Back (Alt+Left)" aria-label="Back">${icon("arrowLeft")}</button>
      <button type="button" class="cf-tool-btn" data-cf-fwd title="Forward (Alt+Right)" aria-label="Forward">${icon("arrowRight")}</button>
      <button type="button" class="cf-tool-btn" data-cf-up title="Up (Alt+Up)" aria-label="Up">${icon("arrowUp")}</button>
      <button type="button" class="cf-tool-btn" data-cf-refresh title="Refresh (F5)" aria-label="Refresh">${icon("refresh")}</button>
      <input type="text" class="cf-input" style="flex:1; min-width:110px;" readonly value="Categories" data-cf-location aria-label="Current location">
      <span class="cf-subtle" aria-hidden="true">${icon("search")}</span>
      <input type="search" class="cf-input" style="width:185px;" placeholder="Filter folder, Enter = search all" data-cf-search aria-label="Filter folder">
      <button type="button" class="cf-compact-btn" data-cf-search-all title="Search every indexed file by name">Search All</button>
    `;
    strip.appendChild(expBar);

    const spacer = document.createElement("div");
    spacer.className = "cf-spacer";
    spacer.setAttribute("data-cf-nonexp-spacer", "");
    spacer.hidden = opts.activeMode === "explorer";
    strip.appendChild(spacer);

    // Theme button on far right (exact MainWindow.axaml line 181)
    const themeBtn = document.createElement("button");
    themeBtn.type = "button";
    themeBtn.className = "cf-tool-btn";
    themeBtn.setAttribute("data-theme-toggle", "");
    themeBtn.setAttribute("aria-label", "Switch theme");
    themeBtn.innerHTML = `
      <svg class="icon" data-icon-sun width="14" height="14" viewBox="0 0 24 24" aria-hidden="true">${SVG_PATHS.sun}</svg>
      <svg class="icon" data-icon-moon width="14" height="14" viewBox="0 0 24 24" aria-hidden="true" style="display:none">${SVG_PATHS.moon}</svg>
    `;
    if (window.CrabTheme && typeof window.CrabTheme.bind === "function") {
      window.CrabTheme.bind(themeBtn);
    }
    strip.appendChild(themeBtn);

    return {
      el: strip,
      setMode(modeId) {
        currentModeId = modeId;
        modes.querySelectorAll("[data-cf-mode]").forEach((b) => {
          b.setAttribute("aria-selected", b.getAttribute("data-cf-mode") === modeId ? "true" : "false");
        });
        expBar.hidden = modeId !== "explorer";
        spacer.hidden = modeId === "explorer";
        placeIndicator(modeId, false);
      },
      expBar,
    };
  }

  // ---- Shared 1:1 AudioPreviewPane (MainWindow.axaml lines 1078-1215) ----
  function createAudioPreviewPane(opts = {}) {
    const pane = document.createElement("div");
    pane.className = "cf-pane cf-pane-bl";

    let current = opts.initial || AUDIO_ROWS[0];
    let trackIdx = 0;
    let progress = 0.28;
    let playing = false;
    let muted = false;
    let volume = 80;
    let raf = 0;
    let lastTs = 0;
    let bins = buildBins(current.seed || 1);

    pane.innerHTML = `
      <div class="cf-focus-bar" style="opacity:0.45;"></div>
      <div class="cf-bar" style="justify-content:space-between;">
        <span style="font-weight:600; overflow:hidden; text-overflow:ellipsis; white-space:nowrap;" data-ap-title>${esc(current.name)}</span>
        <div style="display:flex; align-items:center; gap:2px;">
          <button type="button" class="cf-tool-btn" data-ap-fav title="Favorite" aria-label="Favorite"><span class="cf-star">${icon("starFill", "", 13)}</span></button>
          <button type="button" class="cf-tool-btn" data-ap-export title="Export selected track as WAV" aria-label="Export WAV">${icon("save")}</button>
          <button type="button" class="cf-tool-btn" data-ap-close title="Close preview" aria-label="Close preview">${icon("x")}</button>
        </div>
      </div>
      <div class="cf-audio-pane-body">
        <canvas class="cf-waveform-box" data-ap-wave role="img" aria-label="Interactive AWC peak and RMS waveform. Click or drag to seek."></canvas>
        <div class="cf-seek-row">
          <span class="cf-subtle" style="text-align:center;">${icon("music")}</span>
          <div class="cf-seekbar" data-ap-seek role="slider" aria-label="Audio playback position" aria-valuemin="0" aria-valuemax="100" aria-valuenow="28" tabindex="0">
            <div class="cf-seek-track">
              <div class="cf-seek-fill" data-ap-fill style="width:28%;"></div>
              <div class="cf-seek-thumb" data-ap-thumb style="left:28%;"></div>
            </div>
          </div>
          <span class="cf-mono cf-subtle" style="text-align:right;" data-ap-time>00:08 / 00:32</span>
        </div>
        <div style="display:flex; align-items:center; gap:4px;">
          <button type="button" class="cf-compact-btn" data-ap-play>${icon("play")}<span>Play</span></button>
          <button type="button" class="cf-compact-btn" data-ap-pause disabled>${icon("pause")}<span>Pause</span></button>
          <button type="button" class="cf-compact-btn" data-ap-stop>${icon("square")}<span>Stop</span></button>
        </div>
        <div style="display:flex; align-items:center; gap:12px;">
          <label class="cf-check"><input type="checkbox" checked><span>Auto-Start</span></label>
          <label class="cf-check"><input type="checkbox"><span>Auto-Play</span></label>
        </div>
        <div class="cf-vol-row">
          <button type="button" class="cf-tool-btn" data-ap-mute title="Mute / Unmute" aria-label="Mute or unmute" style="padding:0;">${icon("vol2")}</button>
          <input type="range" class="range-slider" min="0" max="100" value="80" data-ap-vol aria-label="Volume">
          <span class="cf-mono cf-subtle" style="text-align:right;" data-ap-vol-txt>80%</span>
        </div>
      </div>
      <ul class="cf-track-list" data-ap-tracks></ul>
      <div class="cf-statusbar">
        <span class="cf-subtle" data-ap-info></span>
      </div>
    `;

    const titleEl = pane.querySelector("[data-ap-title]");
    const waveCanvas = pane.querySelector("[data-ap-wave]");
    const seekEl = pane.querySelector("[data-ap-seek]");
    const fillEl = pane.querySelector("[data-ap-fill]");
    const thumbEl = pane.querySelector("[data-ap-thumb]");
    const timeEl = pane.querySelector("[data-ap-time]");
    const playBtn = pane.querySelector("[data-ap-play]");
    const pauseBtn = pane.querySelector("[data-ap-pause]");
    const stopBtn = pane.querySelector("[data-ap-stop]");
    const muteBtn = pane.querySelector("[data-ap-mute]");
    const volSlider = pane.querySelector("[data-ap-vol]");
    const volTxt = pane.querySelector("[data-ap-vol-txt]");
    const tracksUl = pane.querySelector("[data-ap-tracks]");
    const infoEl = pane.querySelector("[data-ap-info]");
    const closeBtn = pane.querySelector("[data-ap-close]");
    const favBtn = pane.querySelector("[data-ap-fav]");
    const exportBtn = pane.querySelector("[data-ap-export]");

    function activeTrack() {
      const list = current.trackList || [{ name: "Track 00", ch: 2, rate: "48 kHz", sec: current.durationSec || 32 }];
      return list[trackIdx] || list[0];
    }

    function updateVisuals() {
      const tr = activeTrack();
      const dur = tr.sec || 32;
      const pct = Math.max(0, Math.min(100, progress * 100));
      fillEl.style.width = `${pct}%`;
      thumbEl.style.left = `${pct}%`;
      seekEl.setAttribute("aria-valuenow", String(Math.round(pct)));
      timeEl.textContent = `${fmtClock(progress * dur)} / ${fmtClock(dur)}`;
      pauseBtn.disabled = !playing;
      stopBtn.disabled = !playing && progress <= 0.005;
      const gain = muted ? 0.12 : volume / 100;
      renderWaveformExact(waveCanvas, bins, progress, gain);
    }

    function renderTracks() {
      const list = current.trackList || [{ name: "Track 00", ch: 2, rate: "48 kHz", sec: current.durationSec || 32 }];
      tracksUl.innerHTML = "";
      list.forEach((tr, idx) => {
        const li = document.createElement("li");
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "cf-track-row" + (idx === trackIdx ? " is-selected" : "");
        btn.innerHTML = `${icon("music", "icon-file", 12)}<span>${esc(tr.name)}    ${tr.ch} ch    ${esc(tr.rate)}    ${tr.sec.toFixed(1)} s</span>`;
        btn.addEventListener("click", () => {
          trackIdx = idx;
          bins = buildBins((current.seed || 1) + idx * 3);
          progress = 0.22;
          renderTracks();
          updateVisuals();
        });
        li.appendChild(btn);
        tracksUl.appendChild(li);
      });
      infoEl.textContent = `${list.length} track${list.length === 1 ? "" : "s"}  ·  ${list[0].rate}`;
    }

    function tick(ts) {
      raf = 0;
      if (!playing) return;
      const dt = Math.min(0.05, (ts - lastTs) / 1000);
      lastTs = ts;
      const dur = activeTrack().sec || 32;
      progress = (progress + dt / Math.max(4, Math.min(dur, 18))) % 1;
      updateVisuals();
      raf = requestAnimationFrame(tick);
    }

    function stopPlay(resetPos) {
      playing = false;
      if (raf) { cancelAnimationFrame(raf); raf = 0; }
      if (resetPos) progress = 0;
      updateVisuals();
    }

    playBtn.addEventListener("click", () => {
      if (playing) return;
      playing = true;
      updateVisuals();
      if (!mqlReduced.matches) {
        lastTs = performance.now();
        raf = requestAnimationFrame(tick);
      }
    });
    pauseBtn.addEventListener("click", () => stopPlay(false));
    stopBtn.addEventListener("click", () => stopPlay(true));

    muteBtn.addEventListener("click", () => {
      muted = !muted;
      muteBtn.innerHTML = icon(muted ? "volX" : "vol2");
      updateVisuals();
    });

    volSlider.addEventListener("input", () => {
      volume = Number(volSlider.value);
      volTxt.textContent = `${volume}%`;
      if (muted && volume > 0) {
        muted = false;
        muteBtn.innerHTML = icon("vol2");
      }
      updateVisuals();
    });

    let favOn = Boolean(current.fav);
    favBtn.addEventListener("click", () => {
      favOn = !favOn;
      favBtn.innerHTML = `<span class="cf-star cf-star-pop">${icon(favOn ? "starFill" : "star", "", 13)}</span>`;
      if (opts.onStatus) opts.onStatus(favOn ? `Starred ${current.name}` : `Unstarred ${current.name}`);
    });

    exportBtn.addEventListener("click", () => {
      if (opts.onStatus) opts.onStatus(`Export target: ${current.name.replace(/\.awc$/i, "")}.wav`);
    });

    if (closeBtn) {
      closeBtn.addEventListener("click", () => {
        stopPlay(false);
        if (opts.onClose) opts.onClose();
      });
    }

    function bindScrub(targetEl) {
      let dragging = false;
      const apply = (clientX) => {
        const r = targetEl.getBoundingClientRect();
        progress = Math.max(0, Math.min(1, (clientX - r.left) / Math.max(1, r.width)));
        updateVisuals();
      };
      targetEl.addEventListener("pointerdown", (e) => {
        dragging = true;
        targetEl.setPointerCapture(e.pointerId);
        apply(e.clientX);
      });
      targetEl.addEventListener("pointermove", (e) => {
        if (dragging) apply(e.clientX);
      });
      const stop = () => { dragging = false; };
      targetEl.addEventListener("pointerup", stop);
      targetEl.addEventListener("pointercancel", stop);
    }
    bindScrub(waveCanvas);
    bindScrub(seekEl);

    if ("ResizeObserver" in window) {
      new ResizeObserver(updateVisuals).observe(waveCanvas);
    }
    managedRedraws.push(updateVisuals);

    renderTracks();
    updateVisuals();

    return {
      el: pane,
      load(item) {
        current = item;
        trackIdx = 0;
        bins = buildBins(item.seed || 1);
        progress = 0.26;
        titleEl.textContent = item.name;
        favOn = Boolean(item.fav);
        favBtn.innerHTML = `<span class="cf-star">${icon(favOn ? "starFill" : "star", "", 13)}</span>`;
        renderTracks();
        updateVisuals();
      },
      redraw: updateVisuals,
    };
  }

  // ---- 1:1 ViewerWindow (Model / Image / Video / Shader, ViewerWindow.axaml) ----
  function createViewerWindow(opts) {
    const win = document.createElement("div");
    win.className = opts.embedded ? "cf-pane cf-pane-bl" : "cf-window";

    const mode = opts.mode || "model";
    const models = ["prop_bench_01", "prop_lantern_02", "block_grid_01", "rig_mannequin_01"];
    let modelIdx = Math.max(0, models.indexOf(opts.mesh || "prop_bench_01"));
    let meshPanelOpen = opts.meshPanelOpen !== false;
    let texturedOnly = false;
    const texSlots = ["Default", "Slot 1", "Slot 2"];

    let texIdx = 0;
    let texChannels = { r: true, g: true, b: true, a: true };
    let texZoom = 1;

    let videoIdx = 0;
    const videoClips = [
      { name: "clip_intro_01.bk2", dur: 32, info: "clip_intro_01.bk2  ·  1920x1080  ·  30.00 fps  ·  Bink 2" },
      { name: "clip_demo_02.bk2", dur: 24, info: "clip_demo_02.bk2  ·  1920x1080  ·  30.00 fps  ·  Bink 2" },
    ];
    let videoPlaying = false;
    let videoProg = 0.25;
    let videoMuted = false;
    let videoVol = 80;
    let videoRaf = 0;
    let videoLastTs = 0;

    let shaderIdx = 0;
    let showHlsl = false;

    const titleText =
      mode === "model" ? `${models[modelIdx]} - CrabForge`
        : mode === "image" ? `${DICT_TEXTURES[texIdx].name} - CrabForge`
        : mode === "video" ? `${videoClips[videoIdx].name} - CrabForge`
        : "pipeline_01.ps09 - CrabForge";

    // Title bar
    const titlebar = document.createElement("div");
    titlebar.className = "cf-titlebar";
    titlebar.innerHTML = `
      <div class="cf-titlebar-left">
        <img src="assets/crabforge-logo.png" width="14" height="14" alt="" aria-hidden="true">
        <span class="cf-titlebar-title" data-vw-title>${esc(titleText)}</span>
      </div>
      ${opts.onClose ? `<button type="button" class="cf-tool-btn" data-vw-close title="Close viewer" aria-label="Close viewer" style="height:22px; min-width:22px; padding:0 4px;">${icon("x", "", 12)}</button>` : `<span class="cf-subtle">ViewerWindow</span>`}
    `;
    win.appendChild(titlebar);
    if (opts.onClose) {
      titlebar.querySelector("[data-vw-close]").addEventListener("click", opts.onClose);
    }

    // Toolbar (ViewerWindow.axaml lines 15-118)
    const toolbar = document.createElement("div");
    toolbar.className = "cf-bar cf-bar-tight";
    const canNav = mode !== "shader";
    const navCount = mode === "model" ? models.length : mode === "image" ? DICT_TEXTURES.length : videoClips.length;

    let rightControls = "";
    if (mode === "model") {
      rightControls = `
        <button type="button" class="cf-tool-btn" data-vw-reset title="Reset camera to default (double-click)">${icon("rotateCcw")}<span>Reset View</span></button>
        <label class="cf-check" title="Keep current camera rotation and zoom when switching 3D assets"><input type="checkbox" data-vw-lock><span>Lock Camera</span></label>
        <label class="cf-check" title="Toggle wireframe mesh view"><input type="checkbox" data-vw-wire><span>Wireframe</span></label>
        <button type="button" class="cf-pill-btn" data-vw-meshes aria-pressed="${meshPanelOpen ? "true" : "false"}" title="Filter sub-meshes and cycle texture slots">Meshes (4)</button>
      `;
    } else if (mode === "image") {
      rightControls = `
        <button type="button" class="cf-tool-btn" data-vw-fit title="Reset zoom (double-click)">${icon("maximize")}<span data-vw-zoom-txt>Fit</span></button>
        <div style="display:flex; align-items:center; gap:2px; margin-left:4px;">
          <button type="button" class="cf-pill-btn cf-pill-sq" data-vw-ch="r" aria-pressed="true" title="Toggle Red Channel">R</button>
          <button type="button" class="cf-pill-btn cf-pill-sq" data-vw-ch="g" aria-pressed="true" title="Toggle Green Channel">G</button>
          <button type="button" class="cf-pill-btn cf-pill-sq" data-vw-ch="b" aria-pressed="true" title="Toggle Blue Channel">B</button>
          <button type="button" class="cf-pill-btn cf-pill-sq" data-vw-ch="a" aria-pressed="true" title="Toggle Alpha Channel">A</button>
          <button type="button" class="cf-compact-btn" data-vw-ch-reset disabled style="margin-left:4px;" title="Reset all RGBA channels">Reset</button>
        </div>
      `;
    } else if (mode === "video") {
      rightControls = `
        <button type="button" class="cf-tool-btn" data-vw-vplay>${icon("play")}<span>Play</span></button>
        <button type="button" class="cf-tool-btn" data-vw-vpause disabled>${icon("pause")}<span>Pause</span></button>
        <button type="button" class="cf-tool-btn" data-vw-vstop>${icon("square")}<span>Stop</span></button>
        <span class="cf-mono cf-subtle" data-vw-vtime style="margin-left:4px;">00:08 / 00:32</span>
        <button type="button" class="cf-tool-btn" data-vw-vmute title="Mute / Unmute (M)" aria-label="Mute or unmute" style="margin-left:4px;">${icon("vol2")}</button>
        <input type="range" class="range-slider" min="0" max="100" value="80" style="width:86px;" data-vw-vvol aria-label="Video volume">
        <span class="cf-mono cf-subtle" style="width:32px;" data-vw-vvol-txt>80%</span>
      `;
    } else if (mode === "shader") {
      rightControls = `
        <label class="cf-check" style="margin-left:4px;"><input type="checkbox" data-vw-hlsl><span>Pseudo-HLSL</span></label>
      `;
    }

    toolbar.innerHTML = `
      <div style="display:flex; align-items:center; gap:2px;">
        <button type="button" class="cf-tool-btn" data-vw-export title="Export (Ctrl+S)">${icon("save")}<span>Export...</span></button>
        <button type="button" class="cf-tool-btn" data-vw-fav title="Add or rename favorite"><span class="cf-star">${icon("starFill", "", 13)}</span></button>
        ${canNav ? `
          <button type="button" class="cf-tool-btn" data-vw-prev title="Previous file (Left / PageUp)" aria-label="Previous file">${icon("chevronLeft")}</button>
          <span class="cf-mono cf-subtle" data-vw-pos style="padding:0 3px;">${(mode === "model" ? modelIdx : 0) + 1} / ${navCount}</span>
          <button type="button" class="cf-tool-btn" data-vw-next title="Next file (Right / PageDown)" aria-label="Next file">${icon("chevronRight")}</button>
        ` : ""}
      </div>
      <div style="display:flex; align-items:center; gap:6px; flex-wrap:wrap; margin-left:4px;">
        ${rightControls}
      </div>
    `;
    win.appendChild(toolbar);

    const body = document.createElement("div");
    body.className = opts.embedded ? "cf-pane" : "cf-body cf-body-feat";
    if (opts.embedded) body.style.flex = "1";
    win.appendChild(body);

    const statusbar = document.createElement("div");
    statusbar.className = "cf-statusbar";
    statusbar.innerHTML = `
      <span data-vw-info></span>
      <span class="cf-subtle" data-vw-status>Ready</span>
    `;
    win.appendChild(statusbar);

    const titleEl = titlebar.querySelector("[data-vw-title]");
    const infoEl = statusbar.querySelector("[data-vw-info]");
    const statusEl = statusbar.querySelector("[data-vw-status]");
    const posEl = toolbar.querySelector("[data-vw-pos]");

    let favOn = true;
    toolbar.querySelector("[data-vw-fav]").addEventListener("click", (e) => {
      favOn = !favOn;
      e.currentTarget.innerHTML = `<span class="cf-star cf-star-pop">${icon(favOn ? "starFill" : "star", "", 13)}</span>`;
      statusEl.textContent = favOn ? "Saved to favorites" : "Removed from favorites";
    });
    toolbar.querySelector("[data-vw-export]").addEventListener("click", () => {
      const ext = mode === "model" ? ".glb" : mode === "image" ? ".png" : mode === "video" ? ".mp4 / .mov / .bk2" : ".txt";
      statusEl.textContent = `Export format: ${ext}`;
    });

    let vp = null;

    if (mode === "model") {
      const grid = document.createElement("div");
      grid.className = "cf-grid-viewer-meshes" + (meshPanelOpen ? "" : " is-meshes-closed");
      grid.innerHTML = `
        <div class="cf-mesh-panel" data-vw-mesh-drawer ${meshPanelOpen ? "" : "hidden"}>
          <div class="cf-mesh-head">
            <span style="font-weight:600;">Sub-Meshes</span>
            <div style="display:flex; gap:4px;">
              <button type="button" class="cf-compact-btn" data-vw-all>All</button>
              <button type="button" class="cf-compact-btn" data-vw-none>None</button>
            </div>
          </div>
          <label class="cf-check"><input type="checkbox" data-vw-texonly><span>Textured meshes only</span></label>
          <div class="cf-mesh-list" data-vw-mesh-list></div>
        </div>
        <div class="cf-viewport">
          <canvas tabindex="0" role="img" aria-label="Interactive WebGPU 3D model preview. Drag to rotate, wheel to zoom, double-click to reset."></canvas>
          <span class="cf-hud-hint">Left drag: rotate · Right drag: pan · Wheel: zoom · Double-click: reset</span>
        </div>
      `;
      body.appendChild(grid);

      const canvas = grid.querySelector("canvas");
      const drawer = grid.querySelector("[data-vw-mesh-drawer]");
      const meshList = grid.querySelector("[data-vw-mesh-list]");
      const meshesBtn = toolbar.querySelector("[data-vw-meshes]");
      const wireCb = toolbar.querySelector("[data-vw-wire]");
      const lockCb = toolbar.querySelector("[data-vw-lock]");

      vp = registerViewport(new window.CrabViewport(canvas, {
        mesh: models[modelIdx],
        mode: "shaded",
        onBackend(b) {
          statusEl.textContent = b === "webgpu" ? "GPU: WebGPU" : b === "webgl2" ? "GPU: WebGL2" : "Canvas 2D";
        },
      }));

      function rebuildMeshCards() {
        const meshId = models[modelIdx];
        const meshData = window.CRAB_MESHES && window.CRAB_MESHES[meshId];
        if (!meshData) return;
        const groups = meshData.groups || [];
        const tris = meshData.groupTris || [];
        meshesBtn.textContent = `Meshes (${groups.length})`;
        titleEl.textContent = `${meshId} - CrabForge`;
        infoEl.textContent = `${meshId}  ·  ${groups.length} meshes  ·  ${meshData.totalTris} triangles`;
        if (posEl) posEl.textContent = `${modelIdx + 1} / ${models.length}`;

        meshList.innerHTML = "";
        groups.forEach((g, i) => {
          const textured = i < 3;
          if (texturedOnly && !textured) return;
          let slotIdx = 0;
          const card = document.createElement("div");
          card.className = "cf-mesh-card";
          const shaderTag = `0x${(0x4a21b00c + i * 0x1111).toString(16).toUpperCase()}`;
          card.innerHTML = `
            <label class="cf-mesh-card-left" style="cursor:pointer;">
              <input type="checkbox" ${vp.groupMask[g.id] > 0.5 ? "checked" : ""} style="accent-color:var(--accent); margin:0;">
              <span class="cf-mesh-card-meta">
                <span class="cf-mesh-card-title">#${i + 1} · ${tris[g.id] || 0} tris</span>
                <span class="cf-mesh-card-sub">${esc(g.label)} · ${shaderTag} · ${textured ? "textured" : "untextured"}</span>
              </span>
            </label>
            <button type="button" class="cf-compact-btn" style="height:22px; font-size:11px;" title="Cycle texture slots for this sub-mesh">Default</button>
          `;
          const cb = card.querySelector("input");
          cb.addEventListener("change", () => vp.setGroupVisible(g.id, cb.checked));
          const slotBtn = card.querySelector("button");
          slotBtn.addEventListener("click", () => {
            slotIdx = (slotIdx + 1) % texSlots.length;
            slotBtn.textContent = texSlots[slotIdx];
            statusEl.textContent = `Sub-mesh #${i + 1}: ${texSlots[slotIdx]}`;
          });
          meshList.appendChild(card);
        });
      }

      meshesBtn.addEventListener("click", () => {
        meshPanelOpen = !meshPanelOpen;
        meshesBtn.setAttribute("aria-pressed", meshPanelOpen ? "true" : "false");
        drawer.hidden = !meshPanelOpen;
        grid.classList.toggle("is-meshes-closed", !meshPanelOpen);
        window.requestAnimationFrame(() => vp._resize());
      });

      wireCb.addEventListener("change", () => {
        vp.setMode(wireCb.checked ? "wireframe" : "shaded");
        statusEl.textContent = wireCb.checked ? "Wireframe enabled" : "Wireframe disabled";
      });

      lockCb.addEventListener("change", () => {
        vp.setLockCamera(lockCb.checked);
        statusEl.textContent = lockCb.checked ? "Camera locked across assets" : "Camera unlocked";
      });

      toolbar.querySelector("[data-vw-reset]").addEventListener("click", () => {
        vp.resetCamera();
        statusEl.textContent = "Reset 3D camera to default.";
      });

      grid.querySelector("[data-vw-all]").addEventListener("click", () => {
        texturedOnly = false;
        grid.querySelector("[data-vw-texonly]").checked = false;
        for (let i = 0; i < 4; i++) vp.setGroupVisible(i, true);
        rebuildMeshCards();
      });

      grid.querySelector("[data-vw-none]").addEventListener("click", () => {
        for (let i = 0; i < 4; i++) vp.setGroupVisible(i, false);
        rebuildMeshCards();
      });

      grid.querySelector("[data-vw-texonly]").addEventListener("change", (e) => {
        texturedOnly = e.target.checked;
        for (let i = 0; i < 4; i++) vp.setGroupVisible(i, texturedOnly ? i < 3 : true);
        rebuildMeshCards();
      });

      const stepModel = (delta) => {
        modelIdx = (modelIdx + delta + models.length) % models.length;
        vp.setMesh(models[modelIdx]);
        rebuildMeshCards();
      };
      toolbar.querySelector("[data-vw-prev]").addEventListener("click", () => stepModel(-1));
      toolbar.querySelector("[data-vw-next]").addEventListener("click", () => stepModel(1));

      rebuildMeshCards();

      return {
        el: win,
        setMesh(id) {
          const idx = models.indexOf(id);
          if (idx >= 0) modelIdx = idx;
          vp.setMesh(models[modelIdx]);
          vp._resize();
          rebuildMeshCards();
        },
        resize() {
          vp._resize();
        },
      };
    }

    if (mode === "image") {
      const showDict = opts.showDict !== false;
      const grid = document.createElement("div");
      grid.className = showDict ? "cf-grid-tex" : "cf-pane";
      if (!showDict) grid.style.flex = "1";
      grid.innerHTML = `
        ${showDict ? `<div class="cf-pane cf-pane-br cf-scroll" style="padding:4px;" data-vw-dict></div>` : ""}
        <div class="cf-tex-host" data-vw-texhost>
          <div class="cf-tex-frame">
            <canvas class="cf-tex-canvas" data-vw-texcanvas role="img" aria-label="Synthetic geometric calibration texture over transparency checkerboard"></canvas>
          </div>
          <span class="cf-hud-hint">Wheel: zoom · Drag: pan · Double-click: fit</span>
        </div>
      `;
      body.appendChild(grid);

      const canvas = grid.querySelector("[data-vw-texcanvas]");
      const host = grid.querySelector("[data-vw-texhost]");
      const dictEl = grid.querySelector("[data-vw-dict]");
      const zoomTxt = toolbar.querySelector("[data-vw-zoom-txt]");
      const resetChBtn = toolbar.querySelector("[data-vw-ch-reset]");

      function renderTex() {
        const dt = DICT_TEXTURES[texIdx];
        drawTextureRGBA(canvas, texChannels, dt.variant);
        canvas.style.transform = `scale(${texZoom})`;
        zoomTxt.textContent = Math.abs(texZoom - 1) < 0.01 ? "Fit" : `${Math.round(texZoom * 100)}%`;
        titleEl.textContent = `${dt.name} - CrabForge`;
        infoEl.textContent = `${dt.name}  ·  ${dt.w}x${dt.h}  ·  ${dt.fmt} (Gfx10 detiled)`;
        if (posEl) posEl.textContent = `${texIdx + 1} / ${DICT_TEXTURES.length}`;
        const hasFilter = !(texChannels.r && texChannels.g && texChannels.b && texChannels.a);
        resetChBtn.disabled = !hasFilter;
        toolbar.querySelectorAll("[data-vw-ch]").forEach((b) => {
          const ch = b.getAttribute("data-vw-ch");
          b.setAttribute("aria-pressed", texChannels[ch] ? "true" : "false");
        });
        if (dictEl) {
          dictEl.innerHTML = "";
          DICT_TEXTURES.forEach((d, i) => {
            const btn = document.createElement("button");
            btn.type = "button";
            btn.className = "cf-shader-row" + (i === texIdx ? " is-selected" : "");
            btn.textContent = `${d.name}    ${d.w}x${d.h}    ${d.fmt}`;
            btn.addEventListener("click", () => {
              texIdx = i;
              renderTex();
            });
            dictEl.appendChild(btn);
          });
        }
      }

      toolbar.querySelectorAll("[data-vw-ch]").forEach((btn) => {
        btn.addEventListener("click", () => {
          const ch = btn.getAttribute("data-vw-ch");
          texChannels[ch] = !texChannels[ch];
          renderTex();
        });
      });

      resetChBtn.addEventListener("click", () => {
        texChannels = { r: true, g: true, b: true, a: true };
        renderTex();
      });

      toolbar.querySelector("[data-vw-fit]").addEventListener("click", () => {
        texZoom = 1;
        renderTex();
      });

      host.addEventListener("dblclick", () => {
        texZoom = 1;
        renderTex();
      });

      host.addEventListener("wheel", (e) => {
        e.preventDefault();
        texZoom = Math.max(0.5, Math.min(2.5, Number((texZoom + (e.deltaY < 0 ? 0.2 : -0.2)).toFixed(2))));
        renderTex();
      }, { passive: false });

      const stepTex = (delta) => {
        texIdx = (texIdx + delta + DICT_TEXTURES.length) % DICT_TEXTURES.length;
        renderTex();
      };
      toolbar.querySelector("[data-vw-prev]").addEventListener("click", () => stepTex(-1));
      toolbar.querySelector("[data-vw-next]").addEventListener("click", () => stepTex(1));

      renderTex();
      return { el: win };
    }

    if (mode === "video") {
      const stage = document.createElement("div");
      stage.className = "cf-video-stage";
      stage.innerHTML = `
        <canvas class="cf-video-canvas" data-vw-vcanvas role="img" aria-label="Synthetic Bink 2 calibration playback frame"></canvas>
        <div class="cf-video-bar">
          <div class="cf-seekbar" data-vw-vseek role="slider" aria-label="Video seek position" aria-valuemin="0" aria-valuemax="100" aria-valuenow="25" tabindex="0">
            <div class="cf-seek-track">
              <div class="cf-seek-fill" data-vw-vfill style="width:25%;"></div>
              <div class="cf-seek-thumb" data-vw-vthumb style="left:25%;"></div>
            </div>
          </div>
          <span class="cf-mono" style="color:rgba(255,255,255,0.88);" data-vw-vbartime>00:08 / 00:32</span>
        </div>
      `;
      body.appendChild(stage);

      const canvas = stage.querySelector("[data-vw-vcanvas]");
      const seekEl = stage.querySelector("[data-vw-vseek]");
      const fillEl = stage.querySelector("[data-vw-vfill]");
      const thumbEl = stage.querySelector("[data-vw-vthumb]");
      const barTime = stage.querySelector("[data-vw-vbartime]");
      const topTime = toolbar.querySelector("[data-vw-vtime]");
      const playBtn = toolbar.querySelector("[data-vw-vplay]");
      const pauseBtn = toolbar.querySelector("[data-vw-vpause]");
      const stopBtn = toolbar.querySelector("[data-vw-vstop]");
      const muteBtn = toolbar.querySelector("[data-vw-vmute]");
      const volSlider = toolbar.querySelector("[data-vw-vvol]");
      const volTxt = toolbar.querySelector("[data-vw-vvol-txt]");

      function renderVideo() {
        const clip = videoClips[videoIdx];
        const pct = Math.max(0, Math.min(100, videoProg * 100));
        fillEl.style.width = `${pct}%`;
        thumbEl.style.left = `${pct}%`;
        seekEl.setAttribute("aria-valuenow", String(Math.round(pct)));
        const tStr = `${fmtClock(videoProg * clip.dur)} / ${fmtClock(clip.dur)}`;
        barTime.textContent = tStr;
        topTime.textContent = tStr;
        titleEl.textContent = `${clip.name} - CrabForge`;
        infoEl.textContent = clip.info;
        statusEl.textContent = videoPlaying ? "Playing via local radvideo64.exe" : "Paused";
        pauseBtn.disabled = !videoPlaying;
        if (posEl) posEl.textContent = `${videoIdx + 1} / ${videoClips.length}`;
        drawVideoFrame(canvas, videoProg, videoPlaying, clip.name);
      }

      function tick(ts) {
        videoRaf = 0;
        if (!videoPlaying) return;
        const dt = Math.min(0.05, (ts - videoLastTs) / 1000);
        videoLastTs = ts;
        const dur = videoClips[videoIdx].dur;
        videoProg = (videoProg + dt / Math.max(8, dur * 0.5)) % 1;
        renderVideo();
        videoRaf = requestAnimationFrame(tick);
      }

      playBtn.addEventListener("click", () => {
        if (videoPlaying) return;
        videoPlaying = true;
        renderVideo();
        if (!mqlReduced.matches) {
          videoLastTs = performance.now();
          videoRaf = requestAnimationFrame(tick);
        }
      });
      pauseBtn.addEventListener("click", () => {
        videoPlaying = false;
        if (videoRaf) { cancelAnimationFrame(videoRaf); videoRaf = 0; }
        renderVideo();
      });
      stopBtn.addEventListener("click", () => {
        videoPlaying = false;
        if (videoRaf) { cancelAnimationFrame(videoRaf); videoRaf = 0; }
        videoProg = 0;
        renderVideo();
      });

      muteBtn.addEventListener("click", () => {
        videoMuted = !videoMuted;
        muteBtn.innerHTML = icon(videoMuted ? "volX" : "vol2");
        volTxt.textContent = videoMuted ? "0%" : `${videoVol}%`;
      });
      volSlider.addEventListener("input", () => {
        videoVol = Number(volSlider.value);
        videoMuted = false;
        muteBtn.innerHTML = icon("vol2");
        volTxt.textContent = `${videoVol}%`;
      });

      let dragging = false;
      const seekAt = (clientX) => {
        const r = seekEl.getBoundingClientRect();
        videoProg = Math.max(0, Math.min(1, (clientX - r.left) / Math.max(1, r.width)));
        renderVideo();
      };
      seekEl.addEventListener("pointerdown", (e) => {
        dragging = true;
        seekEl.setPointerCapture(e.pointerId);
        seekAt(e.clientX);
      });
      seekEl.addEventListener("pointermove", (e) => { if (dragging) seekAt(e.clientX); });
      const stopD = () => { dragging = false; };
      seekEl.addEventListener("pointerup", stopD);
      seekEl.addEventListener("pointercancel", stopD);

      const stepVid = (delta) => {
        videoIdx = (videoIdx + delta + videoClips.length) % videoClips.length;
        videoProg = 0.25;
        renderVideo();
      };
      toolbar.querySelector("[data-vw-prev]").addEventListener("click", () => stepVid(-1));
      toolbar.querySelector("[data-vw-next]").addEventListener("click", () => stepVid(1));

      if ("ResizeObserver" in window) new ResizeObserver(renderVideo).observe(canvas);
      managedRedraws.push(renderVideo);
      renderVideo();
      return { el: win, redraw: renderVideo };
    }

    // Shader mode (ViewerWindow.axaml lines 253-268)
    const grid = document.createElement("div");
    grid.className = "cf-grid-shader";
    grid.innerHTML = `
      <div class="cf-pane cf-pane-br">
        <div style="padding:4px; border-bottom:1px solid var(--border); background:var(--bg-chrome);">
          <input type="search" class="cf-input cf-full" placeholder="Filter: PS, CS, NGG, RT, hash" data-vw-shfilter aria-label="Filter shaders">
        </div>
        <div class="cf-scroll" style="padding:3px;" data-vw-shlist></div>
      </div>
      <div class="cf-pane">
        <pre class="cf-shader-pre" data-vw-shcode></pre>
      </div>
    `;
    body.appendChild(grid);

    const filterInput = grid.querySelector("[data-vw-shfilter]");
    const listEl = grid.querySelector("[data-vw-shlist]");
    const codeEl = grid.querySelector("[data-vw-shcode]");
    const hlslCb = toolbar.querySelector("[data-vw-hlsl]");

    function renderShaders() {
      const q = filterInput.value.trim().toLowerCase();
      const filtered = SHADER_ENTRIES.filter((s) => !q || s.display.toLowerCase().includes(q));
      if (shaderIdx >= filtered.length) shaderIdx = 0;
      listEl.innerHTML = "";
      filtered.forEach((s, i) => {
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "cf-shader-row" + (i === shaderIdx ? " is-selected" : "");
        btn.textContent = s.display;
        btn.addEventListener("click", () => {
          shaderIdx = i;
          renderShaders();
        });
        listEl.appendChild(btn);
      });
      const active = filtered[shaderIdx];
      codeEl.textContent = active ? (showHlsl ? active.hlsl : active.isa) : "No matching shaders.";
      if (!mqlReduced.matches) {
        codeEl.classList.remove("cf-code-swap");
        void codeEl.offsetWidth;
        codeEl.classList.add("cf-code-swap");
      }
      infoEl.textContent = `Driver 23.12  ·  ${SHADER_ENTRIES.length} shaders  ·  2 graphics + 2 compute PSOs`;
      statusEl.textContent = showHlsl ? "Pseudo-HLSL" : "GFX10.3 ISA";
    }

    filterInput.addEventListener("input", renderShaders);
    hlslCb.addEventListener("change", () => {
      showHlsl = hlslCb.checked;
      renderShaders();
    });
    renderShaders();
    return { el: win };
  }

  // ---- 1:1 Explorer Page (MainWindow.axaml lines 806-1073) ----
  function createExplorerPage(opts) {
    const withRightViewer = Boolean(opts.withRightViewer);
    const root = document.createElement("div");
    root.className = withRightViewer ? "cf-grid-explorer-home" : "cf-grid-explorer-feat";

    let treeExpanded = { cat_root: true, files_root: true };
    let selectedNode = "cat_root";
    let treeFilter = "";
    let folderSearch = "";
    let extFilter = "all";
    let viewMode = "list";
    let tileSize = 118;
    let showAlpha = true;
    let showFind = false;
    let findQuery = "";
    let sortCol = "name";
    let sortDir = 1;
    let selectedId = opts.initialAsset || "prop_bench_01";
    let viewerClosed = false;

    const treePane = document.createElement("div");
    treePane.className = "cf-pane cf-pane-br";
    treePane.innerHTML = `
      <div style="padding:6px; background:var(--bg-chrome); border-bottom:1px solid var(--border); display:flex; flex-direction:column; gap:6px;">
        <div style="display:flex; gap:6px;">
          <button type="button" class="cf-compact-btn" style="flex:1;" data-ex-expand title="Expand all folders">${icon("chevronDown")}<span>Expand</span></button>
          <button type="button" class="cf-compact-btn" style="flex:1;" data-ex-collapse title="Collapse all folders">${icon("chevronUp")}<span>Collapse</span></button>
        </div>
        <input type="search" class="cf-input cf-full" placeholder="Filter files..." data-ex-treefilter aria-label="Filter tree files">
      </div>
      <div class="cf-scroll"><ul class="cf-tree" data-ex-tree></ul></div>
    `;
    root.appendChild(treePane);

    const listPane = document.createElement("div");
    listPane.className = "cf-pane";
    listPane.innerHTML = `
      <div class="cf-focus-bar"></div>
      <div class="cf-bar" style="justify-content:space-between;">
        <div style="display:flex; align-items:center; gap:4px; flex-wrap:wrap;">
          <button type="button" class="cf-pill-btn" data-ex-view="gallery" aria-pressed="false" title="Visual thumbnail gallery">${icon("grid")}<span>Gallery</span></button>
          <button type="button" class="cf-pill-btn" data-ex-view="list" aria-pressed="true" title="Detailed file list">${icon("list")}<span>List</span></button>
          <span class="cf-subtle" style="margin-left:6px;" data-ex-count>6 items</span>
          <button type="button" class="cf-compact-btn" style="margin-left:4px;" data-ex-findbtn title="Jump to matching files without hiding surrounding items">Find (Ctrl+G)</button>
        </div>
        <div style="display:flex; align-items:center; gap:8px;" data-ex-gal-opts hidden>
          <span class="cf-subtle">Size</span>
          <input type="range" class="range-slider" min="92" max="168" value="118" style="width:80px;" data-ex-tilesize aria-label="Thumbnail tile size">
          <label class="cf-check"><input type="checkbox" checked data-ex-alpha><span>Alpha</span></label>
        </div>
      </div>
      <div class="cf-bar" style="gap:4px;" data-ex-chips></div>
      <div class="cf-bar cf-bar-drop" data-ex-findbar hidden>
        <span class="cf-subtle">${icon("search")}</span>
        <input type="search" class="cf-input" style="width:210px;" placeholder="Jump to name, label or offset..." data-ex-findinput aria-label="Find in list">
        <span class="cf-mono cf-subtle" data-ex-findstat></span>
        <button type="button" class="cf-compact-btn" data-ex-findclose>Close</button>
      </div>
      <div class="cf-table-scroll" data-ex-listwrap>
        <table class="cf-table">
          <thead>
            <tr>
              <th scope="col" style="width:36px;"><span class="cf-th-label is-right cf-mono cf-subtle">#</span></th>
              <th scope="col"><button type="button" class="cf-th-btn" data-ex-sort="name">Name</button></th>
              <th scope="col" style="width:118px;"><button type="button" class="cf-th-btn" data-ex-sort="type">Type</button></th>
              <th scope="col" style="width:76px;"><button type="button" class="cf-th-btn is-right" data-ex-sort="size">Size</button></th>
              <th scope="col" style="width:118px;"><button type="button" class="cf-th-btn" data-ex-sort="archive">Location</button></th>
            </tr>
          </thead>
          <tbody data-ex-tbody></tbody>
        </table>
      </div>
      <div class="cf-scroll" data-ex-galwrap hidden>
        <div class="cf-gallery" data-ex-gallery></div>
      </div>
    `;
    root.appendChild(listPane);

    // Optional right Viewer / Preview slot (for Home workbench so WebGPU 3D model is live immediately!)
    let rightSlot = null;
    let activeModelViewer = null;
    if (withRightViewer) {
      rightSlot = document.createElement("div");
      rightSlot.className = "cf-pane";
      root.appendChild(rightSlot);
    }

    const treeUl = treePane.querySelector("[data-ex-tree]");
    const chipsBar = listPane.querySelector("[data-ex-chips]");
    const tbody = listPane.querySelector("[data-ex-tbody]");
    const listWrap = listPane.querySelector("[data-ex-listwrap]");
    const galWrap = listPane.querySelector("[data-ex-galwrap]");
    const galGrid = listPane.querySelector("[data-ex-gallery]");
    const galOpts = listPane.querySelector("[data-ex-gal-opts]");
    const countEl = listPane.querySelector("[data-ex-count]");
    const findBar = listPane.querySelector("[data-ex-findbar]");
    const findInput = listPane.querySelector("[data-ex-findinput]");
    const findStat = listPane.querySelector("[data-ex-findstat]");

    function mountRightViewer(item) {
      if (!rightSlot) return;
      viewerClosed = false;
      root.classList.remove("is-viewer-closed");
      rightSlot.hidden = false;
      rightSlot.innerHTML = "";
      if (!mqlReduced.matches) {
        rightSlot.classList.remove("cf-pane-enter");
        void rightSlot.offsetWidth;
        rightSlot.classList.add("cf-pane-enter");
      }
      activeModelViewer = null;

      const onClose = () => {
        viewerClosed = true;
        rightSlot.hidden = true;
        root.classList.add("is-viewer-closed");
        if (opts.onStatus) opts.onStatus("Closed viewer. Click any file row to open it.");
      };

      if (item.kind === "model") {
        const vw = createViewerWindow({
          mode: "model",
          mesh: item.mesh,
          embedded: true,
          meshPanelOpen: false,
          onClose,
        });
        activeModelViewer = vw;
        rightSlot.appendChild(vw.el);
      } else if (item.kind === "image") {
        const vw = createViewerWindow({
          mode: "image",
          embedded: true,
          showDict: false,
          onClose,
        });
        rightSlot.appendChild(vw.el);
      } else if (item.kind === "audio") {
        const ap = createAudioPreviewPane({
          initial: AUDIO_ROWS[0],
          onClose,
          onStatus: opts.onStatus,
        });
        rightSlot.appendChild(ap.el);
      } else if (item.kind === "video") {
        // MainWindow.axaml VideoPreviewPane -> clicking Play Video launches ViewerWindow Video!
        const vp = document.createElement("div");
        vp.className = "cf-pane cf-pane-bl";
        vp.innerHTML = `
          <div class="cf-bar" style="justify-content:space-between;">
            <span style="font-weight:600;">${esc(item.name)}</span>
            <button type="button" class="cf-tool-btn" data-vp-close aria-label="Close preview">${icon("x")}</button>
          </div>
          <div style="padding:10px; display:flex; flex-direction:column; gap:8px; flex:1;">
            <button type="button" class="cf-accent-btn cf-full" style="height:30px;" data-vp-play>${icon("play")}<span>Play Video</span></button>
            <span class="cf-subtle" style="text-align:center;">Double-click, Enter or Space to play</span>
            <pre class="cf-mono" style="margin:6px 0 0; line-height:1.7; color:var(--text-secondary); flex:1;">Container:  Bink 2 (.bk2)
Resolution: 1920 x 1080
Frame rate: 30.00 fps
Frames:     960 (00:32)
Archive:    video_01.rpf</pre>
            <div style="border-top:1px solid var(--border); padding-top:8px; display:flex; flex-direction:column; gap:6px;">
              <span class="cf-subtle">Decoder: radvideo64.exe</span>
              <button type="button" class="cf-compact-btn cf-full" data-vp-rad>Set radvideo64.exe...</button>
            </div>
          </div>
        `;
        vp.querySelector("[data-vp-close]").addEventListener("click", onClose);
        vp.querySelector("[data-vp-play]").addEventListener("click", () => {
          rightSlot.innerHTML = "";
          rightSlot.appendChild(createViewerWindow({ mode: "video", embedded: true, onClose }).el);
        });
        vp.querySelector("[data-vp-rad]").addEventListener("click", () => {
          if (opts.onStatus) opts.onStatus("Optional RAD Video Tools path is configured locally on desktop.");
        });
        rightSlot.appendChild(vp);
      } else if (item.kind === "shader") {
        const vw = createViewerWindow({
          mode: "shader",
          embedded: true,
          onClose,
        });
        rightSlot.appendChild(vw.el);
      }
    }

    function getNodeItems() {
      const node = TREE_NODES.find((n) => n.id === selectedNode) || TREE_NODES[0];
      let items = EXPLORER_ITEMS.slice();
      if (node.kind === "cat") items = items.filter((it) => it.cat === node.cat);
      else if (node.kind === "archive") items = items.filter((it) => it.archive === node.archive);
      return items;
    }

    function renderTree() {
      const q = treeFilter.trim().toLowerCase();
      treeUl.innerHTML = "";
      TREE_NODES.forEach((n) => {
        if (n.parent && !treeExpanded[n.parent] && !q) return;
        if (q && n.depth === 1 && !n.name.toLowerCase().includes(q)) return;
        const li = document.createElement("li");
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "cf-tree-row";
        btn.setAttribute("data-depth", String(n.depth));
        btn.setAttribute("aria-selected", n.id === selectedNode ? "true" : "false");
        const hasKids = n.depth === 0;
        const expanded = Boolean(treeExpanded[n.id]);
        btn.setAttribute("data-expanded", expanded ? "true" : "false");
        const chev = hasKids ? icon("chevronRight", "", 11) : "";
        btn.innerHTML = `
          <span class="cf-subtle cf-tree-chev" style="display:inline-flex; justify-content:center;">${chev}</span>
          ${icon(n.glyph, "icon-glyph", 13)}
          <span class="cf-tree-label">${esc(n.name)} (${n.count})</span>
          <span class="cf-mono cf-subtle">${esc(n.size)}</span>
        `;
        btn.addEventListener("click", () => {
          if (hasKids && selectedNode === n.id) {
            treeExpanded[n.id] = !treeExpanded[n.id];
          } else {
            selectedNode = n.id;
            if (hasKids) treeExpanded[n.id] = true;
            extFilter = "all";
            if (opts.onLocation) {
              opts.onLocation(n.parent ? `${n.parent === "cat_root" ? "Categories" : "Files"}\\${n.name}` : n.name);
            }
          }
          renderTree();
          renderRows();
        });
        li.appendChild(btn);
        treeUl.appendChild(li);
      });
    }

    function renderRows() {
      const base = getNodeItems();
      // Extension chips
      const extCounts = {};
      base.forEach((it) => { extCounts[it.ext] = (extCounts[it.ext] || 0) + 1; });
      const exts = Object.keys(extCounts);
      chipsBar.innerHTML = "";
      const allChip = document.createElement("button");
      allChip.type = "button";
      allChip.className = "cf-chip";
      allChip.setAttribute("aria-pressed", extFilter === "all" ? "true" : "false");
      allChip.textContent = `All (${base.length})`;
      allChip.addEventListener("click", () => { extFilter = "all"; renderRows(); });
      chipsBar.appendChild(allChip);
      exts.forEach((ex) => {
        const c = document.createElement("button");
        c.type = "button";
        c.className = "cf-chip";
        c.setAttribute("aria-pressed", extFilter === ex ? "true" : "false");
        c.textContent = `${ex} (${extCounts[ex]})`;
        c.addEventListener("click", () => { extFilter = ex; renderRows(); });
        chipsBar.appendChild(c);
      });

      const q = folderSearch.trim().toLowerCase();
      let rows = base.filter((it) => {
        if (extFilter !== "all" && it.ext !== extFilter) return false;
        if (q && !`${it.name} ${it.label} ${it.type} ${it.archive}`.toLowerCase().includes(q)) return false;
        return true;
      });

      rows.sort((a, b) => {
        if (sortCol === "size") return (a.sizeBytes - b.sizeBytes) * sortDir;
        const av = String(a[sortCol] || "").toLowerCase();
        const bv = String(b[sortCol] || "").toLowerCase();
        return av.localeCompare(bv) * sortDir;
      });

      countEl.textContent = `${rows.length} item${rows.length === 1 ? "" : "s"}`;
      if (opts.onCount) opts.onCount(`${rows.length} items`);

      // Details Table
      tbody.innerHTML = "";
      const fq = findQuery.trim().toLowerCase();
      let findHits = 0;
      rows.forEach((it, idx) => {
        const isHit = fq && `${it.name} ${it.label}`.toLowerCase().includes(fq);
        if (isHit) findHits++;
        const tr = document.createElement("tr");
        const tagCls = it.tag === "amber" ? " cf-tag-amber" : it.tag === "blue" ? " cf-tag-blue" : "";
        tr.className = (it.id === selectedId ? "is-selected" : "") + tagCls;
        const stripe = it.tag === "amber"
          ? '<span class="cf-tag-stripe" style="background:#E0B050;"></span>'
          : it.tag === "blue"
          ? '<span class="cf-tag-stripe" style="background:#3B82F6;"></span>'
          : "";
        const displayName = it.label ? `${it.label} [${it.name}]` : it.name;
        tr.innerHTML = `
          <td class="cf-col-num">${idx + 1}</td>
          <td class="cf-col-name"><span class="cf-name-cell">${stripe}${it.fav ? `<span class="cf-star">${icon("starFill", "", 11)}</span>` : ""}${icon(it.icon, "icon-file", 13)}<span class="cf-name-text">${esc(displayName)}</span></span></td>
          <td>${esc(it.type)}</td>
          <td class="cf-col-right">${esc(it.size)}</td>
          <td class="cf-mono">${esc(it.archive)}</td>
        `;
        tr.addEventListener("click", () => {
          selectedId = it.id;
          renderRows();
          if (withRightViewer) mountRightViewer(it);
          if (opts.onStatus) opts.onStatus(`Selected ${it.name} (${it.archive})`);
        });
        tbody.appendChild(tr);
      });
      if (fq) findStat.textContent = `${findHits} match${findHits === 1 ? "" : "es"}`;
      else findStat.textContent = "";

      // Gallery View
      galGrid.style.setProperty("--cf-tile-size", `${tileSize}px`);
      galGrid.innerHTML = "";
      rows.forEach((it) => {
        const card = document.createElement("button");
        card.type = "button";
        card.className = "cf-gallery-card" + (it.id === selectedId ? " is-selected" : "");
        const topBar = it.tag === "amber"
          ? '<div style="height:3px; background:#E0B050;"></div>'
          : it.tag === "blue"
          ? '<div style="height:3px; background:#3B82F6;"></div>'
          : "";
        card.innerHTML = `
          ${topBar}
          <div class="cf-gallery-thumb${showAlpha ? " has-alpha" : ""}">
            ${icon(it.icon, "icon-file", 24)}
          </div>
          <div class="cf-gallery-meta">
            <span class="cf-gallery-name">${esc(it.name)}</span>
            <span class="cf-gallery-sub"><span>${esc(it.type)}</span><span class="cf-mono">${esc(it.dims)}</span></span>
          </div>
        `;
        card.addEventListener("click", () => {
          selectedId = it.id;
          renderRows();
          if (withRightViewer) mountRightViewer(it);
          if (opts.onStatus) opts.onStatus(`Selected ${it.name}`);
        });
        galGrid.appendChild(card);
      });
    }

    treePane.querySelector("[data-ex-expand]").addEventListener("click", () => {
      treeExpanded = { cat_root: true, files_root: true };
      renderTree();
    });
    treePane.querySelector("[data-ex-collapse]").addEventListener("click", () => {
      treeExpanded = { cat_root: false, files_root: false };
      renderTree();
    });
    treePane.querySelector("[data-ex-treefilter]").addEventListener("input", (e) => {
      treeFilter = e.target.value;
      renderTree();
    });

    listPane.querySelectorAll("[data-ex-view]").forEach((btn) => {
      btn.addEventListener("click", () => {
        viewMode = btn.getAttribute("data-ex-view");
        listPane.querySelectorAll("[data-ex-view]").forEach((b) => {
          b.setAttribute("aria-pressed", b === btn ? "true" : "false");
        });
        listWrap.hidden = viewMode !== "list";
        galWrap.hidden = viewMode !== "gallery";
        galOpts.hidden = viewMode !== "gallery";
        const shownPane = viewMode === "list" ? listWrap : galWrap;
        if (!mqlReduced.matches) {
          shownPane.classList.remove("cf-view-enter");
          void shownPane.offsetWidth;
          shownPane.classList.add("cf-view-enter");
        }
      });
    });

    listPane.querySelector("[data-ex-tilesize]").addEventListener("input", (e) => {
      tileSize = Number(e.target.value);
      galGrid.style.setProperty("--cf-tile-size", `${tileSize}px`);
    });
    listPane.querySelector("[data-ex-alpha]").addEventListener("change", (e) => {
      showAlpha = e.target.checked;
      renderRows();
    });

    listPane.querySelector("[data-ex-findbtn]").addEventListener("click", () => {
      showFind = !showFind;
      findBar.hidden = !showFind;
      if (showFind) findInput.focus();
    });
    listPane.querySelector("[data-ex-findclose]").addEventListener("click", () => {
      showFind = false;
      findQuery = "";
      findInput.value = "";
      findBar.hidden = true;
      renderRows();
    });
    findInput.addEventListener("input", () => {
      findQuery = findInput.value;
      renderRows();
    });

    listPane.querySelectorAll("[data-ex-sort]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const col = btn.getAttribute("data-ex-sort");
        if (sortCol === col) sortDir = -sortDir;
        else { sortCol = col; sortDir = 1; }
        renderRows();
      });
    });

    renderTree();
    renderRows();
    if (withRightViewer) {
      const first = EXPLORER_ITEMS.find((i) => i.id === selectedId) || EXPLORER_ITEMS[0];
      mountRightViewer(first);
    }

    return {
      el: root,
      setSearch(q) {
        folderSearch = q;
        renderRows();
      },
      goUp() {
        selectedNode = "cat_root";
        extFilter = "all";
        if (opts.onLocation) opts.onLocation("Categories");
        renderTree();
        renderRows();
      },
      openAsset(id) {
        const found = EXPLORER_ITEMS.find((i) => i.id === id);
        if (!found) return;
        selectedNode = "cat_root";
        extFilter = "all";
        selectedId = found.id;
        renderTree();
        renderRows();
        if (withRightViewer) mountRightViewer(found);
      },
      resize() {
        if (activeModelViewer && !viewerClosed) activeModelViewer.resize();
      },
    };
  }

  // ---- 1:1 World Page (MainWindow.axaml lines 207-259) ----
  function createWorldPage(opts = {}) {
    const root = document.createElement("div");
    root.className = "cf-grid-side";

    let search = "";
    let filter = "All";
    let radius = "3000";
    let selectedPlace = WORLD_PLACES[0];
    let timeOfDay = "day";
    let showWater = true;

    root.innerHTML = `
      <div class="cf-pane cf-pane-br">
        <div class="cf-side-stack">
          <button type="button" class="cf-accent-btn cf-full" data-w-loadall title="Fly over the whole map; detail loads as you get closer">Load world</button>
          <input type="search" class="cf-input cf-full" placeholder="Search places (house, gas, interior...)" data-w-search aria-label="Search places">
          <div class="cf-side-row-2">
            <select class="cf-select" data-w-filter aria-label="Filter place kind">
              <option value="All">All</option>
              <option value="Interior">Interiors</option>
              <option value="Map">Map</option>
            </select>
            <select class="cf-select" data-w-radius aria-label="View distance in metres">
              <option value="700">700</option>
              <option value="1500">1500</option>
              <option value="3000" selected>3000</option>
              <option value="6000">6000</option>
              <option value="16000">16000</option>
            </select>
          </div>
          <div class="cf-side-row-load">
            <button type="button" class="cf-compact-btn cf-full" data-w-loadsel>Load selected</button>
            <button type="button" class="cf-compact-btn" disabled>Cancel</button>
          </div>
        </div>
        <div class="cf-scroll"><ul class="cf-list" data-w-list></ul></div>
        <div class="cf-side-footer" data-w-info>5 places</div>
      </div>
      <div class="cf-viewport">
        <canvas tabindex="0" role="img" aria-label="Interactive WebGPU 3D world LOD preview"></canvas>
        <div class="cf-hud-stats" data-w-stats>Initializing renderer...</div>
        <div class="cf-hud-bottom">
          <div class="cf-hud-title" data-w-sceneinfo>${esc(selectedPlace.info)}</div>
          <div class="cf-hud-sub">Left drag: look · Right drag: pan · Wheel: zoom · WASD/ZQSD: move · E/Space: up · C: down · Shift: faster · Ctrl: slower</div>
        </div>
      </div>
    `;

    const listUl = root.querySelector("[data-w-list]");
    const infoEl = root.querySelector("[data-w-info]");
    const statsEl = root.querySelector("[data-w-stats]");
    const sceneInfoEl = root.querySelector("[data-w-sceneinfo]");
    const canvas = root.querySelector("canvas");

    let vp = null;
    function ensureViewport() {
      if (vp) {
        vp._resize();
        return;
      }
      vp = registerViewport(new window.CrabViewport(canvas, {
        mesh: selectedPlace.mesh,
        mode: "shaded",
        timeOfDay,
        showWater,
        onBackend(b) {
          const label = b === "webgpu" ? "WebGPU" : b === "webgl2" ? "WebGL2" : "Canvas 2D";
          statsEl.textContent = `${label}  ·  ${radius} m radius  ·  ${timeOfDay}`;
        },
        onStats(s) {
          const label = s.backend === "webgpu" ? "WebGPU" : s.backend === "webgl2" ? "WebGL2" : "Canvas 2D";
          statsEl.textContent = `${s.frameMs.toFixed(1)} ms CPU    ${s.fps} fps    ${s.triangles} tris    ${label}`;
        },
      }));
    }

    function renderList() {
      const q = search.trim().toLowerCase();
      const items = WORLD_PLACES.filter((p) => {
        if (filter !== "All" && p.kind !== filter) return false;
        if (q && !`${p.name} ${p.kind}`.toLowerCase().includes(q)) return false;
        return true;
      });
      listUl.innerHTML = "";
      items.forEach((p) => {
        const li = document.createElement("li");
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "cf-list-row";
        btn.setAttribute("aria-selected", p.name === selectedPlace.name ? "true" : "false");
        btn.innerHTML = `${icon(p.glyph, "icon-glyph", 13)}<span class="cf-list-name">${esc(p.name)}</span><span class="cf-subtle">${esc(p.kind)}</span>`;
        btn.addEventListener("click", () => {
          selectedPlace = p;
          renderList();
          if (vp) vp.setMesh(p.mesh);
          sceneInfoEl.textContent = `${p.info}  ·  ${radius} m`;
          if (opts.onStatus) opts.onStatus(`World: loaded ${p.name}`);
        });
        li.appendChild(btn);
        listUl.appendChild(li);
      });
      infoEl.textContent = `${items.length} places`;
    }

    root.querySelector("[data-w-search]").addEventListener("input", (e) => {
      search = e.target.value;
      renderList();
    });
    root.querySelector("[data-w-filter]").addEventListener("change", (e) => {
      filter = e.target.value;
      renderList();
    });
    root.querySelector("[data-w-radius]").addEventListener("change", (e) => {
      radius = e.target.value;
      sceneInfoEl.textContent = `${selectedPlace.info}  ·  ${radius} m`;
    });
    root.querySelector("[data-w-loadall]").addEventListener("click", () => {
      selectedPlace = WORLD_PLACES[0];
      renderList();
      if (vp) {
        vp.setMesh("block_grid_01");
        vp.resetCamera();
      }
      sceneInfoEl.textContent = `Whole map streaming  ·  ${radius} m radius  ·  HD + LOD + SLOD`;
      if (opts.onStatus) opts.onStatus("World: streaming map blocks around camera");
    });
    root.querySelector("[data-w-loadsel]").addEventListener("click", () => {
      if (vp) {
        vp.setMesh(selectedPlace.mesh);
        vp.resetCamera();
      }
      sceneInfoEl.textContent = `${selectedPlace.info}  ·  ${radius} m`;
    });

    renderList();
    if (!opts.lazy) ensureViewport();

    return {
      el: root,
      activate: ensureViewport,
      setTimeOfDay(tod) {
        timeOfDay = tod;
        if (vp) vp.setTimeOfDay(tod);
        if (opts.onStatus) opts.onStatus(`World: Time of Day set to ${tod}`);
      },
      getTimeOfDay() { return timeOfDay; },
      toggleWater() {
        showWater = !showWater;
        if (vp) vp.setShowWater(showWater);
        if (opts.onStatus) opts.onStatus(showWater ? "World: water enabled" : "World: water hidden");
      },
      getShowWater() { return showWater; },
    };
  }

  // ---- 1:1 Peds Page (MainWindow.axaml lines 261-299) ----
  function createPedsPage(opts = {}) {
    const root = document.createElement("div");
    root.className = "cf-grid-side";

    let search = "";
    let filter = "All";
    let selectedPed = PED_ITEMS[0];

    root.innerHTML = `
      <div class="cf-pane cf-pane-br">
        <div class="cf-side-stack">
          <input type="search" class="cf-input cf-full" placeholder="Search characters by name..." data-p-search aria-label="Search characters">
          <select class="cf-select cf-full" data-p-filter aria-label="Filter people or animals">
            <option value="All">All</option>
            <option value="People">People</option>
            <option value="Animals">Animals</option>
          </select>
          <button type="button" class="cf-compact-btn cf-full" data-p-export>Export .glb</button>
        </div>
        <div class="cf-scroll"><ul class="cf-list" data-p-list></ul></div>
        <div class="cf-side-footer" data-p-info>4 characters</div>
      </div>
      <div class="cf-viewport">
        <canvas tabindex="0" role="img" aria-label="Interactive WebGPU 3D assembled character mannequin preview"></canvas>
        <div class="cf-hud-bottom">
          <div class="cf-hud-title" data-p-sceneinfo></div>
          <div class="cf-hud-sub">Left drag: rotate · Right drag: pan · Wheel: zoom · Double-click: reset</div>
        </div>
      </div>
    `;

    const listUl = root.querySelector("[data-p-list]");
    const infoEl = root.querySelector("[data-p-info]");
    const sceneInfoEl = root.querySelector("[data-p-sceneinfo]");
    const canvas = root.querySelector("canvas");

    let vp = null;
    function updateInfo() {
      const m = window.CRAB_MESHES && window.CRAB_MESHES.rig_mannequin_01;
      const verts = m ? m.totalVerts : 0;
      sceneInfoEl.textContent = `${selectedPed.name}    ${selectedPed.kind}    ${selectedPed.pieces} pieces    4 meshes    ${verts} vertices`;
    }

    function ensureViewport() {
      if (vp) {
        vp._resize();
        return;
      }
      vp = registerViewport(new window.CrabViewport(canvas, {
        mesh: "rig_mannequin_01",
        mode: "shaded",
      }));
      updateInfo();
    }

    function renderList() {
      const q = search.trim().toLowerCase();
      const items = PED_ITEMS.filter((p) => {
        if (filter !== "All" && p.filter !== filter) return false;
        if (q && !`${p.name} ${p.kind}`.toLowerCase().includes(q)) return false;
        return true;
      });
      listUl.innerHTML = "";
      items.forEach((p, idx) => {
        const li = document.createElement("li");
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "cf-list-row";
        btn.setAttribute("aria-selected", p.name === selectedPed.name ? "true" : "false");
        btn.innerHTML = `${icon("users", "icon-glyph", 13)}<span class="cf-list-name">${esc(p.name)}</span><span class="cf-subtle">${esc(p.kind)}</span>`;
        btn.addEventListener("click", () => {
          selectedPed = p;
          renderList();
          updateInfo();
          if (vp) {
            vp.setGroupVisible(3, idx % 2 === 0);
            vp.resetCamera();
          }
          if (opts.onStatus) opts.onStatus(`Peds: assembled ${p.name} (${p.pieces} pieces)`);
        });
        li.appendChild(btn);
        listUl.appendChild(li);
      });
      infoEl.textContent = `${items.length} characters`;
    }

    root.querySelector("[data-p-search]").addEventListener("input", (e) => {
      search = e.target.value;
      renderList();
    });
    root.querySelector("[data-p-filter]").addEventListener("change", (e) => {
      filter = e.target.value;
      renderList();
    });
    root.querySelector("[data-p-export]").addEventListener("click", () => {
      if (opts.onStatus) opts.onStatus(`Export target: ${selectedPed.name}.glb`);
    });

    renderList();
    updateInfo();
    if (!opts.lazy) ensureViewport();

    return { el: root, activate: ensureViewport };
  }

  // ---- 1:1 Audio Page (MainWindow.axaml lines 301-434 + AudioPreviewPane) ----
  function createAudioPage(opts = {}) {
    const root = document.createElement("div");
    root.className = "cf-grid-audio";

    let groupId = "all";
    let search = "";
    let sortBy = "offset";
    let onlyStreams = false;
    let onlyUntagged = false;
    let selectedId = AUDIO_ROWS[0].id;

    const left = document.createElement("div");
    left.className = "cf-pane cf-pane-br";
    left.innerHTML = `
      <div class="cf-bar" style="justify-content:space-between; padding:6px 8px;">
        <span style="font-weight:600;">Audio Groups</span>
        <button type="button" class="cf-compact-btn" data-a-rescan title="Re-inspect all AWC headers from disk">Rescan</button>
      </div>
      <div class="cf-scroll"><ul class="cf-list" data-a-groups></ul></div>
    `;
    root.appendChild(left);

    const mid = document.createElement("div");
    mid.className = "cf-pane";
    mid.innerHTML = `
      <div class="cf-focus-bar"></div>
      <div class="cf-bar">
        <input type="search" class="cf-input" style="flex:1; min-width:130px;" placeholder="Filter by name, custom label, archive, or offset (0x...)..." data-a-search aria-label="Filter audio">
        <select class="cf-select" style="width:140px;" data-a-sort aria-label="Sort audio entries">
          <option value="offset">Offset (Clusters)</option>
          <option value="duration">Longest Track</option>
          <option value="size">Size (Largest)</option>
          <option value="tracks">Tracks (Most)</option>
          <option value="name">Name</option>
        </select>
        <label class="cf-check"><input type="checkbox" data-a-streams><span>Streams only</span></label>
        <label class="cf-check"><input type="checkbox" data-a-untagged><span>Untagged only</span></label>
        <span class="cf-subtle" data-a-count>5 of 5</span>
      </div>
      <div class="cf-table-scroll">
        <table class="cf-table">
          <thead>
            <tr>
              <th scope="col"><span class="cf-th-label">Name</span></th>
              <th scope="col"><span class="cf-th-label">Group</span></th>
              <th scope="col"><span class="cf-th-label is-right">Tracks</span></th>
              <th scope="col"><span class="cf-th-label is-right">Length</span></th>
              <th scope="col"><span class="cf-th-label">Format</span></th>
              <th scope="col"><span class="cf-th-label is-right">Size</span></th>
              <th scope="col"><span class="cf-th-label">Archive</span></th>
            </tr>
          </thead>
          <tbody data-a-tbody></tbody>
        </table>
      </div>
    `;
    root.appendChild(mid);

    const preview = createAudioPreviewPane({
      initial: AUDIO_ROWS[0],
      onStatus: opts.onStatus,
      onClose() {
        preview.el.hidden = true;
        root.classList.add("is-preview-closed");
      },
    });
    root.appendChild(preview.el);

    const groupsUl = left.querySelector("[data-a-groups]");
    const tbody = mid.querySelector("[data-a-tbody]");
    const countEl = mid.querySelector("[data-a-count]");

    function renderGroups() {
      groupsUl.innerHTML = "";
      AUDIO_GROUPS.forEach((g) => {
        const cnt = g.id === "all" ? AUDIO_ROWS.length : AUDIO_ROWS.filter((r) => r.group === g.id).length;
        const li = document.createElement("li");
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "cf-list-row";
        btn.setAttribute("aria-selected", g.id === groupId ? "true" : "false");
        btn.setAttribute("title", g.desc);
        btn.innerHTML = `${icon(g.glyph, "icon-glyph", 13)}<span class="cf-list-name">${esc(g.name)}</span><span class="cf-mono cf-subtle">${cnt}</span>`;
        btn.addEventListener("click", () => {
          groupId = g.id;
          renderGroups();
          renderTable();
        });
        li.appendChild(btn);
        groupsUl.appendChild(li);
      });
    }

    function renderTable() {
      const q = search.trim().toLowerCase();
      let rows = AUDIO_ROWS.filter((r) => {
        if (groupId !== "all" && r.group !== groupId) return false;
        if (onlyStreams && !r.stream) return false;
        if (onlyUntagged && (r.fav || r.tag)) return false;
        if (q && !`${r.name} ${r.groupLabel} ${r.archive} ${r.format}`.toLowerCase().includes(q)) return false;
        return true;
      });
      if (sortBy === "duration") rows.sort((a, b) => b.durationSec - a.durationSec);
      else if (sortBy === "size") rows.sort((a, b) => b.sizeBytes - a.sizeBytes);
      else if (sortBy === "tracks") rows.sort((a, b) => b.tracks - a.tracks);
      else if (sortBy === "name") rows.sort((a, b) => a.name.localeCompare(b.name));

      countEl.textContent = `${rows.length} of ${AUDIO_ROWS.length}`;
      tbody.innerHTML = "";
      rows.forEach((r) => {
        const tr = document.createElement("tr");
        const tagCls = r.tag === "amber" ? " cf-tag-amber" : r.tag === "blue" ? " cf-tag-blue" : "";
        tr.className = (r.id === selectedId ? "is-selected" : "") + tagCls;
        const stripe = r.tag === "amber"
          ? '<span class="cf-tag-stripe" style="background:#E0B050;"></span>'
          : r.tag === "blue"
          ? '<span class="cf-tag-stripe" style="background:#3B82F6;"></span>'
          : "";
        tr.innerHTML = `
          <td class="cf-col-name"><span class="cf-name-cell">${stripe}${r.fav ? `<span class="cf-star">${icon("starFill", "", 11)}</span>` : ""}${icon("music", "icon-file", 13)}<span>${esc(r.name)}</span></span></td>
          <td>${esc(r.groupLabel)}</td>
          <td class="cf-col-right cf-mono">${r.tracks}</td>
          <td class="cf-col-right cf-mono">${esc(r.duration)}</td>
          <td class="cf-mono">${esc(r.format)}</td>
          <td class="cf-col-right">${esc(r.size)}</td>
          <td class="cf-mono">${esc(r.archive)}</td>
        `;
        tr.addEventListener("click", () => {
          selectedId = r.id;
          preview.el.hidden = false;
          root.classList.remove("is-preview-closed");
          preview.load(r);
          renderTable();
          if (opts.onStatus) opts.onStatus(`Audio: loaded ${r.name}`);
        });
        tbody.appendChild(tr);
      });
    }

    left.querySelector("[data-a-rescan]").addEventListener("click", () => {
      if (opts.onStatus) opts.onStatus("Audio: AWC headers up to date");
    });
    mid.querySelector("[data-a-search]").addEventListener("input", (e) => { search = e.target.value; renderTable(); });
    mid.querySelector("[data-a-sort]").addEventListener("change", (e) => { sortBy = e.target.value; renderTable(); });
    mid.querySelector("[data-a-streams]").addEventListener("change", (e) => { onlyStreams = e.target.checked; renderTable(); });
    mid.querySelector("[data-a-untagged]").addEventListener("change", (e) => { onlyUntagged = e.target.checked; renderTable(); });

    renderGroups();
    renderTable();
    return {
      el: root,
      activate() { window.requestAnimationFrame(() => preview.redraw()); },
    };
  }

  // ---- 1:1 Radio Page (MainWindow.axaml lines 436-746 + AudioPreviewPane) ----
  function createRadioPage(opts = {}) {
    const root = document.createElement("div");
    root.className = "cf-grid-radio";

    let rightMode = "playlist"; // "playlist" | "banks" | "songs"
    let bankGroup = "all"; // "all" | "Music" | "Mix" | "songs"
    let selectedStation = "station_01";
    let stationSearch = "";
    let stationKind = "All";
    let sortCol = "num";
    let sortDir = 1;
    let bankSearch = "";
    let onlyUntagged = false;
    let selectedBankId = RADIO_BANKS[0].id;
    let selectedTrackTitle = RADIO_TRACKS[0].title;

    const left = document.createElement("div");
    left.className = "cf-pane cf-pane-br";
    left.innerHTML = `
      <div class="cf-bar" style="justify-content:space-between; padding:6px 8px;">
        <span style="font-weight:600;">Radio Banks</span>
        <button type="button" class="cf-compact-btn" data-r-rescan title="Re-scan radio headers and songs">Rescan</button>
      </div>
      <ul class="cf-list" style="padding:3px 2px;" data-r-groups></ul>
      <div class="cf-hsplit"></div>
      <div style="padding:6px 8px; display:flex; flex-direction:column; gap:6px; flex:1; min-height:0;">
        <div style="display:flex; justify-content:space-between; align-items:center;">
          <span style="font-weight:600;">Stations</span>
          <span class="cf-subtle">${RADIO_STATIONS.length}</span>
        </div>
        <input type="search" class="cf-input cf-full" placeholder="Search stations..." data-r-stsearch aria-label="Search radio stations">
        <div class="cf-scroll"><ul class="cf-list" style="padding:0;" data-r-stations></ul></div>
        <button type="button" class="cf-compact-btn cf-full" data-r-rename>Rename Selected Bank</button>
      </div>
    `;
    root.appendChild(left);

    const mid = document.createElement("div");
    mid.className = "cf-pane";
    root.appendChild(mid);

    const preview = createAudioPreviewPane({
      initial: {
        name: "track_01",
        fav: false,
        seed: 1,
        trackList: [
          { name: "track_01 - artist_01", ch: 2, rate: "48 kHz", sec: 194.0 },
          { name: "track_02 - artist_02", ch: 2, rate: "48 kHz", sec: 168.0 },
          { name: "intro_clip_01 - host_01", ch: 2, rate: "48 kHz", sec: 18.0 },
          { name: "stinger_01 - station_01", ch: 2, rate: "48 kHz", sec: 6.0 },
        ],
      },
      onStatus: opts.onStatus,
      onClose() {
        preview.el.hidden = true;
        root.classList.add("is-preview-closed");
      },
    });
    root.appendChild(preview.el);

    const groupsUl = left.querySelector("[data-r-groups]");
    const stationsUl = left.querySelector("[data-r-stations]");

    function renderLeft() {
      const gDefs = [
        { id: "all", name: "All Banks", glyph: "music", cnt: RADIO_BANKS.length },
        { id: "Music", name: "Music Banks", glyph: "disc", cnt: RADIO_BANKS.filter((b) => b.kind === "Music").length },
        { id: "Mix", name: "Mixes", glyph: "layers", cnt: RADIO_BANKS.filter((b) => b.kind === "Mix").length },
        { id: "songs", name: "All Songs", glyph: "headphones", cnt: RADIO_TRACKS.filter((t) => t.kind === "Song").length },
      ];
      groupsUl.innerHTML = "";
      gDefs.forEach((g) => {
        const li = document.createElement("li");
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "cf-list-row";
        btn.setAttribute("aria-selected", rightMode !== "playlist" && bankGroup === g.id ? "true" : "false");
        btn.innerHTML = `${icon(g.glyph, "icon-glyph", 13)}<span class="cf-list-name">${esc(g.name)}</span><span class="cf-mono cf-subtle">${g.cnt}</span>`;
        btn.addEventListener("click", () => {
          bankGroup = g.id;
          rightMode = g.id === "songs" ? "songs" : "banks";
          renderLeft();
          renderMid();
        });
        li.appendChild(btn);
        groupsUl.appendChild(li);
      });

      const sq = stationSearch.trim().toLowerCase();
      stationsUl.innerHTML = "";
      RADIO_STATIONS.filter((s) => !sq || s.name.includes(sq)).forEach((s) => {
        const li = document.createElement("li");
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "cf-list-row cf-list-row-2col";
        btn.setAttribute("aria-selected", rightMode === "playlist" && selectedStation === s.id ? "true" : "false");
        btn.innerHTML = `<span class="cf-list-name">${esc(s.name)}</span><span class="cf-count-badge">${s.count}</span>`;
        btn.addEventListener("click", () => {
          selectedStation = s.id;
          rightMode = "playlist";
          renderLeft();
          renderMid();
        });
        li.appendChild(btn);
        stationsUl.appendChild(li);
      });
    }

    function renderMid() {
      mid.innerHTML = "";
      if (!mqlReduced.matches) {
        mid.classList.remove("cf-view-enter");
        void mid.offsetWidth;
        mid.classList.add("cf-view-enter");
      }
      if (rightMode === "playlist") {
        let tracks = RADIO_TRACKS.filter((t) => t.station === selectedStation);
        if (stationKind === "Songs Only") tracks = tracks.filter((t) => t.kind === "Song");
        else if (stationKind === "Chatter & Ads") tracks = tracks.filter((t) => t.kind !== "Song");

        tracks.sort((a, b) => {
          if (sortCol === "num") return (a.num - b.num) * sortDir;
          if (sortCol === "sec") return (a.sec - b.sec) * sortDir;
          return String(a[sortCol] || "").localeCompare(String(b[sortCol] || "")) * sortDir;
        });

        mid.innerHTML = `
          <div class="cf-focus-bar"></div>
          <div class="cf-bar" style="justify-content:space-between; padding:6px 8px;">
            <div style="display:flex; flex-direction:column;">
              <span style="font-weight:600;">${esc(selectedStation)}</span>
              <span class="cf-subtle">${tracks.length} playlist entries · click column headers to sort</span>
            </div>
            <select class="cf-select" style="width:136px;" data-r-kind aria-label="Filter station playlist">
              <option value="All" ${stationKind === "All" ? "selected" : ""}>All</option>
              <option value="Songs Only" ${stationKind === "Songs Only" ? "selected" : ""}>Songs Only</option>
              <option value="Chatter & Ads" ${stationKind === "Chatter & Ads" ? "selected" : ""}>Chatter & Ads</option>
            </select>
          </div>
          <div class="cf-table-scroll">
            <table class="cf-table">
              <thead>
                <tr>
                  <th scope="col" style="width:36px;"><button type="button" class="cf-th-btn" data-r-sort="num">#</button></th>
                  <th scope="col"><button type="button" class="cf-th-btn" data-r-sort="title">Title</button></th>
                  <th scope="col"><button type="button" class="cf-th-btn" data-r-sort="artist">Artist</button></th>
                  <th scope="col"><button type="button" class="cf-th-btn" data-r-sort="kind">Kind</button></th>
                  <th scope="col"><button type="button" class="cf-th-btn is-right" data-r-sort="sec">Duration</button></th>
                  <th scope="col"><button type="button" class="cf-th-btn is-right" data-r-sort="size">Size</button></th>
                  <th scope="col"><button type="button" class="cf-th-btn" data-r-sort="archive">Archive</button></th>
                </tr>
              </thead>
              <tbody data-r-ptbody></tbody>
            </table>
          </div>
        `;
        mid.querySelector("[data-r-kind]").addEventListener("change", (e) => {
          stationKind = e.target.value;
          renderMid();
        });
        mid.querySelectorAll("[data-r-sort]").forEach((btn) => {
          btn.addEventListener("click", () => {
            const c = btn.getAttribute("data-r-sort");
            if (sortCol === c) sortDir = -sortDir;
            else { sortCol = c; sortDir = 1; }
            renderMid();
          });
        });
        const tb = mid.querySelector("[data-r-ptbody]");
        tracks.forEach((t) => {
          const tr = document.createElement("tr");
          if (t.title === selectedTrackTitle) tr.className = "is-selected";
          tr.innerHTML = `
            <td class="cf-col-num">${t.num}</td>
            <td class="cf-col-name">${esc(t.title)}</td>
            <td>${esc(t.artist)}</td>
            <td>${esc(t.kind)}</td>
            <td class="cf-col-right cf-mono">${esc(t.dur)}</td>
            <td class="cf-col-right">${esc(t.size)}</td>
            <td class="cf-mono">${esc(t.archive)}</td>
          `;
          tr.addEventListener("click", () => {
            selectedTrackTitle = t.title;
            preview.el.hidden = false;
            root.classList.remove("is-preview-closed");
            preview.load({
              name: `${t.title} - ${t.artist}`,
              fav: false,
              seed: t.seed,
              trackList: tracks.map((x) => ({ name: `${x.title} - ${x.artist}`, ch: 2, rate: "48 kHz", sec: x.sec })),
            });
            renderMid();
          });
          tb.appendChild(tr);
        });
      } else if (rightMode === "banks") {
        let banks = RADIO_BANKS.filter((b) => {
          if (bankGroup !== "all" && b.kind !== bankGroup) return false;
          if (onlyUntagged && (b.fav || b.tag)) return false;
          if (bankSearch && !`${b.name} ${b.archive} ${b.type}`.toLowerCase().includes(bankSearch.toLowerCase())) return false;
          return true;
        });
        mid.innerHTML = `
          <div class="cf-focus-bar"></div>
          <div class="cf-bar">
            <input type="search" class="cf-input" style="flex:1; min-width:110px;" placeholder="Filter banks..." value="${esc(bankSearch)}" data-r-bsearch aria-label="Filter radio banks">
            <select class="cf-select" style="width:130px;" aria-label="Sort radio banks">
              <option>Size (Largest)</option>
              <option>Tracks (Most)</option>
              <option>Name</option>
              <option>Offset (Clusters)</option>
            </select>
            <label class="cf-check"><input type="checkbox" ${onlyUntagged ? "checked" : ""} data-r-untag><span>Untagged only</span></label>
            <button type="button" class="cf-accent-btn" data-r-export>Export WAVs...</button>
          </div>
          <div class="cf-table-scroll">
            <table class="cf-table">
              <thead>
                <tr>
                  <th scope="col"><span class="cf-th-label">Name</span></th>
                  <th scope="col"><span class="cf-th-label">Type</span></th>
                  <th scope="col"><span class="cf-th-label is-right">Tracks</span></th>
                  <th scope="col"><span class="cf-th-label is-right">Length</span></th>
                  <th scope="col"><span class="cf-th-label is-right">Size</span></th>
                  <th scope="col"><span class="cf-th-label">Archive</span></th>
                </tr>
              </thead>
              <tbody data-r-btbody></tbody>
            </table>
          </div>
        `;
        mid.querySelector("[data-r-bsearch]").addEventListener("input", (e) => { bankSearch = e.target.value; renderMid(); });
        mid.querySelector("[data-r-untag]").addEventListener("change", (e) => { onlyUntagged = e.target.checked; renderMid(); });
        mid.querySelector("[data-r-export]").addEventListener("click", () => {
          if (opts.onStatus) opts.onStatus("Radio: ordered WAV export ready for selected bank");
        });
        const tb = mid.querySelector("[data-r-btbody]");
        banks.forEach((b) => {
          const tr = document.createElement("tr");
          if (b.id === selectedBankId) tr.className = "is-selected";
          tr.innerHTML = `
            <td class="cf-col-name"><span class="cf-name-cell">${b.fav ? `<span class="cf-star">${icon("starFill", "", 11)}</span>` : ""}${icon("music", "icon-file", 13)}<span>${esc(b.name)}</span></span></td>
            <td>${esc(b.type)}</td>
            <td class="cf-col-right cf-mono">${b.tracks}</td>
            <td class="cf-col-right cf-mono">${esc(b.dur)}</td>
            <td class="cf-col-right">${esc(b.size)}</td>
            <td class="cf-mono">${esc(b.archive)}</td>
          `;
          tr.addEventListener("click", () => {
            selectedBankId = b.id;
            renderMid();
          });
          tb.appendChild(tr);
        });
      } else {
        const songs = RADIO_TRACKS.filter((t) => t.kind === "Song");
        mid.innerHTML = `
          <div class="cf-focus-bar"></div>
          <div class="cf-bar">
            <input type="search" class="cf-input" style="flex:1;" placeholder="Filter songs by name, artist, archive, or 0xHASH..." aria-label="Filter songs">
            <span class="cf-subtle">${songs.length} songs</span>
          </div>
          <div class="cf-table-scroll">
            <table class="cf-table">
              <thead>
                <tr>
                  <th scope="col"><span class="cf-th-label">Song</span></th>
                  <th scope="col"><span class="cf-th-label">Artist</span></th>
                  <th scope="col"><span class="cf-th-label is-right">Duration</span></th>
                  <th scope="col"><span class="cf-th-label is-right">Size</span></th>
                  <th scope="col"><span class="cf-th-label">Archive</span></th>
                </tr>
              </thead>
              <tbody>
                ${songs.map((s) => `
                  <tr>
                    <td class="cf-col-name"><span class="cf-name-cell">${icon("music", "icon-file", 13)}<span>${esc(s.title)}</span></span></td>
                    <td>${esc(s.artist)}</td>
                    <td class="cf-col-right cf-mono">${esc(s.dur)}</td>
                    <td class="cf-col-right">${esc(s.size)}</td>
                    <td class="cf-mono">${esc(s.archive)}</td>
                  </tr>
                `).join("")}
              </tbody>
            </table>
          </div>
        `;
      }
    }

    left.querySelector("[data-r-stsearch]").addEventListener("input", (e) => { stationSearch = e.target.value; renderLeft(); });
    left.querySelector("[data-r-rename]").addEventListener("click", () => {
      if (opts.onStatus) opts.onStatus(`Radio: bank linked to ${selectedStation}`);
    });
    left.querySelector("[data-r-rescan]").addEventListener("click", () => {
      if (opts.onStatus) opts.onStatus("Radio: banks and songs cache up to date");
    });

    renderLeft();
    renderMid();
    return {
      el: root,
      activate() { window.requestAnimationFrame(() => preview.redraw()); },
    };
  }

  // ---- 1:1 Favorites Page (MainWindow.axaml lines 748-804) ----
  function createFavoritesPage(opts = {}) {
    const root = document.createElement("div");
    root.className = "cf-pane";
    root.style.height = "100%";

    let favs = EXPLORER_ITEMS.filter((i) => i.fav).map((i) => ({
      id: i.id,
      name: i.label ? `${i.label} [${i.name}]` : i.name,
      type: i.type,
      cat: i.cat === "models" ? "Models" : i.cat === "textures" ? "Textures" : i.cat === "audio" ? "Audio" : i.cat === "video" ? "Video" : "Other",
      size: i.size,
      location: i.archive,
      icon: i.icon,
    }));
    let selectedId = favs[0] ? favs[0].id : null;
    let search = "";
    let filter = "All";

    root.innerHTML = `
      <div class="cf-bar">
        <input type="search" class="cf-input" style="flex:1; min-width:150px;" placeholder="Filter favorites by custom name, original name or type..." data-f-search aria-label="Filter favorites">
        <select class="cf-select" style="width:130px;" data-f-filter aria-label="Filter favorite type">
          <option value="All">All</option>
          <option value="Audio">Audio</option>
          <option value="Video">Video</option>
          <option value="Models">Models</option>
          <option value="Textures">Textures</option>
          <option value="Other">Other</option>
        </select>
        <button type="button" class="cf-tool-btn" data-f-open>Open</button>
        <button type="button" class="cf-tool-btn" data-f-rename>Rename...</button>
        <button type="button" class="cf-tool-btn" data-f-remove>Remove</button>
        <span class="cf-subtle" data-f-info></span>
      </div>
      <div class="cf-table-scroll">
        <table class="cf-table">
          <thead>
            <tr>
              <th scope="col"><span class="cf-th-label">Name</span></th>
              <th scope="col" style="width:170px;"><span class="cf-th-label">Type</span></th>
              <th scope="col" style="width:95px;"><span class="cf-th-label is-right">Size</span></th>
              <th scope="col" style="width:165px;"><span class="cf-th-label">Location</span></th>
            </tr>
          </thead>
          <tbody data-f-tbody></tbody>
        </table>
      </div>
    `;

    const tbody = root.querySelector("[data-f-tbody]");
    const infoEl = root.querySelector("[data-f-info]");

    function render() {
      const q = search.trim().toLowerCase();
      const rows = favs.filter((f) => {
        if (filter !== "All" && f.cat !== filter) return false;
        if (q && !`${f.name} ${f.type} ${f.location}`.toLowerCase().includes(q)) return false;
        return true;
      });
      infoEl.textContent = `${rows.length} of ${favs.length} favorites`;
      tbody.innerHTML = "";
      rows.forEach((f) => {
        const tr = document.createElement("tr");
        if (f.id === selectedId) tr.className = "is-selected";
        tr.innerHTML = `
          <td class="cf-col-name"><span class="cf-name-cell"><span class="cf-star">${icon("starFill", "", 12)}</span>${icon(f.icon, "icon-file", 13)}<span>${esc(f.name)}</span></span></td>
          <td>${esc(f.type)}</td>
          <td class="cf-col-right">${esc(f.size)}</td>
          <td class="cf-mono">${esc(f.location)}</td>
        `;
        tr.addEventListener("click", () => {
          selectedId = f.id;
          render();
          if (opts.onStatus) opts.onStatus(`Favorite: ${f.name}`);
        });
        tr.addEventListener("dblclick", () => {
          if (opts.onOpen) opts.onOpen(f.id);
        });
        tbody.appendChild(tr);
      });
    }

    root.querySelector("[data-f-search]").addEventListener("input", (e) => { search = e.target.value; render(); });
    root.querySelector("[data-f-filter]").addEventListener("change", (e) => { filter = e.target.value; render(); });
    root.querySelector("[data-f-open]").addEventListener("click", () => {
      if (selectedId && opts.onOpen) opts.onOpen(selectedId);
    });
    root.querySelector("[data-f-rename]").addEventListener("click", () => {
      if (opts.onStatus) opts.onStatus("Custom favorite labels are saved locally in favorites.json");
    });
    root.querySelector("[data-f-remove]").addEventListener("click", () => {
      if (!selectedId) return;
      favs = favs.filter((f) => f.id !== selectedId);
      selectedId = favs[0] ? favs[0].id : null;
      render();
      if (opts.onStatus) opts.onStatus("Removed item from favorites preview");
    });

    render();
    return { el: root };
  }

  // ---- Full Interactive Home MainWindow (all 6 modes live) ----
  function mountHomeApp(container) {
    container.innerHTML = "";
    container.className = "cf-window";

    let activeMode = "explorer";
    const statusText = document.createElement("span");
    statusText.textContent = "Ready. Click any mode tab or asset row to inspect.";
    const itemsText = document.createElement("span");
    itemsText.className = "cf-subtle";
    itemsText.textContent = "6 items";

    const setStatus = (msg) => { statusText.textContent = msg; };

    const body = document.createElement("div");
    body.className = "cf-body";

    const worldPage = createWorldPage({ lazy: true, onStatus: setStatus });
    const pedsPage = createPedsPage({ lazy: true, onStatus: setStatus });
    const audioPage = createAudioPage({ onStatus: setStatus });
    const radioPage = createRadioPage({ onStatus: setStatus });

    let modeStrip = null;
    const explorerPage = createExplorerPage({
      withRightViewer: true,
      initialAsset: "prop_bench_01",
      onStatus: setStatus,
      onCount: (t) => { if (activeMode === "explorer") itemsText.textContent = t; },
      onLocation: (loc) => {
        const locInput = modeStrip && modeStrip.expBar.querySelector("[data-cf-location]");
        if (locInput) locInput.value = loc;
      },
    });

    const favPage = createFavoritesPage({
      onStatus: setStatus,
      onOpen(id) {
        switchMode("explorer");
        explorerPage.openAsset(id);
        setStatus(`Opened ${id} from Favorites`);
      },
    });

    const menuBar = createMenuBar({
      onStatus: setStatus,
      getTimeOfDay: () => worldPage.getTimeOfDay(),
      onTimeOfDay: (t) => {
        worldPage.setTimeOfDay(t);
        if (activeMode !== "world") switchMode("world");
      },
      getShowWater: () => worldPage.getShowWater(),
      onToggleWater: () => {
        worldPage.toggleWater();
        if (activeMode !== "world") switchMode("world");
      },
    });

    const pages = {
      explorer: explorerPage.el,
      world: worldPage.el,
      peds: pedsPage.el,
      audio: audioPage.el,
      radio: radioPage.el,
      favorites: favPage.el,
    };

    function switchMode(mode) {
      activeMode = mode;
      modeStrip.setMode(mode);
      Object.keys(pages).forEach((k) => {
        pages[k].hidden = k !== mode;
      });
      if (!mqlReduced.matches && pages[mode]) {
        pages[mode].classList.remove("cf-view-enter");
        void pages[mode].offsetWidth;
        pages[mode].classList.add("cf-view-enter");
      }
      if (mode === "explorer") {
        itemsText.textContent = "6 items";
        window.requestAnimationFrame(() => explorerPage.resize());
      } else if (mode === "world") {
        itemsText.textContent = "5 places";
        window.requestAnimationFrame(() => worldPage.activate());
      } else if (mode === "peds") {
        itemsText.textContent = "4 characters";
        window.requestAnimationFrame(() => pedsPage.activate());
      } else if (mode === "audio") {
        itemsText.textContent = "5 audio banks";
        audioPage.activate();
      } else if (mode === "radio") {
        itemsText.textContent = "3 stations";
        radioPage.activate();
      } else if (mode === "favorites") {
        itemsText.textContent = "4 favorites";
      }
      setStatus(`Switched to ${mode.charAt(0).toUpperCase() + mode.slice(1)}`);
    }

    modeStrip = createModeStrip({ activeMode, onModeChange: switchMode });

    // Wire Explorer toolbar buttons
    const expSearch = modeStrip.expBar.querySelector("[data-cf-search]");
    expSearch.addEventListener("input", () => explorerPage.setSearch(expSearch.value));
    modeStrip.expBar.querySelector("[data-cf-up]").addEventListener("click", () => explorerPage.goUp());
    modeStrip.expBar.querySelector("[data-cf-refresh]").addEventListener("click", () => setStatus("Refreshed Explorer view."));
    modeStrip.expBar.querySelector("[data-cf-search-all]").addEventListener("click", () => {
      explorerPage.setSearch(expSearch.value);
      setStatus(expSearch.value ? `Searched all indexed entries for "${expSearch.value}"` : "Showing all indexed entries");
    });

    Object.keys(pages).forEach((k) => {
      pages[k].hidden = k !== activeMode;
      body.appendChild(pages[k]);
    });

    const statusBar = document.createElement("div");
    statusBar.className = "cf-statusbar";
    statusBar.appendChild(statusText);
    statusBar.appendChild(itemsText);

    container.appendChild(menuBar);
    container.appendChild(modeStrip.el);
    container.appendChild(body);
    container.appendChild(statusBar);

    if (window.CrabTheme && typeof window.CrabTheme.sync === "function") {
      window.CrabTheme.sync();
    }
  }

  // ---- Individual Feature Page 1:1 Windows (features.html) ----
  function mountFeatureWidget(container, kind) {
    container.innerHTML = "";

    // ViewerWindow widgets
    if (kind === "viewer-model") {
      const vw = createViewerWindow({ mode: "model", mesh: "prop_bench_01", meshPanelOpen: true });
      container.replaceWith(vw.el);
      return;
    }
    if (kind === "viewer-image") {
      const vw = createViewerWindow({ mode: "image", showDict: true });
      container.replaceWith(vw.el);
      return;
    }
    if (kind === "viewer-video") {
      const vw = createViewerWindow({ mode: "video" });
      container.replaceWith(vw.el);
      return;
    }
    if (kind === "viewer-shader") {
      const vw = createViewerWindow({ mode: "shader" });
      container.replaceWith(vw.el);
      return;
    }

    // MainWindow single-mode windows (exact 1:1 chrome + mode strip + status bar)
    container.className = "cf-window";
    const statusText = document.createElement("span");
    statusText.textContent = "Ready.";
    const itemsText = document.createElement("span");
    itemsText.className = "cf-subtle";
    const setStatus = (m) => { statusText.textContent = m; };

    let page = null;
    let menuOpts = { onStatus: setStatus };

    if (kind === "explorer") {
      itemsText.textContent = "6 items";
      page = createExplorerPage({ withRightViewer: false, onStatus: setStatus, onCount: (t) => { itemsText.textContent = t; } });
    } else if (kind === "world") {
      itemsText.textContent = "5 places";
      page = createWorldPage({ lazy: false, onStatus: setStatus });
      menuOpts = {
        onStatus: setStatus,
        getTimeOfDay: () => page.getTimeOfDay(),
        onTimeOfDay: (t) => page.setTimeOfDay(t),
        getShowWater: () => page.getShowWater(),
        onToggleWater: () => page.toggleWater(),
      };
    } else if (kind === "peds") {
      itemsText.textContent = "4 characters";
      page = createPedsPage({ lazy: false, onStatus: setStatus });
    } else if (kind === "audio") {
      itemsText.textContent = "5 audio banks";
      page = createAudioPage({ onStatus: setStatus });
    } else if (kind === "radio") {
      itemsText.textContent = "3 stations";
      page = createRadioPage({ onStatus: setStatus });
    } else if (kind === "favorites") {
      itemsText.textContent = "4 favorites";
      page = createFavoritesPage({ onStatus: setStatus, onOpen: (id) => setStatus(`Opening ${id}...`) });
    }

    if (!page) return;
    const menuBar = createMenuBar(menuOpts);
    const modeStrip = createModeStrip({ activeMode: kind });

    if (kind === "explorer") {
      const expSearch = modeStrip.expBar.querySelector("[data-cf-search]");
      expSearch.addEventListener("input", () => page.setSearch(expSearch.value));
      modeStrip.expBar.querySelector("[data-cf-up]").addEventListener("click", () => page.goUp());
    }

    const body = document.createElement("div");
    body.className = kind === "favorites" ? "cf-body cf-body-compact" : "cf-body cf-body-feat";
    body.appendChild(page.el);

    const statusBar = document.createElement("div");
    statusBar.className = "cf-statusbar";
    statusBar.appendChild(statusText);
    statusBar.appendChild(itemsText);

    container.appendChild(menuBar);
    container.appendChild(modeStrip.el);
    container.appendChild(body);
    container.appendChild(statusBar);

    if (window.CrabTheme && typeof window.CrabTheme.sync === "function") {
      window.CrabTheme.sync();
    }
  }

  document.addEventListener("DOMContentLoaded", () => {
    const homeEl = document.querySelector("[data-cf-app='home']");
    if (homeEl) mountHomeApp(homeEl);

    document.querySelectorAll("[data-cf-widget]").forEach((el) => {
      mountFeatureWidget(el, el.getAttribute("data-cf-widget"));
    });
  });
})();
