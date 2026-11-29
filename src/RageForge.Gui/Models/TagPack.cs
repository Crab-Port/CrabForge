/* RAGEFORGE - Portable Tag Packs (Export / Import) & Visibility Settings */

using System.IO;
using System.Text.Json;
using RageForge.Core.Index;

namespace RageForge.Gui.Models;

public sealed record TagPack(
    int FormatVersion,
    string? Name,
    Dictionary<string, string>? Labels,
    Dictionary<string, string>? Colors,
    Dictionary<string, string>? Notes,
    List<TagPreset>? Presets);

public static class TagPackService
{
    public const int CurrentFormatVersion = 1;

    private static readonly JsonSerializerOptions JsonOpts = new() { WriteIndented = true };

    public static TagPack BuildExport(
        FavoritesStore store,
        PresetStore presets,
        bool includeLabels,
        bool includeColors,
        bool includeNotes,
        bool includePresets,
        IReadOnlySet<string>? allowedKeys = null,
        string? name = null)
    {
        static Dictionary<string, string>? Filter(Dictionary<string, string> source, IReadOnlySet<string>? allowed)
        {
            var result = new Dictionary<string, string>(StringComparer.Ordinal);
            foreach (var (k, v) in source)
            {
                if (string.IsNullOrWhiteSpace(k) || string.IsNullOrWhiteSpace(v) || Path.IsPathRooted(k))
                    continue;
                if (allowed is not null && !allowed.Contains(k))
                    continue;
                result[k] = v;
            }
            return result.Count > 0 ? result : null;
        }

        return new TagPack(
            CurrentFormatVersion,
            string.IsNullOrWhiteSpace(name) ? null : name.Trim(),
            includeLabels ? Filter(store.GetAllLabelsSnapshot(), allowedKeys) : null,
            includeColors ? Filter(store.GetAllColorsSnapshot(), allowedKeys) : null,
            includeNotes ? Filter(store.GetAllNotesSnapshot(), allowedKeys) : null,
            includePresets && presets.Presets.Count > 0 ? [.. presets.Presets] : null);
    }

    public static void SaveToFile(string path, TagPack pack)
    {
        File.WriteAllText(path, JsonSerializer.Serialize(pack, JsonOpts));
    }

    public static TagPack? LoadFromFile(string path)
    {
        var json = File.ReadAllText(path);
        return JsonSerializer.Deserialize<TagPack>(json);
    }

    public static (int Labels, int Colors, int Notes, int Presets) ApplyImport(
        TagPack pack,
        FavoritesStore store,
        PresetStore presets,
        bool overwriteExisting,
        bool importLabels,
        bool importColors,
        bool importNotes,
        bool importPresets)
    {
        var (l, c, n) = store.ImportTags(
            importLabels ? pack.Labels : null,
            importColors ? pack.Colors : null,
            importNotes ? pack.Notes : null,
            overwriteExisting);

        int pCount = 0;
        if (importPresets && pack.Presets is { Count: > 0 })
        {
            foreach (var preset in pack.Presets)
            {
                if (string.IsNullOrWhiteSpace(preset.Name)) continue;
                var existing = presets.Presets.FirstOrDefault(x =>
                    x.Id.Equals(preset.Id, StringComparison.Ordinal) ||
                    x.Name.Equals(preset.Name, StringComparison.OrdinalIgnoreCase));
                if (existing is not null && !overwriteExisting)
                    continue;

                var toSave = existing is not null
                    ? preset with { Id = existing.Id }
                    : preset with { Id = string.IsNullOrWhiteSpace(preset.Id) ? Guid.NewGuid().ToString("N")[..8] : preset.Id };
                presets.AddOrUpdate(toSave);
                pCount++;
            }
        }

        return (l, c, n, pCount);
    }
}

public sealed class TagVisibilitySettings
{
    public const string TexturesCategoryKey = "Textures";
    public const string FoldersCategoryKey = "Folders";

    private static readonly string SettingsPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "RageForge",
        "tag-visibility.json");

    private static readonly JsonSerializerOptions JsonOpts = new() { WriteIndented = true };

    public static TagVisibilitySettings Shared { get; } = new();

    public static IReadOnlyList<(string Key, string Label)> AllCategoryOptions { get; } =
    [
        ..Enum.GetValues<AssetCategory>().Select(c => (c.ToString(), Categorizer.Label(c))),
        (TexturesCategoryKey, "Textures (.ttpf)"),
        (FoldersCategoryKey, "Folders"),
    ];

    private sealed class PersistedState
    {
        public bool ShowCustomNames { get; set; } = true;
        public bool ShowColorTags { get; set; } = true;
        public List<string> DisabledCategories { get; set; } = [];
    }

    private readonly Lock _gate = new();
    private bool _showCustomNames = true;
    private bool _showColorTags = true;
    private readonly HashSet<string> _disabledCategories = new(StringComparer.OrdinalIgnoreCase);

    private TagVisibilitySettings() => Load();

    public event Action? Changed;

    public bool ShowCustomNames
    {
        get { lock (_gate) return _showCustomNames; }
        set
        {
            bool changed;
            lock (_gate)
            {
                changed = _showCustomNames != value;
                _showCustomNames = value;
                if (changed) SaveLocked();
            }
            if (changed) Changed?.Invoke();
        }
    }

    public bool ShowColorTags
    {
        get { lock (_gate) return _showColorTags; }
        set
        {
            bool changed;
            lock (_gate)
            {
                changed = _showColorTags != value;
                _showColorTags = value;
                if (changed) SaveLocked();
            }
            if (changed) Changed?.Invoke();
        }
    }

    public bool IsCategoryEnabled(string? categoryKey)
    {
        if (string.IsNullOrEmpty(categoryKey)) return true;
        lock (_gate) return !_disabledCategories.Contains(categoryKey);
    }

    public void SetCategoryEnabled(string categoryKey, bool enabled)
    {
        if (string.IsNullOrEmpty(categoryKey)) return;
        bool changed;
        lock (_gate)
        {
            changed = enabled
                ? _disabledCategories.Remove(categoryKey)
                : _disabledCategories.Add(categoryKey);
            if (changed) SaveLocked();
        }
        if (changed) Changed?.Invoke();
    }

    public void SetAllCategoriesEnabled(bool enabled)
    {
        bool changed = false;
        lock (_gate)
        {
            if (enabled)
            {
                if (_disabledCategories.Count > 0)
                {
                    _disabledCategories.Clear();
                    changed = true;
                }
            }
            else
            {
                foreach (var (key, _) in AllCategoryOptions)
                    changed |= _disabledCategories.Add(key);
            }
            if (changed) SaveLocked();
        }
        if (changed) Changed?.Invoke();
    }

    private void Load()
    {
        try
        {
            if (!File.Exists(SettingsPath)) return;
            var state = JsonSerializer.Deserialize<PersistedState>(File.ReadAllText(SettingsPath));
            if (state is null) return;
            lock (_gate)
            {
                _showCustomNames = state.ShowCustomNames;
                _showColorTags = state.ShowColorTags;
                _disabledCategories.Clear();
                if (state.DisabledCategories is not null)
                {
                    foreach (var cat in state.DisabledCategories)
                    {
                        if (!string.IsNullOrWhiteSpace(cat))
                            _disabledCategories.Add(cat.Trim());
                    }
                }
            }
        }
        catch { }
    }

    private void SaveLocked()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(SettingsPath)!);
            var state = new PersistedState
            {
                ShowCustomNames = _showCustomNames,
                ShowColorTags = _showColorTags,
                DisabledCategories = _disabledCategories.OrderBy(x => x, StringComparer.OrdinalIgnoreCase).ToList(),
            };
            File.WriteAllText(SettingsPath, JsonSerializer.Serialize(state, JsonOpts));
        }
        catch { }
    }
}
