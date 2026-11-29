/* RAGEFORGE - Rename & Color Presets Store */

using System.IO;
using System.Text.Json;
using Avalonia.Input;

namespace RageForge.Gui.Models;

public sealed record TagPreset(
    string Id,
    string Name,
    string? RenamePattern,
    string? ColorHex,
    string? Keybind);

public sealed class PresetStore
{
    public const string ClearColorToken = "CLEAR";

    public static readonly (string Name, string Hex)[] ColorOptions =
    [
        ("Red", "#EF4444"),
        ("Orange", "#F59E0B"),
        ("Yellow", "#EAB308"),
        ("Green", "#22C55E"),
        ("Blue", "#3B82F6"),
        ("Purple", "#A855F7"),
        ("Pink", "#EC4899"),
    ];

    private static readonly string StorePath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "RageForge",
        "presets.json");

    private static readonly JsonSerializerOptions JsonOpts = new() { WriteIndented = true };

    public static PresetStore Shared { get; } = new();

    private readonly List<TagPreset> _presets = [];

    private PresetStore() => Load();

    public event Action? Changed;

    public IReadOnlyList<TagPreset> Presets => _presets;

    public void AddOrUpdate(TagPreset preset)
    {
        int idx = _presets.FindIndex(p => p.Id.Equals(preset.Id, StringComparison.Ordinal));
        if (idx >= 0)
            _presets[idx] = preset;
        else
            _presets.Add(preset);
        Save();
        Changed?.Invoke();
    }

    public bool Delete(string id)
    {
        int removed = _presets.RemoveAll(p => p.Id.Equals(id, StringComparison.Ordinal));
        if (removed == 0) return false;
        Save();
        Changed?.Invoke();
        return true;
    }

    public TagPreset? FindByKey(KeyEventArgs e)
    {
        foreach (var p in _presets)
        {
            if (Matches(p.Keybind, e))
                return p;
        }
        return null;
    }

    public static string FormatKeybind(Key key, KeyModifiers modifiers)
    {
        var parts = new List<string>(4);
        if (modifiers.HasFlag(KeyModifiers.Control)) parts.Add("Ctrl");
        if (modifiers.HasFlag(KeyModifiers.Alt)) parts.Add("Alt");
        if (modifiers.HasFlag(KeyModifiers.Shift)) parts.Add("Shift");
        var keyText = key is >= Key.D0 and <= Key.D9
            ? ((char)('0' + (key - Key.D0))).ToString()
            : key.ToString();
        parts.Add(keyText);
        return string.Join('+', parts);
    }

    public static bool Matches(string? keybind, KeyEventArgs e)
    {
        if (string.IsNullOrWhiteSpace(keybind))
            return false;

        bool needCtrl = false, needAlt = false, needShift = false;
        string? keyToken = null;
        foreach (var raw in keybind.Split('+', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            if (raw.Equals("Ctrl", StringComparison.OrdinalIgnoreCase) || raw.Equals("Control", StringComparison.OrdinalIgnoreCase))
                needCtrl = true;
            else if (raw.Equals("Alt", StringComparison.OrdinalIgnoreCase))
                needAlt = true;
            else if (raw.Equals("Shift", StringComparison.OrdinalIgnoreCase))
                needShift = true;
            else
                keyToken = raw;
        }

        if (keyToken is null)
            return false;

        Key expectedKey;
        if (keyToken.Length == 1 && keyToken[0] >= '0' && keyToken[0] <= '9')
            expectedKey = Key.D0 + (keyToken[0] - '0');
        else if (!Enum.TryParse<Key>(keyToken, ignoreCase: true, out expectedKey))
            return false;

        var mods = e.KeyModifiers;
        if (mods.HasFlag(KeyModifiers.Control) != needCtrl) return false;
        if (mods.HasFlag(KeyModifiers.Alt) != needAlt) return false;
        if (mods.HasFlag(KeyModifiers.Shift) != needShift) return false;
        if (mods.HasFlag(KeyModifiers.Meta)) return false;

        return e.Key == expectedKey;
    }

    private void Load()
    {
        _presets.Clear();
        try
        {
            if (!File.Exists(StorePath)) return;
            var json = File.ReadAllText(StorePath);
            var loaded = JsonSerializer.Deserialize<List<TagPreset>>(json);
            if (loaded is null) return;
            foreach (var p in loaded)
            {
                if (!string.IsNullOrWhiteSpace(p.Id) && !string.IsNullOrWhiteSpace(p.Name))
                    _presets.Add(p);
            }
        }
        catch { }
    }

    private void Save()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(StorePath)!);
            File.WriteAllText(StorePath, JsonSerializer.Serialize(_presets, JsonOpts));
        }
        catch { }
    }
}
