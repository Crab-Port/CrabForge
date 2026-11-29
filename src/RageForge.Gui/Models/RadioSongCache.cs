/* RAGEFORGE - Persistent resolved radio song cache */

using System.Text;
using System.Text.Json;
using RageForge.Core.Carve;
using RageForge.Core.Index;

namespace RageForge.Gui.Models;

public sealed class RadioSongCacheFile
{
    public int Version { get; set; } = 1;
    public string Archive { get; set; } = string.Empty;
    public long ArchiveLength { get; set; }
    public long ArchiveStampTicks { get; set; }
    public List<RadioSongCacheSong> Songs { get; set; } = [];
}

public sealed class RadioSongCacheSong
{
    public string Name { get; set; } = string.Empty;
    public string? Artist { get; set; }
    public uint HashB { get; set; }
    public uint StreamId { get; set; }
    public int DurationMs { get; set; }
    public ulong SizeBytes { get; set; }
    public string Archive { get; set; } = string.Empty;
    public string BankKey { get; set; } = string.Empty;
    public int StreamIndex { get; set; }
    public RadioSongCacheEntry? Bank { get; set; }
}

public sealed class RadioSongCacheEntry
{
    public string Archive { get; set; } = string.Empty;
    public ulong Offset { get; set; }
    public ulong Size { get; set; }
    public int Kind { get; set; }
    public string Sub { get; set; } = string.Empty;
    public string Name { get; set; } = string.Empty;
    public string? Tag { get; set; }
    public int Category { get; set; }
    public List<RadioSongCacheStream> Streams { get; set; } = [];

    public IndexEntry ToEntry() => new()
    {
        Archive = Archive,
        Offset = Offset,
        Size = Size,
        Kind = (ResourceKind)Kind,
        Sub = Sub,
        Name = Name,
        Tag = Tag,
        Category = (AssetCategory)Category,
        Streams = [.. Streams.Select(s => new ZlibStream(s.Offset, s.Csize, s.Usize))],
    };
}

public sealed class RadioSongCacheStream
{
    public ulong Offset { get; set; }
    public ulong Csize { get; set; }
    public ulong Usize { get; set; }
}

public static class RadioSongCache
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = false,
    };

    public static string CachePath
    {
        get
        {
            string folder = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "RageForge");
            return Path.Combine(folder, "radio-songs-v1.json");
        }
    }

    public static RadioSongCacheFile? Load()
    {
        try
        {
            if (!File.Exists(CachePath))
                return null;
            using var stream = File.OpenRead(CachePath);
            var cache = JsonSerializer.Deserialize<RadioSongCacheFile>(stream);
            return cache is { Version: 1 } ? cache : null;
        }
        catch (IOException)
        {
            return null;
        }
        catch (UnauthorizedAccessException)
        {
            return null;
        }
        catch (JsonException)
        {
            return null;
        }
    }

    public static void Save(RadioSongCacheFile cache)
    {
        string path = CachePath;
        string folder = Path.GetDirectoryName(path)!;
        Directory.CreateDirectory(folder);
        string temporary = path + ".tmp";
        try
        {
            string json = JsonSerializer.Serialize(cache, JsonOptions);
            File.WriteAllText(temporary, json, new UTF8Encoding(false));
            File.Move(temporary, path, overwrite: true);
        }
        catch (IOException)
        {
        }
        catch (UnauthorizedAccessException)
        {
        }
        finally
        {
            try
            {
                if (File.Exists(temporary))
                    File.Delete(temporary);
            }
            catch (IOException)
            {
            }
            catch (UnauthorizedAccessException)
            {
            }
        }
    }

    public static void Delete()
    {
        try
        {
            if (File.Exists(CachePath))
                File.Delete(CachePath);
        }
        catch (IOException)
        {
        }
        catch (UnauthorizedAccessException)
        {
        }
    }

    public static bool Matches(RadioSongCacheFile? cache, string archivePath)
    {
        if (cache is null || !File.Exists(archivePath))
            return false;
        var info = new FileInfo(archivePath);
        return cache.ArchiveLength == info.Length
            && cache.ArchiveStampTicks == info.LastWriteTimeUtc.Ticks;
    }

}
