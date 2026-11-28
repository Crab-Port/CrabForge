/* RAGEFORGE - External Tool Paths */

using System.IO;
using System.Linq;

namespace RageForge.Gui.Models;

public static class ToolPaths
{
    private static readonly string RadVideoConfigPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "RageForge",
        "radvideo.txt");

    public static event Action? Changed;

    public static string? GetSavedRadVideoPath()
    {
        try
        {
            if (File.Exists(RadVideoConfigPath))
            {
                var p = File.ReadAllText(RadVideoConfigPath).Trim();
                if (!string.IsNullOrEmpty(p) && File.Exists(p))
                    return p;
            }
        }
        catch { }
        return null;
    }

    public static void SetRadVideoPath(string? path)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(RadVideoConfigPath)!);
            if (string.IsNullOrWhiteSpace(path))
            {
                if (File.Exists(RadVideoConfigPath))
                    File.Delete(RadVideoConfigPath);
            }
            else
            {
                File.WriteAllText(RadVideoConfigPath, path.Trim());
            }
        }
        catch { }
        Changed?.Invoke();
    }

    public static string? FindRadVideo()
    {
        if (GetSavedRadVideoPath() is { } saved)
            return saved;
        string[] candidates =
        [
            Path.Combine(AppContext.BaseDirectory, "radvideo64.exe"),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "RADVideo", "radvideo64.exe"),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "RADVideo", "radvideo64.exe"),
        ];
        return candidates.FirstOrDefault(File.Exists);
    }
}
