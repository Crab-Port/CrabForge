/* RAGEFORGE - Persistent Audio Metadata Cache */

using System.Buffers.Binary;
using System.Collections.Concurrent;
using System.IO;
using RageForge.Core.Audio;
using RageForge.Core.Carve;
using RageForge.Core.Index;

namespace RageForge.Gui.Models;

public readonly record struct AudioEntryMeta(
    ulong Size,
    AudioGroup Group,
    ushort Flags,
    int StreamCount,
    int SampleRate,
    float MaxTrackSeconds,
    float TotalDurationSeconds,
    AwcFeatures Features);

public static class AudioMetaCache
{
    private const uint Magic = 0x4D414652; // "RFAM"
    private const int FormatVersion = 1;
    private const int DefaultProbeBytes = 65536;
    private const int MaxProbeBytes = 262144;

    public static string CachePath =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RageForge", "audio-meta-v1.bin");

    public static Dictionary<string, AudioEntryMeta> Load()
    {
        var map = new Dictionary<string, AudioEntryMeta>(StringComparer.Ordinal);
        if (!File.Exists(CachePath))
            return map;

        try
        {
            using var fs = new FileStream(CachePath, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 16);
            using var r = new BinaryReader(fs);
            if (r.ReadUInt32() != Magic || r.ReadInt32() != FormatVersion)
                return map;

            int count = r.ReadInt32();
            if (count < 0 || count > 2_000_000)
                return map;

            for (int i = 0; i < count; i++)
            {
                var key = r.ReadString();
                var meta = new AudioEntryMeta(
                    Size: r.ReadUInt64(),
                    Group: (AudioGroup)r.ReadByte(),
                    Flags: r.ReadUInt16(),
                    StreamCount: r.ReadInt32(),
                    SampleRate: r.ReadInt32(),
                    MaxTrackSeconds: r.ReadSingle(),
                    TotalDurationSeconds: r.ReadSingle(),
                    Features: (AwcFeatures)r.ReadByte());
                map[key] = meta;
            }
        }
        catch
        {
            map.Clear();
        }
        return map;
    }

    public static void Save(IReadOnlyDictionary<string, AudioEntryMeta> map)
    {
        var dir = Path.GetDirectoryName(CachePath);
        if (!string.IsNullOrEmpty(dir))
            Directory.CreateDirectory(dir);

        var tmp = CachePath + ".tmp";
        using (var fs = new FileStream(tmp, FileMode.Create, FileAccess.Write, FileShare.None, 1 << 16))
        using (var w = new BinaryWriter(fs))
        {
            w.Write(Magic);
            w.Write(FormatVersion);
            w.Write(map.Count);
            foreach (var (key, m) in map)
            {
                w.Write(key);
                w.Write(m.Size);
                w.Write((byte)m.Group);
                w.Write(m.Flags);
                w.Write(m.StreamCount);
                w.Write(m.SampleRate);
                w.Write(m.MaxTrackSeconds);
                w.Write(m.TotalDurationSeconds);
                w.Write((byte)m.Features);
            }
        }
        File.Move(tmp, CachePath, overwrite: true);
    }

    public static Task<int> ScanMissingAsync(
        string gameRoot,
        IReadOnlyList<IndexEntry> audioEntries,
        Dictionary<string, AudioEntryMeta> cache,
        IProgress<(int Done, int Total)>? progress,
        CancellationToken ct)
    {
        return Task.Run(() =>
        {
            var missing = new List<(string Key, IndexEntry Entry)>();
            foreach (var e in audioEntries)
            {
                var key = FavoritesStore.KeyOf(e);
                if (!cache.TryGetValue(key, out var existing) || existing.Size != e.Size)
                    missing.Add((key, e));
            }

            if (missing.Count == 0)
                return 0;

            int total = missing.Count;
            int done = 0;
            var results = new ConcurrentDictionary<string, AudioEntryMeta>(StringComparer.Ordinal);
            var byArchive = missing
                .GroupBy(x => x.Entry.Archive, StringComparer.OrdinalIgnoreCase)
                .ToList();

            var options = new ParallelOptions
            {
                CancellationToken = ct,
                MaxDegreeOfParallelism = Math.Max(1, Math.Min(4, Environment.ProcessorCount)),
            };

            Parallel.ForEach(byArchive, options, group =>
            {
                var rpfPath = Path.Combine(gameRoot, group.Key.Replace('/', Path.DirectorySeparatorChar));
                if (!File.Exists(rpfPath))
                    return;

                var ordered = group.OrderBy(x => x.Entry.Offset).ToList();
                var smallBuf = new byte[DefaultProbeBytes];
                byte[]? largeBuf = null;

                using var fs = new FileStream(rpfPath, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 16);
                long fileLen = fs.Length;

                foreach (var (key, entry) in ordered)
                {
                    ct.ThrowIfCancellationRequested();

                    AudioEntryMeta meta;
                    if (entry.Offset < (ulong)fileLen)
                    {
                        meta = ProbeEntry(fs, fileLen, entry, smallBuf, ref largeBuf, rpfPath);
                    }
                    else
                    {
                        meta = new AudioEntryMeta(entry.Size, AudioGroup.Unknown, 0, 0, 0, 0, 0, AwcFeatures.None);
                    }

                    results[key] = meta;
                    int cur = Interlocked.Increment(ref done);
                    if (cur % 250 == 0 || cur == total)
                        progress?.Report((cur, total));
                }
            });

            foreach (var (k, v) in results)
                cache[k] = v;

            Save(cache);
            return results.Count;
        }, ct);
    }

    private static AudioEntryMeta ProbeEntry(
        FileStream fs,
        long fileLen,
        IndexEntry entry,
        byte[] smallBuf,
        ref byte[]? largeBuf,
        string rpfPath)
    {
        try
        {
            if (entry.IsRaw)
            {
                long remaining = Math.Max(0, fileLen - (long)entry.Offset);
                int toRead = (int)Math.Min(Math.Min((ulong)DefaultProbeBytes, entry.Size), (ulong)remaining);
                if (toRead < 16)
                    return new AudioEntryMeta(entry.Size, AudioGroup.Unknown, 0, 0, 0, 0, 0, AwcFeatures.None);

                fs.Position = (long)entry.Offset;
                int got = ReadAtLeast(fs, smallBuf, toRead);
                var parsed = AwcFile.InspectHeader(smallBuf.AsSpan(0, got), entry.Size);

                if (parsed is null && AwcFile.HasMagic(smallBuf.AsSpan(0, got)))
                {
                    int doff = (int)BinaryPrimitives.ReadUInt32LittleEndian(smallBuf.AsSpan(12, 4));
                    int needed = Math.Min((int)Math.Min(entry.Size, (ulong)MaxProbeBytes), (int)remaining);
                    if (doff > got && doff <= needed)
                    {
                        largeBuf ??= new byte[MaxProbeBytes];
                        fs.Position = (long)entry.Offset;
                        int gotLarge = ReadAtLeast(fs, largeBuf, needed);
                        parsed = AwcFile.InspectHeader(largeBuf.AsSpan(0, gotLarge), entry.Size);
                    }
                }

                if (parsed is { } m)
                {
                    var group = AudioClassifier.Classify(m, entry.Size);
                    return new AudioEntryMeta(entry.Size, group, m.Flags, m.StreamCount, m.SampleRate, m.MaxTrackSeconds, m.TotalDurationSeconds, m.Features);
                }
            }
            else
            {
                var data = RageResource.ReadAll(rpfPath, entry.ToCarved());
                if (AwcFile.InspectHeader(data, (ulong)data.Length) is { } m)
                {
                    var group = AudioClassifier.Classify(m, (ulong)data.Length);
                    return new AudioEntryMeta(entry.Size, group, m.Flags, m.StreamCount, m.SampleRate, m.MaxTrackSeconds, m.TotalDurationSeconds, m.Features);
                }
            }
        }
        catch
        {
            // Malformed or truncated entry stays Unknown
        }

        return new AudioEntryMeta(entry.Size, AudioGroup.Unknown, 0, 0, 0, 0, 0, AwcFeatures.None);
    }

    private static int ReadAtLeast(FileStream fs, byte[] buffer, int count)
    {
        int total = 0;
        while (total < count)
        {
            int n = fs.Read(buffer, total, count - total);
            if (n <= 0) break;
            total += n;
        }
        return total;
    }
}
