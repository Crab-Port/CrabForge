/* RAGEFORGE - Changelog Store & Post-Update Version Tracking */

using System.IO;

namespace RageForge.Gui.Models;

public sealed record ChangelogRelease(string Version, string Date, string Title, IReadOnlyList<string> Highlights);

public static class ChangelogStore
{
    private static readonly string VersionFilePath =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RageForge", "lastversion.txt");

    public static IReadOnlyList<ChangelogRelease> Releases { get; } =
    [
        new(
            "v0.8.3.3",
            "Current Release",
            "Silent Updater & Update Check Cooldown",
            [
                "Check for Updates now immediately scans fresh release info and enforces a 15-second cooldown while scanning/waiting.",
                "Applying a staged update now runs completely silently without opening a visible Command Prompt window before restarting RageForge.",
            ]),
        new(
            "v0.8.3.2",
            "Previous Release",
            "Audio Waveform, Batch Rename & Color Tags",
            [
                "Added interactive audio waveform display (peak + RMS envelope with live playhead and click/drag scrubbing) in both the Explorer preview pane and standalone Audio Viewer.",
                "Added batch rename for multi-selected items (Shift+Click / Ctrl+Click, F2 or Rename...) with automatic (1), (2), (3) numbering.",
                "Added persistent color tagging for single or multiple items via Edit > Set Color and the right-click menu in both List and Gallery views.",
            ]),
        new(
            "v0.8.3.1",
            "Previous Release",
            "Two-Step Updater & Explorer Polish",
            [
                "Update checks now run 3 seconds after startup with a clean top-bar Update pill visible across all tabs.",
                "Split updating into two explicit steps: Download/Prepare first, then Apply & Restart only when you click it.",
                "Removed the duplicate Favorites node from the left Files tree (Favorites remains available in the top tab bar).",
            ]),
        new(
            "v0.8.3",
            "Previous Release",
            "Visual Gallery Browser, Datamining Tools & Disk Cache",
            [
                "Added visual Gallery / List browser with virtualized rows, size slider, and alpha checkerboard (credit @dvckie for the gallery idea).",
                "Added lazy thumbnails (#td, .ttpf, .png) with persistent 256 MB thumbnail disk cache (Tools > Clear Thumbnail Cache) and parallel .ttpf loading.",
                "Unified left Files tree hierarchy (.rpf + .ttpf) with Expand / Collapse buttons, live tree filter, and visual file-extension filter chips.",
                "Added Image Viewer RGBA channel toggles (R/G/B/A + Reset), Hex/ASCII binary inspector, Tools > Load Hash Names..., and Edit > Batch Export Converted....",
                "Added Set radvideo64.exe... picker, fixed WASD / arrow navigation in #td / audio viewers, cohesive UI pass, new crab app icon, and post-update Changelog.",
            ]),
        new(
            "v0.8.2",
            "Previous Release",
            "Virtualized Gallery, #td Thumbnails & Extension Filter Chips",
            [
                "Virtualized row-chunked Gallery view eliminates UI freezes on folders and texture stores with thousands of items.",
                "Added lazy thumbnail decoding for Texture Dictionary (#td) entries directly in Gallery view.",
                "Added visual file-extension filter chips below the toolbar to filter folders and categories by type.",
                "Added post-update Changelog popup and Settings > Changelog menu entry.",
            ]),
        new(
            "v0.8.1",
            "Previous Release",
            "Gallery Mode, Explorer Polish & Inline Audio/Video Preview",
            [
                "Added Gallery / List view toggle with adjustable tile size and transparency checkerboard.",
                "Added customizable column visibility, column resizing, and tree filtering in Explorer.",
                "Improved inline Audio & Bink 2 Video preview pane with scrubbing, volume persistence, and keyboard navigation.",
            ]),
        new(
            "v0.8.0",
            "Previous Release",
            "3D World Streaming, Ped Assembly & Favorites Manager",
            [
                "Added interactive 3D World mode with streaming map blocks, interiors, time-of-day presets, and water toggle.",
                "Added Peds mode to inspect assembled characters and animals in 3D and export them as .glb.",
                "Added Favorites manager with custom labels, folder notes, and fast search.",
            ]),
    ];

    public static bool ShouldShowAfterUpdate(Version current)
    {
        if (current.Major == 0 && current.Minor == 0 && current.Build <= 0)
            return false;
        try
        {
            if (!File.Exists(VersionFilePath))
                return true;
            var text = File.ReadAllText(VersionFilePath).Trim();
            if (!Version.TryParse(text, out var last))
                return true;
            var curNorm = Normalize(current);
            var lastNorm = Normalize(last);
            return curNorm > lastNorm;
        }
        catch
        {
            return false;
        }
    }

    public static void MarkSeen(Version current)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(VersionFilePath)!);
            var n = Normalize(current);
            File.WriteAllText(VersionFilePath, $"{n.Major}.{n.Minor}.{n.Build}.{n.Revision}");
        }
        catch
        {
        }
    }

    private static Version Normalize(Version v) =>
        new(v.Major, v.Minor, Math.Max(0, v.Build), Math.Max(0, v.Revision));
}
