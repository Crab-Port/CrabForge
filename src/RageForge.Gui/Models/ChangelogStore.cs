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
            "v0.8.3",
            "Current Release",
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
            return current > last;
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
            File.WriteAllText(VersionFilePath, $"{current.Major}.{current.Minor}.{Math.Max(0, current.Build)}");
        }
        catch
        {
        }
    }
}
