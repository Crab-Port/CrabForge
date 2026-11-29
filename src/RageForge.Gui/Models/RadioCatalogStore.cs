/* CRABFORGE - Optional user-supplied radio catalog loader */

using System.IO;
using RageForge.Core.Audio;

namespace RageForge.Gui.Models;

public static class RadioCatalogStore
{
    private static readonly Lazy<RadioCatalogData?> Lazy = new(LoadCore);

    public static string UserCatalogPath =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RageForge", "radio_catalog.json");

    public static RadioCatalogData? Get() => Lazy.Value;

    private static RadioCatalogData? LoadCore()
    {
        string[] candidates =
        [
            UserCatalogPath,
            Path.Combine(AppContext.BaseDirectory, "radio_catalog.json"),
        ];

        foreach (var path in candidates)
        {
            try
            {
                if (File.Exists(path))
                    return RadioCatalogData.TryLoad(path);
            }
            catch (IOException)
            {
            }
            catch (UnauthorizedAccessException)
            {
            }
        }

        return null;
    }
}
