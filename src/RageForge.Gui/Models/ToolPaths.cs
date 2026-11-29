/* RAGEFORGE - External Tool Paths */

using System.IO;
using System.Linq;

namespace RageForge.Gui.Models;

public static class ToolPaths
{
    public const string RadVideoDownloadUrl = "https://www.radgametools.com/bnkdown.htm";

    private static readonly string RadVideoConfigPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "RageForge",
        "radvideo.txt");

    private static readonly string RadVideoPromptDismissedPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "RageForge",
        "radvideo-prompt-dismissed.txt");

    public static event Action? Changed;

    public static bool IsRadVideoPromptDismissed()
    {
        try
        {
            return File.Exists(RadVideoPromptDismissedPath);
        }
        catch
        {
            return false;
        }
    }

    public static void SetRadVideoPromptDismissed(bool dismissed)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(RadVideoPromptDismissedPath)!);
            if (dismissed)
                File.WriteAllText(RadVideoPromptDismissedPath, "1");
            else if (File.Exists(RadVideoPromptDismissedPath))
                File.Delete(RadVideoPromptDismissedPath);
        }
        catch { }
    }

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
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RADVideo", "radvideo64.exe"),
        ];
        if (candidates.FirstOrDefault(File.Exists) is { } direct)
            return direct;

        var envPath = Environment.GetEnvironmentVariable("PATH");
        if (!string.IsNullOrWhiteSpace(envPath))
        {
            foreach (var dir in envPath.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
            {
                try
                {
                    var candidate = Path.Combine(dir, "radvideo64.exe");
                    if (File.Exists(candidate))
                        return candidate;
                }
                catch { }
            }
        }
        return null;
    }
}
