/* RAGEFORGE - Explorer Column Layout Persistence */

using System.IO;
using System.Text.Json;

namespace RageForge.Gui.Models;

public sealed class ColumnLayout
{
    public bool ShowType { get; set; } = true;
    public bool ShowSize { get; set; } = true;
    public bool ShowLocation { get; set; } = true;
    public double TypeWidth { get; set; } = 160;
    public double SizeWidth { get; set; } = 90;
    public double LocationWidth { get; set; } = 180;
}

public static class ColumnLayoutStore
{
    private static readonly string FilePath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "RageForge",
        "columns.json");

    private static readonly JsonSerializerOptions JsonOpts = new() { WriteIndented = true };

    public static ColumnLayout Load()
    {
        try
        {
            if (File.Exists(FilePath))
            {
                var loaded = JsonSerializer.Deserialize<ColumnLayout>(File.ReadAllText(FilePath));
                if (loaded is not null)
                {
                    loaded.TypeWidth = Math.Clamp(loaded.TypeWidth, 60, 500);
                    loaded.SizeWidth = Math.Clamp(loaded.SizeWidth, 55, 300);
                    loaded.LocationWidth = Math.Clamp(loaded.LocationWidth, 70, 600);
                    return loaded;
                }
            }
        }
        catch
        {
        }
        return new ColumnLayout();
    }

    public static void Save(ColumnLayout layout)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
            File.WriteAllText(FilePath, JsonSerializer.Serialize(layout, JsonOpts));
        }
        catch
        {
        }
    }
}
