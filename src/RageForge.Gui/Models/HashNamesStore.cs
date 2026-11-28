/* RAGEFORGE - Hash Name Dictionary Store */

using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.Json;

namespace RageForge.Gui.Models;

public static class HashNamesStore
{
    private static readonly string StorePath =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RageForge", "hashnames.json");

    private static readonly Lock Gate = new();
    private static Dictionary<string, string>? _map;

    private static Dictionary<string, string> EnsureLoaded()
    {
        if (_map is not null) return _map;
        var dict = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        try
        {
            if (File.Exists(StorePath))
            {
                var json = File.ReadAllText(StorePath);
                var parsed = JsonSerializer.Deserialize<Dictionary<string, string>>(json);
                if (parsed is not null)
                {
                    foreach (var (k, v) in parsed)
                    {
                        if (NormalizeHexKey(k) is { } nk && !string.IsNullOrWhiteSpace(v))
                            dict[nk] = v.Trim();
                    }
                }
            }
        }
        catch
        {
        }
        _map = dict;
        return dict;
    }

    public static int Count
    {
        get
        {
            lock (Gate)
                return EnsureLoaded().Count;
        }
    }

    public static string? TryGet(string? hashHex)
    {
        if (string.IsNullOrWhiteSpace(hashHex)) return null;
        var key = NormalizeHexKey(hashHex);
        if (key is null) return null;
        lock (Gate)
            return EnsureLoaded().TryGetValue(key, out var name) ? name : null;
    }

    public static (int Added, int Total) ImportFile(string filePath)
    {
        int added = 0;
        int total;
        lock (Gate)
        {
            var map = EnsureLoaded();
            if (Path.GetExtension(filePath).Equals(".json", StringComparison.OrdinalIgnoreCase))
            {
                var parsed = JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(filePath));
                if (parsed is not null)
                {
                    foreach (var (k, v) in parsed)
                    {
                        if (NormalizeHexKey(k) is { } nk && !string.IsNullOrWhiteSpace(v))
                        {
                            map[nk] = v.Trim();
                            added++;
                        }
                    }
                }
            }
            else
            {
                foreach (var raw in File.ReadLines(filePath))
                {
                    var line = raw.Trim();
                    if (line.Length == 0 || line.StartsWith('#') || line.StartsWith("//", StringComparison.Ordinal) || line.StartsWith(';'))
                        continue;

                    if (TryParseMappingLine(line, out var key, out var name))
                    {
                        map[key] = name;
                        added++;
                    }
                    else
                    {
                        // Plain string line: index by Jenkins OAAT (32-bit) and FNV-1a (64-bit) hashes.
                        uint joaat = JenkinsOaat(line);
                        map[joaat.ToString("X8", CultureInfo.InvariantCulture)] = line;
                        ulong fnv = Fnv1a64(line);
                        map[fnv.ToString("X16", CultureInfo.InvariantCulture)] = line;
                        added++;
                    }
                }
            }

            total = map.Count;
            SaveLocked(map);
        }
        return (added, total);
    }

    private static void SaveLocked(Dictionary<string, string> map)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(StorePath)!);
            var json = JsonSerializer.Serialize(map, new JsonSerializerOptions { WriteIndented = true });
            File.WriteAllText(StorePath, json);
        }
        catch
        {
        }
    }

    private static bool TryParseMappingLine(string line, out string key, out string name)
    {
        key = string.Empty;
        name = string.Empty;

        int sep = line.IndexOfAny(['=', '\t', ',', ' ']);
        if (sep <= 0 || sep >= line.Length - 1) return false;

        var left = line[..sep].Trim();
        var right = line[(sep + 1)..].Trim().TrimStart('=', ',', '\t', ' ').Trim();
        if (right.Length == 0) return false;

        if (NormalizeHexKey(left) is { } nk)
        {
            key = nk;
            name = right;
            return true;
        }
        return false;
    }

    public static string? NormalizeHexKey(string? token)
    {
        if (string.IsNullOrWhiteSpace(token)) return null;
        var s = token.Trim();
        if (s.StartsWith("hash_", StringComparison.OrdinalIgnoreCase))
            s = s[5..];
        if (s.StartsWith("0x", StringComparison.OrdinalIgnoreCase))
            s = s[2..];
        if (s.Length is < 1 or > 16) return null;
        for (int i = 0; i < s.Length; i++)
        {
            char c = s[i];
            bool hex = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
            if (!hex) return null;
        }
        if (ulong.TryParse(s, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var val))
            return s.Length > 8 ? val.ToString("X16", CultureInfo.InvariantCulture) : val.ToString("X8", CultureInfo.InvariantCulture);
        return s.ToUpperInvariant();
    }

    private static uint JenkinsOaat(string s)
    {
        uint hash = 0;
        var bytes = Encoding.UTF8.GetBytes(s.ToLowerInvariant());
        foreach (byte b in bytes)
        {
            hash += b;
            hash += hash << 10;
            hash ^= hash >> 6;
        }
        hash += hash << 3;
        hash ^= hash >> 11;
        hash += hash << 15;
        return hash;
    }

    private static ulong Fnv1a64(string s)
    {
        ulong hash = 14695981039346656037UL;
        var bytes = Encoding.UTF8.GetBytes(s.ToLowerInvariant());
        foreach (byte b in bytes)
        {
            hash ^= b;
            hash *= 1099511628211UL;
        }
        return hash;
    }
}
