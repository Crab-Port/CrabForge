/* RAGEFORGE - Probe Entry Point */

using RageForge.Core.Rpf9;
using RageForge.Core.Ttpf;
using RageForge.Core.Imaging;
using RageForge.Core.Carve;
using RageForge.Core.Index;
using RageForge.Core.Model;
using System.Buffers.Binary;

if (args is ["radio-export", var reRoot, var reOut])
{
    var all = GameIndexer.LoadCached(reRoot, GameIndexer.DefaultIndexDir);
    string? registry = null;
    foreach (var e in all.Where(e => e.Kind == ResourceKind.Text && e.Category == AssetCategory.UiText
        && e.Archive.Equals("audio.rpf", StringComparison.OrdinalIgnoreCase)).OrderByDescending(e => e.Size).Take(40))
    {
        try
        {
            var bytes = RageResource.ReadAll(Path.Combine(reRoot, e.Archive), e.ToCarved());
            string text = System.Text.Encoding.UTF8.GetString(bytes).TrimStart('\uFEFF');
            if (RageForge.Core.Audio.RadioMetadata.ParseStationRegistry(text).Count > 0)
            {
                registry = text;
                break;
            }
        }
        catch
        {
        }
    }

    RageForge.Core.Audio.RadioSchedule? best = null;
    byte[]? bestData = null;
    string? bestName = null;
    int bestPools = 0;
    foreach (var e in all.Where(e => e.Category == AssetCategory.Binary
        && e.Archive.Equals("audio.rpf", StringComparison.OrdinalIgnoreCase)
        && e.Size is >= 64 * 1024 and <= 64UL * 1024 * 1024).OrderByDescending(e => e.Size).Take(32))
    {
        byte[] data;
        try { data = RageResource.ReadAll(Path.Combine(reRoot, e.Archive), e.ToCarved()); }
        catch { continue; }
        var pools = RageForge.Core.Audio.RadioMetadata.ParseNamedPools(data);
        if (pools.Count <= bestPools) continue;
        bestPools = pools.Count;
        bestName = e.Name;
        bestData = data;
        best = RageForge.Core.Audio.RadioMetadata.ParseSchedule(data, registry);
    }
    if (best is null)
    {
        Console.WriteLine("no indexed config with named pools found");
        return 1;
    }

    var stationSchedules = RageForge.Core.Audio.RadioMetadata.ParseStationSchedules(bestData!, registry);
    var trackCues = RageForge.Core.Audio.RadioMetadata.ParseTrackCues(bestData!);
    var document = RageForge.Core.Audio.RadioMetadataExporter.Build(best, stationSchedules, trackCues);
    RageForge.Core.Audio.RadioMetadataExporter.WriteJson(reOut, document);
    Console.WriteLine($"config {bestName}: stations {best.Stations.Count}, pools {best.Pools.Count}, lists {best.Lists.Count}");
    foreach (var group in best.Pools.GroupBy(p => p.Kind).OrderBy(g => g.Key))
        Console.WriteLine($"  {group.Key,-20} {group.Count(),6:N0}");
    Console.WriteLine($"station-matched pools {best.StationPools.Sum(s => s.Pools.Count):N0}, unassigned {best.UnassignedPools.Count:N0}");
    Console.WriteLine($"native station lists {stationSchedules.Sum(s => s.Lists.Count):N0}, cue tables {trackCues.Count:N0}, station cue tracks {stationSchedules.Sum(s => s.Tracks.Count):N0}");
    Console.WriteLine($"wrote {reOut}");
    return 0;
}

if (args is ["awc-export", var aeRoot, var aeArchive, var aeOffset, var aeOut, ..])
{
    string offsetText = aeOffset.StartsWith("0x", StringComparison.OrdinalIgnoreCase) ? aeOffset[2..] : aeOffset;
    if (!ulong.TryParse(offsetText, System.Globalization.NumberStyles.HexNumber, null, out ulong aeOff))
    {
        Console.Error.WriteLine("offset must be hex");
        return 1;
    }
    string archivePath = Path.Combine(aeRoot, aeArchive);
    using var fs = new FileStream(archivePath, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 16);
    long remaining = fs.Length - (long)aeOff;
    int headerWant = (int)Math.Min(1UL << 20, (ulong)remaining);
    var header = new byte[headerWant];
    fs.Position = (long)aeOff;
    int headerGot = 0;
    while (headerGot < headerWant)
    {
        int n = fs.Read(header, headerGot, headerWant - headerGot);
        if (n <= 0) break;
        headerGot += n;
    }
    if (RageForge.Core.Audio.AwcFile.Parse(header.AsSpan(0, headerGot), remaining) is not { } awc)
    {
        Console.WriteLine("not an AWC at this offset");
        return 1;
    }
    int extent = awc.Extent;
    if (extent <= 0 || extent > 128 * 1024 * 1024 || extent > remaining)
    {
        Console.WriteLine($"invalid or too-large AWC extent {extent:N0}");
        return 1;
    }
    var data = new byte[extent];
    fs.Position = (long)aeOff;
    int got = 0;
    while (got < data.Length)
    {
        int n = fs.Read(data, got, data.Length - got);
        if (n <= 0) break;
        got += n;
    }
    if (got != data.Length || RageForge.Core.Audio.AwcFile.Parse(data, data.Length) is not { } full)
    {
        Console.WriteLine("short or invalid AWC payload");
        return 1;
    }
    var tracks = full.ReadMarkerTracks(data);
    var cues = tracks.Select(t => new RageForge.Core.Audio.RadioCueSource($"{aeArchive}@0x{aeOff:x}", t)).ToList();
    var doc = RageForge.Core.Audio.RadioMetadataExporter.BuildCues(cues);
    RageForge.Core.Audio.RadioMetadataExporter.WriteCueJson(aeOut, doc);
    Console.WriteLine($"wrote {aeOut}: {cues.Count} track(s), {cues.Sum(c => c.Track.Markers.Count)} marker(s)");
    foreach (var cue in cues)
        Console.WriteLine($"  stream {cue.Track.StreamIndex}: {cue.Track.DurationSeconds:F2}s @ {cue.Track.SampleRate} Hz, {cue.Track.Markers.Count} marker(s)");
    return 0;
}

if (args is ["station-lists", var slRoot])
{
    var all = GameIndexer.LoadCached(slRoot, GameIndexer.DefaultIndexDir);
    var configs = new List<(string Name, byte[] Data, List<RageForge.Core.Audio.IndexedConfigRecord> Records)>();
    foreach (var e in all.Where(e => e.Category == AssetCategory.Binary
        && e.Archive.Equals("audio.rpf", StringComparison.OrdinalIgnoreCase)
        && e.Size is >= 64 * 1024 and <= 64UL * 1024 * 1024).OrderByDescending(e => e.Size).Take(32))
    {
        try
        {
            var data = RageResource.ReadAll(Path.Combine(slRoot, e.Archive), e.ToCarved());
            if (RageForge.Core.Audio.RadioMetadata.TryParseIndexedConfig(data, out var recs))
                configs.Add((e.Name, data, [.. recs]));
        }
        catch
        {
        }
    }
    string? registry = null;
    foreach (var e in all.Where(e => e.Kind == ResourceKind.Text && e.Category == AssetCategory.UiText
        && e.Archive.Equals("audio.rpf", StringComparison.OrdinalIgnoreCase)).OrderByDescending(e => e.Size).Take(40))
    {
        try
        {
            var bytes = RageResource.ReadAll(Path.Combine(slRoot, e.Archive), e.ToCarved());
            string text = System.Text.Encoding.UTF8.GetString(bytes).TrimStart('\uFEFF');
            if (RageForge.Core.Audio.RadioMetadata.ParseStationRegistry(text).Count > 0) { registry = text; break; }
        }
        catch
        {
        }
    }
    if (registry is null) return 1;
    var stations = RageForge.Core.Audio.RadioMetadata.ParseStationRegistry(registry);
    foreach (var station in stations)
    {
        string id = RageForge.Core.Audio.RadioMetadata.StationIdentifier(station.Key);
        var wanted = new[] { "MUSIC", "IDENT", "ADS", "NEWS", "WEATHER", "HOST", "JINGLE" }
            .Select(s => ("Core.RadioStation." + id + "_" + s, s))
            .ToDictionary(x => RageForge.Core.Hashing.Joaat.Hash(x.Item1), x => x.s);
        foreach (var (name, data, recs) in configs)
        {
            var ordered = recs.OrderBy(r => r.DataOffset).ToList();
            foreach (var r in recs)
            {
                if (!wanted.TryGetValue(r.Key, out var type)) continue;
                int pos = ordered.FindIndex(x => x.DataOffset == r.DataOffset);
                if (pos < 0 || pos + 1 >= ordered.Count) continue;
                var next = ordered[pos + 1];
                int count = 0, from = 0;
                if (next.Kind == 0x02 && next.Length >= 12)
                {
                    count = (int)BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(next.DataOffset + 8));
                    from = next.DataOffset + 12;
                }
                else if (next.Kind == 0x8F && next.Length >= 12)
                {
                    count = (int)BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(next.DataOffset + 8));
                    from = next.DataOffset + 12;
                }
                else if (r.Kind == 0x11 && r.Length >= 0x4C
                    && BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(r.DataOffset + 0x44)) == 0xFFFFFFFF)
                {
                    count = (int)BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(r.DataOffset + 0x48));
                    from = r.DataOffset + 0x4C;
                }
                if (count <= 0 || (long)from + (long)count * 4 > data.Length) continue;
                var first = BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(from));
                var last = BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(from + (count - 1) * 4));
                Console.WriteLine($"{id,-36} {type,-8} settings 0x{r.Key:x8} list 0x{next.Key:x8} kind 0x{next.Kind:x2} count {count,4} first 0x{first:x} last 0x{last:x}");
            }
        }
    }
    return 0;
}

if (args is ["awc-id-find", var aifRoot, var aifCatalog, ..])
{
    var targets = new HashSet<uint>();
    foreach (string s in args[2..])
    {
        string t = s.StartsWith("0x", StringComparison.OrdinalIgnoreCase) ? s[2..] : s;
        if (uint.TryParse(t, System.Globalization.NumberStyles.HexNumber, null, out uint h))
            targets.Add(h);
    }
    using var doc = System.Text.Json.JsonDocument.Parse(File.ReadAllText(aifCatalog));
    if (!doc.RootElement.TryGetProperty("recordings", out var recordings)) return 1;
    string archivePath = Path.Combine(aifRoot, "audio.rpf");
    using var fs = new FileStream(archivePath, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 16);
    int hits = 0, scanned = 0;
    foreach (var row in recordings.EnumerateArray())
    {
        if (!row.TryGetProperty("offset", out var oe) || !oe.TryGetUInt64(out ulong offset)) continue;
        scanned++;
        long remaining = fs.Length - (long)offset;
        int want = (int)Math.Min(1UL << 20, (ulong)remaining);
        if (want < 16) continue;
        var header = new byte[want];
        fs.Position = (long)offset;
        int got = 0;
        while (got < want)
        {
            int n = fs.Read(header, got, want - got);
            if (n <= 0) break;
            got += n;
        }
        var ids = RageForge.Core.Audio.AwcFile.ReadStreamIds(header.AsSpan(0, got));
        foreach (uint id in ids)
        {
            uint low = id & 0x1FFF_FFFFu;
            if (!targets.Contains(id) && !targets.Contains(low)) continue;
            string role = row.TryGetProperty("role", out var re) ? re.GetString() ?? "" : "";
            Console.WriteLine($"hit 0x{id:x8} low 0x{low:x8} at 0x{offset:x} role {role} streams {ids.Length}");
            hits++;
        }
    }
    Console.WriteLine($"scanned {scanned:N0} catalog recordings, hits {hits}");
    return 0;
}

if (args is ["station-song-map", var ssmRoot])
{
    var all = GameIndexer.LoadCached(ssmRoot, GameIndexer.DefaultIndexDir);
    var configs = new List<(string Name, byte[] Data, List<RageForge.Core.Audio.IndexedConfigRecord> Records)>();
    foreach (var e in all.Where(e => e.Category == AssetCategory.Binary
        && e.Archive.Equals("audio.rpf", StringComparison.OrdinalIgnoreCase)
        && e.Size is >= 64 * 1024 and <= 64UL * 1024 * 1024).OrderByDescending(e => e.Size).Take(32))
    {
        try
        {
            var data = RageResource.ReadAll(Path.Combine(ssmRoot, e.Archive), e.ToCarved());
            if (RageForge.Core.Audio.RadioMetadata.TryParseIndexedConfig(data, out var recs))
                configs.Add((e.Name, data, [.. recs]));
        }
        catch
        {
        }
    }
    string? registry = null;
    foreach (var e in all.Where(e => e.Kind == ResourceKind.Text && e.Category == AssetCategory.UiText
        && e.Archive.Equals("audio.rpf", StringComparison.OrdinalIgnoreCase)).OrderByDescending(e => e.Size).Take(40))
    {
        try
        {
            var bytes = RageResource.ReadAll(Path.Combine(ssmRoot, e.Archive), e.ToCarved());
            string text = System.Text.Encoding.UTF8.GetString(bytes).TrimStart('\uFEFF');
            if (RageForge.Core.Audio.RadioMetadata.ParseStationRegistry(text).Count > 0) { registry = text; break; }
        }
        catch
        {
        }
    }
    if (registry is null) return 1;
    var songs = new Dictionary<int, string>();
    foreach (var (_, data, _) in configs)
        foreach (var song in RageForge.Core.Audio.RadioMetadata.ParseSongNames(data))
            songs.TryAdd(song.SoundRecordIndex, song.Name);
    Console.WriteLine($"0x0C sound-record entries {songs.Count:N0}");
    var schedules = configs.SelectMany(c => RageForge.Core.Audio.RadioMetadata.ParseStationSchedules(c.Data, registry)).ToList();
    var ids = schedules.SelectMany(s => s.Lists).SelectMany(l => l.SoundIds).ToHashSet();
    var hits = ids.Where(id => songs.ContainsKey((int)id)).ToList();
    Console.WriteLine($"station ids {ids.Count:N0}, matching 0x0C sound-record entries {hits.Count:N0}");
    foreach (var id in hits.Take(30))
        Console.WriteLine($"  0x{id:x} {songs[(int)id]}");
    return 0;
}

if (args is ["station-tracks", var stRoot])
{
    var all = GameIndexer.LoadCached(stRoot, GameIndexer.DefaultIndexDir);
    var configs = new List<(string Name, byte[] Data, List<RageForge.Core.Audio.IndexedConfigRecord> Records)>();
    foreach (var e in all.Where(e => e.Category == AssetCategory.Binary
        && e.Archive.Equals("audio.rpf", StringComparison.OrdinalIgnoreCase)
        && e.Size is >= 64 * 1024 and <= 64UL * 1024 * 1024).OrderByDescending(e => e.Size).Take(32))
    {
        try
        {
            var data = RageResource.ReadAll(Path.Combine(stRoot, e.Archive), e.ToCarved());
            if (RageForge.Core.Audio.RadioMetadata.TryParseIndexedConfig(data, out var recs))
                configs.Add((e.Name, data, [.. recs]));
        }
        catch
        {
        }
    }
    string? registry = null;
    foreach (var e in all.Where(e => e.Kind == ResourceKind.Text && e.Category == AssetCategory.UiText
        && e.Archive.Equals("audio.rpf", StringComparison.OrdinalIgnoreCase)).OrderByDescending(e => e.Size).Take(40))
    {
        try
        {
            var bytes = RageResource.ReadAll(Path.Combine(stRoot, e.Archive), e.ToCarved());
            string text = System.Text.Encoding.UTF8.GetString(bytes).TrimStart('\uFEFF');
            if (RageForge.Core.Audio.RadioMetadata.ParseStationRegistry(text).Count > 0) { registry = text; break; }
        }
        catch
        {
        }
    }
    if (registry is null) return 1;
    var cueByTrack = new Dictionary<uint, (uint Key, int Count, string Hex)>();
    foreach (var (_, data, recs) in configs)
        foreach (var r in recs.Where(r => r.Kind == 0x13 && r.Length >= 20))
        {
            var span = data.AsSpan(r.DataOffset, r.Length);
            uint first = BinaryPrimitives.ReadUInt32LittleEndian(span[12..]);
            uint sound = BinaryPrimitives.ReadUInt32LittleEndian(span[16..]);
            if (first != 0) continue;
            cueByTrack[sound] = (r.Key, (int)BinaryPrimitives.ReadUInt32LittleEndian(span[8..]), Convert.ToHexString(span[..Math.Min(span.Length, 44)]));
        }
    Console.WriteLine($"0x13 cue records by sound id {cueByTrack.Count:N0}");
    var stations = RageForge.Core.Audio.RadioMetadata.ParseStationRegistry(registry);
    int lists = 0, ids = 0, matched = 0;
    foreach (var station in stations)
    {
        string id = RageForge.Core.Audio.RadioMetadata.StationIdentifier(station.Key);
        var wanted = new[] { "MUSIC", "IDENT", "ADS", "NEWS", "WEATHER", "HOST", "JINGLE" }
            .ToDictionary(s => RageForge.Core.Hashing.Joaat.Hash("Core.RadioStation." + id + "_" + s), s => s);
        foreach (var (_, data, recs) in configs)
        {
            var ordered = recs.OrderBy(r => r.DataOffset).ToList();
            foreach (var r in recs)
            {
                if (!wanted.TryGetValue(r.Key, out var type)) continue;
                int pos = ordered.FindIndex(x => x.DataOffset == r.DataOffset);
                if (pos < 0 || pos + 1 >= ordered.Count) continue;
                var next = ordered[pos + 1];
                int count = 0, from = 0;
                if (next.Kind is 0x02 or 0x8F && next.Length >= 12)
                {
                    count = (int)BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(next.DataOffset + 8));
                    from = next.DataOffset + 12;
                }
                else if (r.Length >= 0x4C && BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(r.DataOffset + 0x44)) == 0xFFFFFFFF)
                {
                    count = (int)BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(r.DataOffset + 0x48));
                    from = r.DataOffset + 0x4C;
                }
                if (count <= 0 || (long)from + (long)count * 4 > data.Length) continue;
                lists++;
                int local = 0;
                for (int i = 0; i < count; i++)
                {
                    uint sound = BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(from + i * 4));
                    ids++;
                    if (cueByTrack.ContainsKey(sound)) { matched++; local++; }
                }
                if (local > 0 && local < count)
                    Console.WriteLine($"  {id,-32} {type,-8} {local}/{count} cue matches");
            }
        }
    }
    Console.WriteLine($"lists {lists}, track ids {ids}, with 0x13 cue record {matched} ({100.0 * matched / Math.Max(1, ids):F1}%)");
    return 0;
}

if (args is ["station-dump", var stdRoot, var stdId])
{
    var all = GameIndexer.LoadCached(stdRoot, GameIndexer.DefaultIndexDir);
    var configs = new List<(string Name, byte[] Data, List<RageForge.Core.Audio.IndexedConfigRecord> Records)>();
    foreach (var e in all.Where(e => e.Category == AssetCategory.Binary
        && e.Archive.Equals("audio.rpf", StringComparison.OrdinalIgnoreCase)
        && e.Size is >= 64 * 1024 and <= 64UL * 1024 * 1024).OrderByDescending(e => e.Size).Take(32))
    {
        try
        {
            var data = RageResource.ReadAll(Path.Combine(stdRoot, e.Archive), e.ToCarved());
            if (RageForge.Core.Audio.RadioMetadata.TryParseIndexedConfig(data, out var recs))
                configs.Add((e.Name, data, [.. recs]));
        }
        catch
        {
        }
    }
    var names = new[]
    {
        "RADIO_" + stdId, "RADIO_" + stdId + "_ADS", "Core.RadioStation." + stdId + "_MUSIC",
        "Core.RadioStation." + stdId + "_IDENT", "Core.RadioStation." + stdId + "_ADS",
        "Core.RadioStation." + stdId + "_NEWS", "Core.RadioStation." + stdId + "_WEATHER",
    };
    var hashes = names.ToDictionary(n => RageForge.Core.Hashing.Joaat.Hash(n), n => n);
    foreach (var (name, data, recs) in configs)
    {
        var ordered = recs.OrderBy(r => r.DataOffset).ToList();
        foreach (var r in recs)
        {
            if (!hashes.TryGetValue(r.Key, out var label)) continue;
            Console.WriteLine($"\n{name} {label} key 0x{r.Key:x8} kind 0x{r.Kind:x2} len {r.Length} off 0x{r.DataOffset:x}");
            var span = data.AsSpan(r.DataOffset, r.Length);
            for (int i = 0; i + 4 <= span.Length; i += 4)
                Console.Write($"+{i:x2}:{BinaryPrimitives.ReadUInt32LittleEndian(span[i..]):x8} ");
            Console.WriteLine();
            int pos = ordered.FindIndex(x => x.DataOffset == r.DataOffset);
            for (int k = pos + 1; k < Math.Min(ordered.Count, pos + 4); k++)
            {
                var n = ordered[k];
                var ns = data.AsSpan(n.DataOffset, Math.Min(n.Length, 48));
                Console.WriteLine($"  next key 0x{n.Key:x8} kind 0x{n.Kind:x2} len {n.Length} off 0x{n.DataOffset:x} {Convert.ToHexString(ns)}");
            }
        }
    }
    return 0;
}

if (args is ["station-hash-hunt", var shhRoot])
{
    var all = GameIndexer.LoadCached(shhRoot, GameIndexer.DefaultIndexDir);
    string? registry = null;
    foreach (var e in all.Where(e => e.Kind == ResourceKind.Text && e.Category == AssetCategory.UiText
        && e.Archive.Equals("audio.rpf", StringComparison.OrdinalIgnoreCase)).OrderByDescending(e => e.Size).Take(40))
    {
        try
        {
            var bytes = RageResource.ReadAll(Path.Combine(shhRoot, e.Archive), e.ToCarved());
            string text = System.Text.Encoding.UTF8.GetString(bytes).TrimStart('\uFEFF');
            if (RageForge.Core.Audio.RadioMetadata.ParseStationRegistry(text).Count > 0)
            {
                registry = text;
                break;
            }
        }
        catch
        {
        }
    }
    if (registry is null) { Console.WriteLine("station registry not found"); return 1; }
    var stations = RageForge.Core.Audio.RadioMetadata.ParseStationRegistry(registry);
    var variants = new Dictionary<uint, string>();
    string[] suffixes =
    [
        "SONGS", "SONGS_W_TRANSITIONS", "TRACKLIST", "TRACK_LIST", "TRACKLIST_SETTINGS",
        "SETTINGS", "MUSIC", "HOST", "HOSTS", "ADS", "NEWS", "WEATHER", "IDENT", "IDENTS",
        "JINGLE", "JINGLES", "PLAYLIST", "TRACKS", "POOL", "POOLS", "RADIO",
    ];
    foreach (var station in stations)
    {
        string id = RageForge.Core.Audio.RadioMetadata.StationIdentifier(station.Key);
        var bases = new[]
        {
            station.Key, id, "RADIO_" + id, id + "_RADIO", "CORE.RADIOSTATION." + id,
        };
        foreach (string b in bases)
            variants.TryAdd(RageForge.Core.Hashing.Joaat.Hash(b), b);
        foreach (string suffix in suffixes)
        {
            foreach (string b in new[]
            {
                station.Key + "." + suffix, station.Key + "_" + suffix, station.Key + "/" + suffix,
                id + "." + suffix, id + "_" + suffix, "RADIO_" + id + "_" + suffix,
            })
                variants.TryAdd(RageForge.Core.Hashing.Joaat.Hash(b), b);
        }
    }
    Console.WriteLine($"stations {stations.Count}, candidate hashes {variants.Count}");

    var configs = new List<(string Name, byte[] Data, List<RageForge.Core.Audio.IndexedConfigRecord> Records)>();
    foreach (var e in all.Where(e => e.Category == AssetCategory.Binary
        && e.Archive.Equals("audio.rpf", StringComparison.OrdinalIgnoreCase)
        && e.Size is >= 64 * 1024 and <= 64UL * 1024 * 1024).OrderByDescending(e => e.Size).Take(32))
    {
        try
        {
            var data = RageResource.ReadAll(Path.Combine(shhRoot, e.Archive), e.ToCarved());
            if (RageForge.Core.Audio.RadioMetadata.TryParseIndexedConfig(data, out var recs))
                configs.Add((e.Name, data, [.. recs]));
        }
        catch
        {
        }
    }
    Console.WriteLine($"config blobs {configs.Count}, records {configs.Sum(c => c.Records.Count):N0}");

    var keyHits = new Dictionary<uint, List<string>>();
    var payloadHits = new Dictionary<uint, List<string>>();
    foreach (var (name, data, recs) in configs)
    {
        foreach (var r in recs)
        {
            if (variants.TryGetValue(r.Key, out var label))
            {
                if (!keyHits.TryGetValue(r.Key, out var list)) keyHits[r.Key] = list = [];
                if (list.Count < 8) list.Add($"{name}:key kind 0x{r.Kind:x2} len {r.Length} off 0x{r.DataOffset:x} [{label}]");
            }
            var span = data.AsSpan(r.DataOffset, r.Length);
            for (int i = 0; i + 4 <= span.Length; i += 4)
            {
                uint v = BinaryPrimitives.ReadUInt32LittleEndian(span[i..]);
                if (!variants.TryGetValue(v, out var label2)) continue;
                if (!payloadHits.TryGetValue(v, out var list2)) payloadHits[v] = list2 = [];
                if (list2.Count < 8) list2.Add($"{name}:record 0x{r.Key:x8} kind 0x{r.Kind:x2} len {r.Length} at +0x{i:x} [{label2}]");
            }
        }
    }
    Console.WriteLine($"key hits {keyHits.Count}, payload hits {payloadHits.Count}");
    foreach (var (hash, list) in keyHits) { Console.WriteLine($"key 0x{hash:x8}:"); foreach (var s in list) Console.WriteLine("  " + s); }
    foreach (var (hash, list) in payloadHits) { Console.WriteLine($"payload 0x{hash:x8}:"); foreach (var s in list) Console.WriteLine("  " + s); }
    return 0;
}

if (args is ["song-refs", var srfRoot])
{
    var all = GameIndexer.LoadCached(srfRoot, GameIndexer.DefaultIndexDir);
    var configs = new List<(string Name, byte[] Data, List<RageForge.Core.Audio.IndexedConfigRecord> Records)>();
    foreach (var e in all.Where(e => e.Category == AssetCategory.Binary
        && e.Archive.Equals("audio.rpf", StringComparison.OrdinalIgnoreCase)
        && e.Size is >= 64 * 1024 and <= 64UL * 1024 * 1024).OrderByDescending(e => e.Size).Take(32))
    {
        try
        {
            var data = RageResource.ReadAll(Path.Combine(srfRoot, e.Archive), e.ToCarved());
            if (RageForge.Core.Audio.RadioMetadata.TryParseIndexedConfig(data, out var recs))
                configs.Add((e.Name, data, [.. recs]));
        }
        catch
        {
        }
    }
    var songKeys = new HashSet<uint>();
    var songValues = new HashSet<uint>();
    foreach (var (_, data, recs) in configs)
        foreach (var r in recs.Where(r => r.Kind == 0x0C && r.Length >= 16))
        {
            songKeys.Add(r.Key);
            songValues.Add(BinaryPrimitives.ReadUInt32LittleEndian(data.AsSpan(r.DataOffset + 8)));
        }
    Console.WriteLine($"0x0C keys {songKeys.Count}, +8 values {songValues.Count}");
    var refs = new Dictionary<(string Name, byte Kind, uint RecordKey), (int Count, int FirstAt)>();
    int total = 0;
    var samples = new Dictionary<byte, string>();
    foreach (var (name, data, recs) in configs)
        foreach (var r in recs)
        {
            var span = data.AsSpan(r.DataOffset, r.Length);
            for (int i = 0; i + 4 <= span.Length; i++)
            {
                uint v = BinaryPrimitives.ReadUInt32LittleEndian(span[i..]);
                if (!songKeys.Contains(v) && !songValues.Contains(v)) continue;
                total++;
                var k = (name, r.Kind, r.Key);
                refs[k] = refs.TryGetValue(k, out var old) ? (old.Count + 1, old.FirstAt) : (1, i);
                if (!samples.ContainsKey(r.Kind) && samples.Count < 40)
                {
                    var text = System.Text.Encoding.Latin1.GetString(span);
                    var strings = System.Text.RegularExpressions.Regex.Matches(text, @"[\x20-\x7E]{4,}").Select(m => m.Value).Take(4);
                    samples[r.Kind] = $"blob {name} record 0x{r.Key:x8} len {r.Length} at +0x{i:x} value 0x{v:x8} hex {Convert.ToHexString(span[..Math.Min(span.Length, 48)])} {string.Join(" | ", strings)}";
                }
            }
        }
    Console.WriteLine($"references {total:N0} across {refs.Count:N0} records");
    foreach (var group in refs.GroupBy(r => r.Key.Kind).OrderByDescending(g => g.Sum(x => x.Value.Count)))
        Console.WriteLine($"  kind 0x{group.Key:x2}: {group.Sum(x => x.Value.Count):N0} refs in {group.Count():N0} records");
    foreach (var (kind, sample) in samples.OrderBy(k => k.Key))
        Console.WriteLine($"  sample kind 0x{kind:x2}: {sample}");
    return 0;
}

if (args is ["station-registry", var srRoot])
{
    var all = GameIndexer.LoadCached(srRoot, GameIndexer.DefaultIndexDir);
    foreach (var e in all.Where(e => e.Kind == ResourceKind.Text && e.Category == AssetCategory.UiText
        && e.Archive.Equals("audio.rpf", StringComparison.OrdinalIgnoreCase)).OrderByDescending(e => e.Size).Take(40))
    {
        byte[] data;
        try { data = RageResource.ReadAll(Path.Combine(srRoot, e.Archive), e.ToCarved()); } catch { continue; }
        string text = System.Text.Encoding.UTF8.GetString(data).TrimStart('\uFEFF');
        if (!text.Contains("Core.RadioStation.", StringComparison.Ordinal)) continue;
        var stations = RageForge.Core.Audio.RadioMetadata.ParseStationRegistry(text);
        Console.WriteLine($"{e.Name} {e.Size:N0} bytes stations {stations.Count}");
        foreach (var line in text.Split('\n').Where(l => l.Contains("Core.RadioStation.", StringComparison.Ordinal)).Take(80))
            Console.WriteLine("  " + line.Trim());
    }
    return 0;
}

if (args is ["config-around", var carRoot, var carBlob, var carName, ..])
{
    int take = args.Length >= 5 && int.TryParse(args[4], out var carTake) ? carTake : 30;
    var all = GameIndexer.LoadCached(carRoot, GameIndexer.DefaultIndexDir);
    var e = all.FirstOrDefault(x => x.Name.Equals(carBlob, StringComparison.OrdinalIgnoreCase))
        ?? all.FirstOrDefault(x => x.Name.Contains(carBlob, StringComparison.OrdinalIgnoreCase));
    if (e is null) { Console.WriteLine("blob not found"); return 1; }
    var data = RageResource.ReadAll(Path.Combine(carRoot, e.Archive), e.ToCarved());
    if (!RageForge.Core.Audio.RadioMetadata.TryParseIndexedConfig(data, out var recs))
    {
        Console.WriteLine("not indexed config");
        return 1;
    }
    int at = -1;
    foreach (var r in recs)
    {
        var span = data.AsSpan(r.DataOffset, r.Length);
        if (r.Kind == 0x69 || r.Kind == 0x67)
        {
            var text = System.Text.Encoding.Latin1.GetString(span);
            if (text.Contains(carName, StringComparison.Ordinal)) { at = r.DataOffset; break; }
        }
    }
    if (at < 0) { Console.WriteLine("name not found"); return 1; }
    var ordered = recs.OrderBy(r => r.DataOffset).ToList();
    int pos = ordered.FindIndex(r => r.DataOffset == at);
    int from = Math.Max(0, pos - 2), to = Math.Min(ordered.Count, pos + take);
    for (int i = from; i < to; i++)
    {
        var r = ordered[i];
        var span = data.AsSpan(r.DataOffset, r.Length);
        var text = System.Text.Encoding.Latin1.GetString(span);
        var strings = System.Text.RegularExpressions.Regex.Matches(text, @"[\x20-\x7E]{4,}").Select(m => m.Value).Take(3).ToList();
        Console.WriteLine($"{(i == pos ? ">>" : "  ")} off 0x{r.DataOffset:x} key 0x{r.Key:x8} kind 0x{r.Kind:x2} len {r.Length,6} strings {string.Join(" | ", strings)}");
    }
    return 0;
}

if (args is ["config-at", var caRoot, var caBlob, ..])
{
    var all = GameIndexer.LoadCached(caRoot, GameIndexer.DefaultIndexDir);
    var e = all.FirstOrDefault(x => x.Name.Equals(caBlob, StringComparison.OrdinalIgnoreCase))
        ?? all.FirstOrDefault(x => x.Name.Contains(caBlob, StringComparison.OrdinalIgnoreCase));
    if (e is null) { Console.WriteLine("blob not found"); return 1; }
    var data = RageResource.ReadAll(Path.Combine(caRoot, e.Archive), e.ToCarved());
    if (!RageForge.Core.Audio.RadioMetadata.TryParseIndexedConfig(data, out var recs))
    {
        Console.WriteLine("not indexed config");
        return 1;
    }
    foreach (string s in args[2..])
    {
        string t = s.StartsWith("0x", StringComparison.OrdinalIgnoreCase) ? s[2..] : s;
        if (!int.TryParse(t, System.Globalization.NumberStyles.HexNumber, null, out int off)) continue;
        Console.WriteLine($"offset 0x{off:x}:");
        foreach (int delta in new[] { 0, 8, -8 })
        {
            int at = off + delta;
            var r = recs.FirstOrDefault(x => at >= x.DataOffset && at < x.DataOffset + x.Length);
            if (r.Key == 0 && r.Length == 0) continue;
            var span = data.AsSpan(r.DataOffset, r.Length);
            var text = System.Text.Encoding.Latin1.GetString(span);
            var strings = System.Text.RegularExpressions.Regex.Matches(text, @"[\x20-\x7E]{4,}").Select(m => m.Value).Take(4).ToList();
            Console.WriteLine($"  +{delta}: key 0x{r.Key:x8} kind 0x{r.Kind:x2} len {r.Length} at +0x{at - r.DataOffset:x} strings {string.Join(" | ", strings)}");
            Console.WriteLine($"       {Convert.ToHexString(span[..Math.Min(span.Length, 96)])}");
        }
    }
    return 0;
}

if (args is ["config-kind", var ck2Root, var ck2Blob, var ck2Kind, ..])
{
    int take = args.Length >= 5 && int.TryParse(args[4], out var ck2Take) ? ck2Take : 40;
    string kindText = ck2Kind.StartsWith("0x", StringComparison.OrdinalIgnoreCase) ? ck2Kind[2..] : ck2Kind;
    if (!byte.TryParse(kindText, System.Globalization.NumberStyles.HexNumber, null, out byte kind))
    {
        Console.Error.WriteLine("kind must be hex");
        return 1;
    }
    var all = GameIndexer.LoadCached(ck2Root, GameIndexer.DefaultIndexDir);
    var e = all.FirstOrDefault(x => x.Name.Equals(ck2Blob, StringComparison.OrdinalIgnoreCase))
        ?? all.FirstOrDefault(x => x.Name.Contains(ck2Blob, StringComparison.OrdinalIgnoreCase));
    if (e is null) { Console.WriteLine("blob not found"); return 1; }
    var data = RageResource.ReadAll(Path.Combine(ck2Root, e.Archive), e.ToCarved());
    if (!RageForge.Core.Audio.RadioMetadata.TryParseIndexedConfig(data, out var recs))
    {
        Console.WriteLine("not indexed config");
        return 1;
    }
    var matches = recs.Where(r => r.Kind == kind).ToList();
    Console.WriteLine($"kind 0x{kind:x2}: {matches.Count:N0} record(s), lengths {string.Join(",", matches.GroupBy(r => r.Length).OrderByDescending(g => g.Count()).Take(6).Select(g => $"{g.Key}x{g.Count()}"))}");
    foreach (var r in matches.Take(take))
    {
        var span = data.AsSpan(r.DataOffset, r.Length);
        var text = System.Text.Encoding.Latin1.GetString(span);
        var strings = System.Text.RegularExpressions.Regex.Matches(text, @"[\x20-\x7E]{4,}").Select(m => m.Value).Distinct().Take(4).ToList();
        Console.WriteLine($"  key 0x{r.Key:x8} len {r.Length,6} off 0x{r.DataOffset:x} strings {string.Join(" | ", strings)}");
        Console.WriteLine($"    {Convert.ToHexString(span[..Math.Min(span.Length, 96)])}");
    }
    return 0;
}

if (args is ["config-refs", var crRoot, var crBlob, ..])
{
    var all = GameIndexer.LoadCached(crRoot, GameIndexer.DefaultIndexDir);
    var e = all.FirstOrDefault(x => x.Name.Equals(crBlob, StringComparison.OrdinalIgnoreCase))
        ?? all.FirstOrDefault(x => x.Name.Contains(crBlob, StringComparison.OrdinalIgnoreCase));
    if (e is null) { Console.WriteLine("blob not found"); return 1; }
    var data = RageResource.ReadAll(Path.Combine(crRoot, e.Archive), e.ToCarved());
    if (!RageForge.Core.Audio.RadioMetadata.TryParseIndexedConfig(data, out var recs))
    {
        Console.WriteLine("not indexed config");
        return 1;
    }
    var targets = new HashSet<uint>();
    foreach (string s in args[2..])
    {
        string t = s.StartsWith("0x", StringComparison.OrdinalIgnoreCase) ? s[2..] : s;
        if (uint.TryParse(t, System.Globalization.NumberStyles.HexNumber, null, out uint h)) targets.Add(h);
    }
    Console.WriteLine($"searching {targets.Count} key(s) in {recs.Count:N0} records");
    foreach (var r in recs)
    {
        var span = data.AsSpan(r.DataOffset, r.Length);
        for (int i = 0; i + 4 <= span.Length; i++)
        {
            uint v = BinaryPrimitives.ReadUInt32LittleEndian(span[i..]);
            if (!targets.Contains(v)) continue;
            var text = System.Text.Encoding.Latin1.GetString(span);
            var strings = System.Text.RegularExpressions.Regex.Matches(text, @"[\x20-\x7E]{4,}").Select(m => m.Value).Take(4).ToList();
            Console.WriteLine($"  0x{v:x8} -> record key 0x{r.Key:x8} kind 0x{r.Kind:x2} len {r.Length,6} at +0x{i:x} strings {string.Join(" | ", strings)}");
            break;
        }
    }
    return 0;
}

if (args is ["config-strings", var cstrRoot, var cstrBlob, var cstrNeedle, ..])
{
    int cstrTake = args.Length >= 5 && int.TryParse(args[4], out var cstrMax) ? cstrMax : 100;
    var all = GameIndexer.LoadCached(cstrRoot, GameIndexer.DefaultIndexDir);
    var e = all.FirstOrDefault(x => x.Name.Equals(cstrBlob, StringComparison.OrdinalIgnoreCase))
        ?? all.FirstOrDefault(x => x.Name.Contains(cstrBlob, StringComparison.OrdinalIgnoreCase));
    if (e is null) { Console.WriteLine("blob not found"); return 1; }
    var data = RageResource.ReadAll(Path.Combine(cstrRoot, e.Archive), e.ToCarved());
    if (!RageForge.Core.Audio.RadioMetadata.TryParseIndexedConfig(data, out var recs))
    {
        Console.WriteLine("not indexed config");
        return 1;
    }
    int shown = 0;
    foreach (var r in recs)
    {
        var span = data.AsSpan(r.DataOffset, r.Length);
        var text = System.Text.Encoding.Latin1.GetString(span);
        var strings = System.Text.RegularExpressions.Regex.Matches(text, @"[\x20-\x7E]{4,}")
            .Select(m => m.Value)
            .Where(s => s.Contains(cstrNeedle, StringComparison.OrdinalIgnoreCase))
            .Distinct()
            .Take(6)
            .ToList();
        if (strings.Count == 0) continue;
        shown++;
        Console.WriteLine($"key 0x{r.Key:x8} kind 0x{r.Kind:x2} len {r.Length,6} off 0x{r.DataOffset:x} strings {string.Join(" | ", strings)}");
        Console.WriteLine($"  hex {Convert.ToHexString(span[..Math.Min(span.Length, 128)])}");
        if (shown >= cstrTake) break;
    }
    Console.WriteLine($"{shown} matching record(s)");
    return 0;
}

if (args is ["config-keys", var ckRoot, var ckBlob, ..])
{
    var all = GameIndexer.LoadCached(ckRoot, GameIndexer.DefaultIndexDir);
    var e = all.FirstOrDefault(x => x.Name.Equals(ckBlob, StringComparison.OrdinalIgnoreCase))
        ?? all.FirstOrDefault(x => x.Name.Contains(ckBlob, StringComparison.OrdinalIgnoreCase));
    if (e is null) { Console.WriteLine("blob not found"); return 1; }
    var data = RageResource.ReadAll(Path.Combine(ckRoot, e.Archive), e.ToCarved());
    if (!RageForge.Core.Audio.RadioMetadata.TryParseIndexedConfig(data, out var recs))
    {
        Console.WriteLine("not indexed config");
        return 1;
    }
    var targets = new HashSet<uint>();
    foreach (string s in args[2..])
    {
        string t = s.StartsWith("0x", StringComparison.OrdinalIgnoreCase) ? s[2..] : s;
        if (s.StartsWith("0x", StringComparison.OrdinalIgnoreCase)
            && uint.TryParse(t, System.Globalization.NumberStyles.HexNumber, null, out uint h))
            targets.Add(h);
        else
            targets.Add(RageForge.Core.Hashing.Joaat.Hash(s));
    }
    foreach (var r in recs)
    {
        if (!targets.Contains(r.Key)) continue;
        var span = data.AsSpan(r.DataOffset, r.Length);
        Console.WriteLine($"key 0x{r.Key:x8} kind 0x{r.Kind:x2} len {r.Length,6} off 0x{r.DataOffset:x} hex {Convert.ToHexString(span[..Math.Min(span.Length, 160)])}");
        foreach (var m in System.Text.RegularExpressions.Regex.Matches(System.Text.Encoding.Latin1.GetString(span), @"[\x20-\x7E]{4,}").Take(8))
            Console.WriteLine("  str " + m.Value);
    }
    Console.WriteLine($"{targets.Count} target hash(es)");
    return 0;
}

if (args is ["dump-entry", var deRoot, var deNeedle, var deOut])
{
    var all = GameIndexer.LoadCached(deRoot, GameIndexer.DefaultIndexDir);
    var e = all.FirstOrDefault(x => x.Name.Equals(deNeedle, StringComparison.OrdinalIgnoreCase))
        ?? all.FirstOrDefault(x => x.Name.Contains(deNeedle, StringComparison.OrdinalIgnoreCase));
    if (e is null) { Console.WriteLine("entry not found"); return 1; }
    var bytes = RageResource.ReadAll(Path.Combine(deRoot, e.Archive), e.ToCarved());
    File.WriteAllBytes(deOut, bytes);
    Console.WriteLine($"{e.Name} {e.Archive}@0x{e.Offset:x} -> {deOut} ({bytes.Length:N0} bytes)");
    return 0;
}

if (args is ["joaat", ..])
{
    foreach (string name in args[1..])
        Console.WriteLine($"{RageForge.Core.Hashing.Joaat.Hash(name):x8}  {name}");
    return 0;
}

if (args is ["near-entities", var neRoot, var neX, var neY, var neR])
{
    var all = GameIndexer.LoadCached(neRoot, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    var p = new System.Numerics.Vector2(float.Parse(neX, System.Globalization.CultureInfo.InvariantCulture), float.Parse(neY, System.Globalization.CultureInfo.InvariantCulture));
    float radius = float.Parse(neR, System.Globalization.CultureInfo.InvariantCulture);
    foreach (var blk in all.Where(e => e.Tag == "mp" && e.HasBounds && System.Numerics.Vector2.Distance(new(e.Bounds.X, e.Bounds.Y), p) <= radius + e.Bounds.W))
    {
        if (RageForge.Core.World.MapPlacement.Parse(RageResource.Load(Path.Combine(neRoot, blk.Archive), blk.ToCarved(), withGfx: false)) is not { } mp) continue;
        foreach (var e in mp.Entities)
        {
            if (System.Numerics.Vector2.Distance(p, new(e.Position.X, e.Position.Y)) > radius) continue;
            string nm = lookup.Models.TryGetValue(e.Archetype, out var m) ? m.Name : $"0x{e.Archetype:x8}";
            bool oldLod = e.ChildLodDistance > 0 || lookup.Models.ContainsKey(e.Archetype) && ModelLookup.IsLodName(nm);
            Console.WriteLine($"{blk.Name,-34} {nm,-50} ({e.Position.X:F0},{e.Position.Y:F0},{e.Position.Z:F0}) level {e.Level,-8} oldLod {oldLod,-5} newLod {lookup.IsLodParent(e),-5} lod {e.LodDistance} child {e.ChildLodDistance} r {lookup.Radius(e.Archetype)}");
        }
    }
    return 0;
}

if (args is ["tier-diff", var tdRoot, ..])
{
    System.Numerics.Vector2? near = args.Length >= 5 ? new(float.Parse(args[2], System.Globalization.CultureInfo.InvariantCulture), float.Parse(args[3], System.Globalization.CultureInfo.InvariantCulture)) : null;
    float nearRadius = args.Length >= 5 ? float.Parse(args[4], System.Globalization.CultureInfo.InvariantCulture) : 0;
    var all = GameIndexer.LoadCached(tdRoot, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    string Old(RageForge.Core.World.MapEntity e)
    {
        bool named = lookup.Models.TryGetValue(e.Archetype, out var model);
        if (!(e.ChildLodDistance > 0 || named && ModelLookup.IsLodName(model.Name))) return "HD";
        float lod = lookup.LodDistance(e);
        if (lod <= 0 && named)
        {
            var name = model.Name;
            if (name.Contains("slod3", StringComparison.OrdinalIgnoreCase) || name.Contains("slod4", StringComparison.OrdinalIgnoreCase)) return "SLOD3";
            if (name.Contains("slod2", StringComparison.OrdinalIgnoreCase)) return "SLOD2";
            if (name.Contains("slod", StringComparison.OrdinalIgnoreCase)) return "SLOD1";
            return "LOD";
        }
        return lod switch { <= 750f => "LOD", <= 1600f => "SLOD1", <= 3200f => "SLOD2", _ => "SLOD3" };
    }
    string New(RageForge.Core.World.MapEntity e) => e.Level switch
    {
        RageForge.Core.World.LodLevel.Lod => "LOD",
        RageForge.Core.World.LodLevel.Slod1 => "SLOD1",
        RageForge.Core.World.LodLevel.Slod2 => "SLOD2",
        RageForge.Core.World.LodLevel.Slod3 or RageForge.Core.World.LodLevel.Slod4 => "SLOD3",
        RageForge.Core.World.LodLevel.Unknown => "unknown",
        _ => "HD",
    };
    var diff = new System.Collections.Concurrent.ConcurrentDictionary<string, long>();
    var samples = new System.Collections.Concurrent.ConcurrentDictionary<string, string>();
    var levels = new System.Collections.Concurrent.ConcurrentDictionary<RageForge.Core.World.LodLevel, long>();
    var placements = new System.Collections.Concurrent.ConcurrentDictionary<IndexEntry, RageForge.Core.World.MapPlacement>();
    Parallel.ForEach(all.Where(e => e.Tag is "mp" or "it").GroupBy(b => b.Archive), new ParallelOptions { MaxDegreeOfParallelism = 4 }, g =>
    {
        using var fs = RageResource.OpenShared(Path.Combine(tdRoot, g.Key));
        foreach (var blk in g)
        {
            try
            {
                if (RageForge.Core.World.MapPlacement.Parse(RageResource.Load(fs, blk.ToCarved(), withGfx: false)) is not { } mp) continue;
                placements[blk] = mp;
                foreach (var e in mp.Entities)
                {
                    levels.AddOrUpdate(e.Level, 1, (_, v) => v + 1);
                    string o = Old(e), n = New(e);
                    diff.AddOrUpdate($"{o,-5} -> {n}", 1, (_, v) => v + 1);
                    if (o != n && near is { } nc && System.Numerics.Vector2.Distance(nc, new(e.Position.X, e.Position.Y)) <= nearRadius)
                        Console.WriteLine($"near: {blk.Name} {(lookup.Models.TryGetValue(e.Archetype, out var nm) ? nm.Name : e.Archetype.ToString("x8"))} pos ({e.Position.X:F0},{e.Position.Y:F0},{e.Position.Z:F0}) {o} -> {n} level {e.Level} lodDist {e.LodDistance} child {e.ChildLodDistance} parent 0x{e.Parent:x8}");
                    if (o != n) samples.TryAdd($"{o,-5} -> {n}", $"{(lookup.Models.TryGetValue(e.Archetype, out var m) ? m.Name : e.Archetype.ToString("x8"))} lodDist {e.LodDistance} child {e.ChildLodDistance}");
                }
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException) { }
        }
    });
    long total = diff.Values.Sum(), changed = diff.Where(kv => kv.Key.Split(" -> ")[0].Trim() != kv.Key.Split(" -> ")[1]).Sum(kv => kv.Value);
    Console.WriteLine($"{total:N0} entities, {changed:N0} change tier ({100.0 * changed / total:F2}%)");
    Console.WriteLine("levels: " + string.Join(" ", levels.OrderBy(kv => kv.Key).Select(kv => $"{kv.Key}:{kv.Value:N0}")));
    foreach (var (k, v) in diff.OrderByDescending(kv => kv.Value)) Console.WriteLine($"  {k,-20} {v,10:N0}   {samples.GetValueOrDefault(k)}");
    var byName = placements.Values.Where(p => p.Name != 0).GroupBy(p => p.Name).ToDictionary(g => g.Key, g => g.First());
    long withLink = 0, resolved = 0, multiWith = 0, multiResolved = 0, single = 0, singleResolved = 0;
    foreach (var mp in placements.Values)
    {
        var parents = mp.ParentBlocks.Select(n => byName.GetValueOrDefault(n)).ToList();
        foreach (var e in mp.Entities)
        {
            if (e.LodParentIndex < 0) continue;
            withLink++;
            bool ok = RageForge.Core.World.MapPlacement.ResolveLodParent(e, parents) is not null;
            if (ok) resolved++;
            if (mp.ParentBlocks.Count > 1) { multiWith++; if (ok) multiResolved++; } else { single++; if (ok) singleResolved++; }
        }
    }
    Console.WriteLine($"LOD parent links: {withLink:N0}, resolved {resolved:N0} ({100.0 * resolved / Math.Max(1, withLink):F2}%); single-parent blocks {singleResolved:N0}/{single:N0}; multi-parent blocks {multiResolved:N0}/{multiWith:N0}");
    long lodEnts = placements.Values.Sum(p => (long)p.Entities.Count(e => e.Level is >= RageForge.Core.World.LodLevel.Lod and <= RageForge.Core.World.LodLevel.Slod3)), hdEnts = placements.Values.Sum(p => (long)p.Entities.Count(e => e.Level == RageForge.Core.World.LodLevel.Hd));
    long hdLinked = placements.Values.Sum(p => (long)p.Entities.Count(e => e.Level == RageForge.Core.World.LodLevel.Hd && e.LodParentIndex >= 0));
    Console.WriteLine($"HD (level 0) entities {hdEnts:N0}, with a LOD parent link {hdLinked:N0}; LOD..SLOD3 entities {lodEnts:N0}");
    return 0;
}

if (args is ["lod-links4", var l4Root])
{
    var all = GameIndexer.LoadCached(l4Root, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    var info = new System.Collections.Concurrent.ConcurrentDictionary<IndexEntry, (ulong Name64, ulong[] Parents, (System.Numerics.Vector3 Pos, uint Arch, int Lo, int Hi, int Level, float ChildLod)[] Ents)>();
    Parallel.ForEach(all.Where(e => e.Tag is "mp" or "it").GroupBy(b => b.Archive), new ParallelOptions { MaxDegreeOfParallelism = 4 }, g =>
    {
        using var fs = RageResource.OpenShared(Path.Combine(l4Root, g.Key));
        foreach (var blk in g)
        {
            try
            {
                var r = RageResource.Load(fs, blk.ToCarved(), withGfx: false);
                if (RageForge.Core.World.MapPlacement.ReadFields(r) is not { } f || !f.TryGetValue(RageForge.Core.World.MapPlacement.EntitiesField, out var ent)) continue;
                ulong n64 = f.TryGetValue(0xd3593fa6, out var c) ? r.U64(c.Offset + 0x10) : 0;
                var parents = f.TryGetValue(0x4f, out var pf) ? Enumerable.Range(0, pf.Size / 8).Select(i => r.U64(pf.Offset + 8 * i)).ToArray() : [];
                var ents = new (System.Numerics.Vector3, uint, int, int, int, float)[ent.Size / 144];
                for (int k = 0; k < ents.Length; k++)
                {
                    int b0 = ent.Offset + k * 144;
                    ents[k] = (new System.Numerics.Vector3(r.F32(b0 + 0x38), r.F32(b0 + 0x3c), r.F32(b0 + 0x40)), r.U32(b0 + 0x44), r.U16(b0 + 0x5c), r.U16(b0 + 0x5e), r.Sys[b0 + 0x7e], r.F32(b0 + 0x64));
                }
                info[blk] = (n64, parents, ents);
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException) { }
        }
    });
    var by64 = info.Where(kv => kv.Value.Name64 != 0).ToDictionary(kv => kv.Value.Name64, kv => kv.Key);
    var stat = new Dictionary<string, long>();
    void Add(string k) => stat[k] = stat.GetValueOrDefault(k) + 1;
    var pairs = new Dictionary<string, long>();
    int sampleCount = 0;
    foreach (var (blk, v) in info)
        foreach (var e in v.Ents)
        {
            if (e.Lo == 0xffff || e.Hi != 0xffff) continue;
            string multi = v.Parents.Length > 1 ? "multi" : v.Parents.Length == 1 ? "single" : "none";
            Add($"{multi} total");
            int best = -1; float bestD = float.MaxValue;
            for (int s = 0; s < v.Parents.Length; s++)
            {
                if (!by64.TryGetValue(v.Parents[s], out var pb) || e.Lo >= info[pb].Ents.Length) continue;
                var pe = info[pb].Ents[e.Lo];
                float d = System.Numerics.Vector2.Distance(new(e.Pos.X, e.Pos.Y), new(pe.Pos.X, pe.Pos.Y));
                bool ok = pe.Level > e.Level && pe.Level != 5 && d <= MathF.Max(pe.ChildLod, 50f);
                if (ok && d < bestD) { bestD = d; best = s; }
            }
            if (v.Parents.Length > 0 && by64.TryGetValue(v.Parents[0], out var p0) && e.Lo < info[p0].Ents.Length)
            {
                var pe = info[p0].Ents[e.Lo];
                float d = System.Numerics.Vector2.Distance(new(e.Pos.X, e.Pos.Y), new(pe.Pos.X, pe.Pos.Y));
                Add($"{multi} slot0 resolved");
                if (pe.Level > e.Level && pe.Level != 5) Add($"{multi} slot0 level ok");
                if (d <= MathF.Max(pe.ChildLod, 50f)) Add($"{multi} slot0 within childLod");
                pairs[$"{e.Level}->{pe.Level}"] = pairs.GetValueOrDefault($"{e.Level}->{pe.Level}") + 1;
            }
            else if (v.Parents.Length > 0) Add($"{multi} slot0 parent block not indexed or idx beyond");
            bool slot0ok = v.Parents.Length > 0 && by64.TryGetValue(v.Parents[0], out var q0) && e.Lo < info[q0].Ents.Length && info[q0].Ents[e.Lo] is var qe && qe.Level > e.Level && qe.Level != 5 && System.Numerics.Vector2.Distance(new(e.Pos.X, e.Pos.Y), new(qe.Pos.X, qe.Pos.Y)) <= MathF.Max(qe.ChildLod, 50f);
            if (multi == "multi") Add($"multi class {(slot0ok ? "slot0 plausible" : best >= 0 ? "only other slot plausible" : "none plausible")}");
            if (multi == "multi" && !slot0ok && best >= 0 && Volatile.Read(ref sampleCount) < 6)
            {
                sampleCount++;
                Console.WriteLine($"sample {blk.Name} ent lo {e.Lo} level {e.Level} arch {(lookup.Models.TryGetValue(e.Arch, out var am) ? am.Name : e.Arch.ToString("x"))} parents: " + string.Join(" | ", v.Parents.Select((p, s) => by64.TryGetValue(p, out var pb) ? $"[{s}] {pb.Name} n {info[pb].Ents.Length}" + (e.Lo < info[pb].Ents.Length ? $" lvl {info[pb].Ents[e.Lo].Level} d {System.Numerics.Vector2.Distance(new(e.Pos.X, e.Pos.Y), new(info[pb].Ents[e.Lo].Pos.X, info[pb].Ents[e.Lo].Pos.Y)):F0} cl {info[pb].Ents[e.Lo].ChildLod}" : "") : $"[{s}] ?")));
            }
            int pick = -1, candidates = 0;
            for (int s = 0; s < v.Parents.Length; s++)
                if (by64.TryGetValue(v.Parents[s], out var pb2) && e.Lo < info[pb2].Ents.Length && info[pb2].Ents[e.Lo].Level is var pl && pl > e.Level && pl != 5)
                {
                    candidates++;
                    if (pick < 0) pick = s;
                }
            if (pick < 0) Add($"{multi} RULE unresolved");
            else
            {
                var pe2 = info[by64[v.Parents[pick]]].Ents[e.Lo];
                float d2 = System.Numerics.Vector2.Distance(new(e.Pos.X, e.Pos.Y), new(pe2.Pos.X, pe2.Pos.Y));
                Add($"{multi} RULE resolved");
                if (candidates > 1) Add($"{multi} RULE ambiguous (several slots qualify)");
                if (d2 <= MathF.Max(pe2.ChildLod, 50f)) Add($"{multi} RULE resolved and within childLod");
            }
            if (best >= 0) Add($"{multi} plausible slot {Math.Min(best, 3)}");
            else Add($"{multi} no plausible slot");
        }
    foreach (var (k, val) in stat.OrderBy(kv => kv.Key)) Console.WriteLine($"  {k}: {val:N0}");
    Console.WriteLine("  level pairs child->parent (slot0): " + string.Join(" ", pairs.OrderByDescending(kv => kv.Value).Select(kv => $"{kv.Key}:{kv.Value:N0}")));
    long refs = info.Values.Sum(v => (long)v.Parents.Length), found = info.Values.Sum(v => (long)v.Parents.Count(by64.ContainsKey)), slot0 = info.Values.Count(v => v.Parents.Length > 0), slot0found = info.Values.Count(v => v.Parents.Length > 0 && by64.ContainsKey(v.Parents[0]));
    Console.WriteLine($"  parent block refs {refs:N0}, found {found:N0}; slot0 {slot0:N0} found {slot0found:N0}");
    return 0;
}

if (args is ["block-parents", var bpRoot, var bpName])
{
    var all = GameIndexer.LoadCached(bpRoot, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    var names = new Dictionary<ulong, IndexEntry>();
    var names32 = new Dictionary<uint, IndexEntry>();
    var loaded = new Dictionary<IndexEntry, RageForge.Core.World.MapPlacement?>();
    var blocks = all.Where(e => e.Tag is "mp" or "it").ToList();
    var cachePath = Path.Combine(Path.GetTempPath(), "rf_blocknames.bin");
    foreach (var g in blocks.GroupBy(b => b.Archive))
    {
        using var fs = RageResource.OpenShared(Path.Combine(bpRoot, g.Key));
        foreach (var blk in g)
        {
            try
            {
                var r = RageResource.Load(fs, blk.ToCarved(), withGfx: false);
                if (RageForge.Core.World.MapPlacement.ReadFields(r) is { } f && f.TryGetValue(0xd3593fa6, out var c))
                {
                    names.TryAdd(r.U64(c.Offset + 0x10), blk);
                    names32.TryAdd(r.U32(c.Offset + 0x08), blk);
                }
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException) { }
        }
    }
    var hit = all.First(e => e.Tag is "mp" or "it" && e.Name == bpName);
    var rr = RageResource.Load(Path.Combine(bpRoot, hit.Archive), hit.ToCarved(), withGfx: false);
    var ff = RageForge.Core.World.MapPlacement.ReadFields(rr)!;
    var order = ff.Keys.ToList();
    var (co, _) = ff[0xd3593fa6];
    Console.WriteLine($"{hit.Name}: name32 {rr.U32(co + 8):x8} name64 {rr.U64(co + 0x10):x16} bounds ({hit.Bounds.X:F0},{hit.Bounds.Y:F0}) r {hit.Bounds.W:F0}");
    Console.WriteLine($"  +0x18: {rr.U32(co + 0x18)} {rr.U32(co + 0x1c)} {rr.U32(co + 0x20)} | +0x58: {rr.U32(co + 0x58)} {rr.U16(co + 0x60)} {rr.U16(co + 0x62)} | fields order {string.Join(" ", order.Select(x => x.ToString("x")))}");
    var parents = ff.TryGetValue(0x4f, out var pf) ? Enumerable.Range(0, pf.Size / 8).Select(i => rr.U64(pf.Offset + 8 * i)).ToArray() : [];
    var parents32 = ff.TryGetValue(0x4a, out var p4) ? Enumerable.Range(0, p4.Size / 4).Select(i => rr.U32(p4.Offset + 4 * i)).ToArray() : [];
    var pblocks = new List<(IndexEntry? B, RageForge.Core.World.MapPlacement? M)>();
    for (int i = 0; i < parents.Length; i++)
    {
        names.TryGetValue(parents[i], out var b);
        if (b is null && i < parents32.Length) names32.TryGetValue(parents32[i], out b);
        var mp = b is null ? null : RageForge.Core.World.MapPlacement.Parse(RageResource.Load(Path.Combine(bpRoot, b.Archive), b.ToCarved(), withGfx: false));
        pblocks.Add((b, mp));
        Console.WriteLine($"  parent[{i}] {parents[i]:x16} / {(i < parents32.Length ? parents32[i].ToString("x8") : "-")} -> {b?.Name ?? "?"} {(b is null ? "" : $"({b.Bounds.X:F0},{b.Bounds.Y:F0}) r {b.Bounds.W:F0} ents {mp?.Entities.Count}")}");
    }
    var me = RageForge.Core.World.MapPlacement.Parse(rr)!;
    int shown = 0;
    foreach (var e in me.Entities)
    {
        int lo = e.Parent & 0xffff, hi = (e.Parent >> 16) & 0xffff;
        string nm = lookup.Models.TryGetValue(e.Archetype, out var m) ? m.Name : $"0x{e.Archetype:x8}";
        var cands = string.Join(" ", pblocks.Select((p, i) => p.M is { } mp && lo < mp.Entities.Count ? $"[{i}]{System.Numerics.Vector2.Distance(new(e.Position.X, e.Position.Y), new(mp.Entities[lo].Position.X, mp.Entities[lo].Position.Y)):F0}" : $"[{i}]-"));
        if (shown++ < 60) Console.WriteLine($"  {nm,-40} lo {lo,5} hi {hi,5} lod {e.LodDistance,5} pos ({e.Position.X:F0},{e.Position.Y:F0}) dist-to-candidates {cands}");
    }
    return 0;
}

if (args is ["lod-links3", var l3Root])
{
    var all = GameIndexer.LoadCached(l3Root, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    var info = new System.Collections.Concurrent.ConcurrentDictionary<IndexEntry, (ulong Name64, uint Name32, ulong[] Parents, uint[] Parents32, (System.Numerics.Vector3 Pos, uint Arch, int Lo, int Hi, int Level, float Lod, float ChildLod)[] Ents)>();
    Parallel.ForEach(all.Where(e => e.Tag is "mp" or "it").GroupBy(b => b.Archive), new ParallelOptions { MaxDegreeOfParallelism = 4 }, g =>
    {
        using var fs = RageResource.OpenShared(Path.Combine(l3Root, g.Key));
        foreach (var blk in g)
        {
            try
            {
                var r = RageResource.Load(fs, blk.ToCarved(), withGfx: false);
                if (RageForge.Core.World.MapPlacement.ReadFields(r) is not { } f || !f.TryGetValue(RageForge.Core.World.MapPlacement.EntitiesField, out var ent)) continue;
                ulong n64 = 0; uint n32 = 0;
                if (f.TryGetValue(0xd3593fa6, out var c)) { n64 = r.U64(c.Offset + 0x10); n32 = r.U32(c.Offset + 0x08); }
                var parents = f.TryGetValue(0x4f, out var pf) ? Enumerable.Range(0, pf.Size / 8).Select(i => r.U64(pf.Offset + 8 * i)).ToArray() : [];
                var parents32 = f.TryGetValue(0x4a, out var p4) ? Enumerable.Range(0, p4.Size / 4).Select(i => r.U32(p4.Offset + 4 * i)).ToArray() : [];
                var ents = new (System.Numerics.Vector3, uint, int, int, int, float, float)[ent.Size / 144];
                for (int k = 0; k < ents.Length; k++)
                {
                    int b0 = ent.Offset + k * 144;
                    ents[k] = (new System.Numerics.Vector3(r.F32(b0 + 0x38), r.F32(b0 + 0x3c), r.F32(b0 + 0x40)), r.U32(b0 + 0x44), r.U16(b0 + 0x5c), r.U16(b0 + 0x5e), r.Sys[b0 + 0x7e], r.F32(b0 + 0x60), r.F32(b0 + 0x64));
                }
                info[blk] = (n64, n32, parents, parents32, ents);
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException) { }
        }
    });
    var by64 = new Dictionary<ulong, List<IndexEntry>>();
    var by32 = new Dictionary<uint, List<IndexEntry>>();
    foreach (var (blk, v) in info)
    {
        if (v.Name64 != 0) { if (!by64.TryGetValue(v.Name64, out var l)) by64[v.Name64] = l = []; l.Add(blk); }
        if (v.Name32 != 0) { if (!by32.TryGetValue(v.Name32, out var l)) by32[v.Name32] = l = []; l.Add(blk); }
    }
    Console.WriteLine($"{info.Count} blocks; name64 distinct {by64.Count} (dup {by64.Values.Count(l => l.Count > 1)}), name32 distinct {by32.Count} (dup {by32.Values.Count(l => l.Count > 1)})");
    long p64 = 0, p64found = 0, p32 = 0, p32found = 0, sameCount = 0, multi = 0;
    foreach (var v in info.Values)
    {
        foreach (var p in v.Parents) { p64++; if (by64.ContainsKey(p)) p64found++; }
        foreach (var p in v.Parents32) { p32++; if (by32.ContainsKey(p)) p32found++; }
        if (v.Parents.Length == v.Parents32.Length) sameCount++;
        if (v.Parents.Length > 1) multi++;
    }
    Console.WriteLine($"parent refs u64 {p64:N0} found {p64found:N0}; u32 {p32:N0} found {p32found:N0}; blocks with equal list lengths {sameCount:N0}; multi-parent blocks {multi:N0}");
    var hiStats = new Dictionary<string, long>();
    foreach (var v in info.Values)
        foreach (var e in v.Ents)
        {
            string k = $"level {e.Level} lo {(e.Lo == 0xffff ? "none" : "set ")} hi {(e.Hi == 0xffff ? "ffff" : e.Hi < Math.Max(v.Parents.Length, v.Parents32.Length) ? "<P  " : ">=P ")}";
            hiStats[k] = hiStats.GetValueOrDefault(k) + 1;
        }
    foreach (var (k, v) in hiStats.OrderBy(kv => kv.Key)) Console.WriteLine($"  {k}: {v:N0}");
    int mode = int.Parse(Environment.GetEnvironmentVariable("L3_MODE") ?? "0");
    long linked = 0, close = 0, levelOk = 0, unresolved = 0, multiLinked = 0, multiTotal = 0;
    var fails = new Dictionary<string, long>();
    foreach (var (blk, v) in info)
        foreach (var e in v.Ents)
        {
            if (e.Lo == 0xffff) continue;
            bool isMulti = Math.Max(v.Parents.Length, v.Parents32.Length) > 1;
            if (isMulti) multiTotal++;
            IndexEntry? pb = null;
            int idx = e.Lo;
            string why = "";
            if (mode == 0)
            {
                int slot = e.Hi == 0xffff ? 0 : e.Hi;
                if (slot < v.Parents32.Length && by32.TryGetValue(v.Parents32[slot], out var l) && l.Count == 1) pb = l[0];
                else if (slot < v.Parents.Length && by64.TryGetValue(v.Parents[slot], out var l2) && l2.Count == 1) pb = l2[0];
                else why = slot >= Math.Max(v.Parents.Length, v.Parents32.Length) ? "slot beyond" : "block missing";
            }
            else
            {
                foreach (var p in v.Parents32)
                {
                    if (!by32.TryGetValue(p, out var l) || l.Count != 1) { why = "block missing"; break; }
                    var n = info[l[0]].Ents.Length;
                    if (idx < n) { pb = l[0]; break; }
                    idx -= n;
                }
                if (pb is null && why == "") why = "index beyond all";
            }
            if (pb is null) { unresolved++; fails[why] = fails.GetValueOrDefault(why) + 1; continue; }
            var pe = info[pb].Ents;
            if (idx >= pe.Length) { unresolved++; fails["index beyond"] = fails.GetValueOrDefault("index beyond") + 1; continue; }
            linked++;
            if (isMulti) multiLinked++;
            var p0 = pe[idx];
            float reach = (lookup.Radius(p0.Arch) ?? 50f) * 1.5f + 30f;
            if (System.Numerics.Vector2.Distance(new(e.Pos.X, e.Pos.Y), new(p0.Pos.X, p0.Pos.Y)) <= MathF.Max(reach, p0.ChildLod)) close++;
            if (p0.Level is >= 1 and <= 4 or 6 && (p0.Level > e.Level || e.Level == 0) && e.Level != 5) levelOk++;
        }
    Console.WriteLine($"mode {mode}: linked {linked:N0} close {close:N0} levelOk {levelOk:N0}; unresolved {unresolved:N0} ({string.Join(", ", fails.Select(kv => $"{kv.Key} {kv.Value:N0}"))}); multi-parent: {multiLinked:N0}/{multiTotal:N0}");
    return 0;
}

if (args is ["schema-dump", var sdmRoot, var sdmName])
{
    var all = GameIndexer.LoadCached(sdmRoot, GameIndexer.DefaultIndexDir);
    var hit = sdmName.Contains('@')
        ? all.First(e => e.Archive == sdmName.Split('@')[0] && e.Offset == Convert.ToUInt64(sdmName.Split('@')[1].Replace("0x", ""), 16))
        : all.First(e => e.Tag is "mp" or "it" && e.Name == sdmName);
    var r = RageResource.Load(Path.Combine(sdmRoot, hit.Archive), hit.ToCarved(), withGfx: false);
    Console.WriteLine($"{hit.Display} @{hit.Archive}@0x{hit.Offset:x}");
    foreach (var (h, f) in RageForge.Core.World.MapPlacement.ReadFields(r)!)
        Console.WriteLine($"  field 0x{h:x8} at 0x{f.Offset:x} size {f.Size}: " + string.Join(" ", Enumerable.Range(0, Math.Min(f.Size, 64) / 4).Select(i => $"{r.U32(f.Offset + 4 * i):x8}")));
    foreach (var s in RageForge.Core.World.PlacementSchema.Structs(r))
    {
        Console.WriteLine($"struct 0x{s.Name:x8} size 0x{s.Size:x} members {s.Members.Count}");
        foreach (var m in s.Members) Console.WriteLine($"    0x{m.Name:x8} +0x{m.Offset:x3} type 0x{m.Type:x8} ref 0x{m.Reference:x8}");
    }
    return 0;
}

if (args is ["tint-check", var tcRoot, var tcEvery, var tcModels])
{
    var all = GameIndexer.LoadCached(tcRoot, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    int every = int.Parse(tcEvery);
    var ents = new System.Collections.Concurrent.ConcurrentBag<(uint Arch, uint Tint, int Offset)>();
    Parallel.ForEach(all.Where(e => e.Tag is "mp" or "it").Where((_, i) => i % every == 0).GroupBy(b => b.Archive), new ParallelOptions { MaxDegreeOfParallelism = 4 }, g =>
    {
        using var fs = RageResource.OpenShared(Path.Combine(tcRoot, g.Key));
        foreach (var blk in g)
        {
            try
            {
                var r = RageResource.Load(fs, blk.ToCarved(), withGfx: false);
                if (RageForge.Core.World.MapPlacement.ReadFields(r) is not { } f || !f.TryGetValue(RageForge.Core.World.MapPlacement.EntitiesField, out var ent)) continue;
                for (int k = 0; k < ent.Size / 0x90; k++)
                {
                    int b = ent.Offset + k * 0x90;
                    for (int o = 0x68; o <= 0x82; o += 1)
                        if (o is 0x70 or 0x74 or 0x78 or 0x7d or 0x80 or 0x81)
                            ents.Add((r.U32(b + 0x44), o is 0x70 or 0x74 or 0x78 ? r.U32(b + o) : r.Sys[b + o], o));
                }
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException) { }
        }
    });
    var tinted = ents.Where(x => x.Offset == 0x70).GroupBy(x => x.Arch).OrderByDescending(g => g.Count(x => x.Tint != 0)).Take(int.Parse(tcModels)).Select(g => g.Key).ToList();
    var rowsOf = new System.Collections.Concurrent.ConcurrentDictionary<uint, int>();
    Parallel.ForEach(tinted, new ParallelOptions { MaxDegreeOfParallelism = 4 }, h =>
    {
        if (!lookup.Models.TryGetValue(h, out var m)) return;
        try
        {
            var meshes = Drawable.ExtractMeshes(RageResource.Load(Path.Combine(tcRoot, m.Entry.Archive), m.Entry.ToCarved(), withGfx: true), null, m.Drawable);
            var pals = meshes.Where(x => x.Tint is not null).Select(x => x.Tint!.Rows).ToList();
            rowsOf[h] = pals.Count == 0 ? 0 : Environment.GetEnvironmentVariable("TC_MAX") == "1" ? pals.Max() : pals.Min();
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException or NullReferenceException) { }
    });
    Console.WriteLine($"{ents.Count / 6:N0} entities sampled, {rowsOf.Count} models loaded, {rowsOf.Count(kv => kv.Value > 0)} with a palette");
    foreach (var off in new[] { 0x70, 0x74, 0x78, 0x7d, 0x80, 0x81 })
    {
        long pal = 0, palNonZero = 0, below = 0, noPal = 0, noPalNonZero = 0;
        var over = new List<string>();
        foreach (var x in ents.Where(x => x.Offset == off && rowsOf.ContainsKey(x.Arch)))
        {
            int rows = rowsOf[x.Arch];
            if (rows == 0) { noPal++; if (x.Tint != 0) noPalNonZero++; continue; }
            pal++;
            if (x.Tint != 0) palNonZero++;
            if (x.Tint < rows) below++;
            else if (over.Count < 6) over.Add($"{lookup.Models[x.Arch].Name} value {x.Tint} rows {rows}");
        }
        Console.WriteLine($"+0x{off:x2}: palette models: {pal:N0} entities, non-zero {palNonZero:N0} ({100.0 * palNonZero / Math.Max(1, pal):F1}%), below row count {below:N0} ({100.0 * below / Math.Max(1, pal):F2}%); no-palette models: {noPal:N0} entities, non-zero {noPalNonZero:N0}");
        foreach (var o in over) Console.WriteLine("    over: " + o);
    }
    var rowHist = rowsOf.Values.Where(v => v > 0).GroupBy(v => v).OrderBy(g => g.Key).Select(g => $"{g.Key}:{g.Count()}");
    Console.WriteLine("palette rows per model: " + string.Join(" ", rowHist));
    return 0;
}

if (args is ["entity-schema", var esRoot])
{
    var all = GameIndexer.LoadCached(esRoot, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    var layouts = new System.Collections.Concurrent.ConcurrentDictionary<string, long>();
    var tintValues = new System.Collections.Concurrent.ConcurrentDictionary<uint, long>();
    var lodVsName = new System.Collections.Concurrent.ConcurrentDictionary<string, long>();
    var enumNames = new System.Collections.Concurrent.ConcurrentDictionary<string, long>();
    long blocks = 0, noSchema = 0;
    Parallel.ForEach(all.Where(e => e.Tag is "mp" or "it").GroupBy(b => b.Archive), new ParallelOptions { MaxDegreeOfParallelism = 4 }, g =>
    {
        using var fs = RageResource.OpenShared(Path.Combine(esRoot, g.Key));
        foreach (var blk in g)
        {
            try
            {
                var r = RageResource.Load(fs, blk.ToCarved(), withGfx: false);
                if (RageForge.Core.World.MapPlacement.ReadFields(r) is not { } f || !f.TryGetValue(RageForge.Core.World.MapPlacement.EntitiesField, out var ent)) continue;
                Interlocked.Increment(ref blocks);
                var st = RageForge.Core.World.PlacementSchema.Struct(r, RageForge.Core.World.MapPlacement.EntitiesField);
                if (st is null) { Interlocked.Increment(ref noSchema); continue; }
                string layout = $"size 0x{st.Size:x} n {st.Members.Count} tint {st.OffsetOf(0x3c852527)?.ToString("x") ?? "-"} lod {st.OffsetOf(0x6c8f1715)?.ToString("x") ?? "-"} pri {st.OffsetOf(0x2691f019)?.ToString("x") ?? "-"} parent {st.OffsetOf(0xd89231bd)?.ToString("x") ?? "-"}";
                layouts.AddOrUpdate(layout, 1, (_, v) => v + 1);
                foreach (var en in RageForge.Core.World.PlacementSchema.Enums(r))
                    enumNames.AddOrUpdate($"0x{en.Name:x8}: " + string.Join(",", en.Values.OrderBy(kv => kv.Value).Select(kv => $"{kv.Value}={kv.Key:x8}")), 1, (_, v) => v + 1);
                int to = st.OffsetOf(0x3c852527) ?? 0x70, lo = st.OffsetOf(0x6c8f1715) ?? 0x7e;
                for (int k = 0; k < ent.Size / 0x90; k++)
                {
                    int b = ent.Offset + k * 0x90;
                    tintValues.AddOrUpdate(r.U32(b + to), 1, (_, v) => v + 1);
                    uint arch = r.U32(b + 0x44);
                    string nm = lookup.Models.TryGetValue(arch, out var m) ? m.Name.ToLowerInvariant() : "";
                    string kind = nm.Length == 0 ? "unknown" : nm.Contains("slod4") ? "slod4" : nm.Contains("slod3") ? "slod3" : nm.Contains("slod2") ? "slod2" : nm.Contains("slod") ? "slod1" : nm.Contains("_lod") || nm.StartsWith("lod_") ? "lod" : "plain";
                    bool child = r.F32(b + 0x64) > 0;
                    lodVsName.AddOrUpdate($"lodLevel {r.Sys[b + lo]} name {kind,-7} child {(child ? 1 : 0)} parent {(r.U16(b + 0x5c) == 0xffff ? "none" : "set")}", 1, (_, v) => v + 1);
                }
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException) { }
        }
    });
    Console.WriteLine($"{blocks:N0} blocks, {noSchema:N0} without entity schema");
    foreach (var (k, v) in layouts.OrderByDescending(kv => kv.Value)) Console.WriteLine($"  layout {k}: {v:N0}");
    foreach (var (k, v) in enumNames.OrderByDescending(kv => kv.Value).Take(10)) Console.WriteLine($"  enum {k}: {v:N0}");
    long total = tintValues.Values.Sum();
    Console.WriteLine($"tint values over {total:N0} entities: " + string.Join(" ", tintValues.OrderBy(kv => kv.Key).Take(40).Select(kv => $"{kv.Key}:{kv.Value:N0}")));
    foreach (var (k, v) in lodVsName.OrderBy(kv => kv.Key)) Console.WriteLine($"  {k}: {v:N0}");
    return 0;
}

if (args is ["lod-levels", var lvRoot, var lvTake])
{
    var all = GameIndexer.LoadCached(lvRoot, GameIndexer.DefaultIndexDir);
    int n = 0;
    long allV = 0, lod0V = 0;
    foreach (var e in all.Where(e => e.Tag == "dr" && e.Children is null).Where((_, i) => i % 97 == 0).Take(int.Parse(lvTake)))
    {
        try
        {
            var r = RageResource.Load(Path.Combine(lvRoot, e.Archive), e.ToCarved(), withGfx: true);
            int? drRoot = Enumerable.Range(0, 64).Select(k => k * 16).Cast<int?>().FirstOrDefault(o => DrawableTree.IsDrawable(r, o!.Value));
            var levels = Enumerable.Range(0, 4).Select(l => drRoot is { } d ? DrawableTree.GeometryStructs(r, d, l)?.Count ?? 0 : -1).ToArray();
            var everything = Drawable.ExtractMeshes(r);
            var only = drRoot is { } dd ? Drawable.ExtractMeshes(r, null, dd) : everything;
            long va = everything.Sum(m => (long)m.Positions.Count), vo = only.Sum(m => (long)m.Positions.Count);
            allV += va; lod0V += vo; n++;
            Console.WriteLine($"{e.Name,-40} root {drRoot?.ToString("x") ?? "-"} geoms/lod {string.Join(",", levels)}  all {everything.Count} meshes {va} v   lod0 {only.Count} meshes {vo} v");
        }
        catch (Exception ex) { Console.WriteLine($"{e.Name} {ex.GetType().Name}"); }
    }
    Console.WriteLine($"{n} files: all {allV:N0} vertices, lod0 {lod0V:N0} vertices");
    return 0;
}

if (args is ["lod-dict", var ldRoot, var ldTake])
{
    var all = GameIndexer.LoadCached(ldRoot, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    var placed = new HashSet<IndexEntry>(lookup.Models.Values.Where(m => m.Drawable is not null).Select(m => m.Entry));
    long[] v = new long[4]; int[] has = new int[4]; int drawables = 0;
    foreach (var e in placed.Where((_, i) => i % 211 == 0).Take(int.Parse(ldTake)))
    {
        try
        {
            var r = RageResource.Load(Path.Combine(ldRoot, e.Archive), e.ToCarved(), withGfx: true);
            var bufs = MeshBlob.FindBuffers(r);
            var geoms = Geometries.Find(r, bufs);
            foreach (var (_, d) in DrawableTree.Dictionary(r) ?? [])
            {
                drawables++;
                for (int l = 0; l < 4; l++)
                {
                    if (DrawableTree.GeometryStructs(r, d, l) is not { } set) continue;
                    has[l]++;
                    v[l] += geoms.Where(g => set.Contains((int)g.RecordOff - 8)).Sum(g => (long)(bufs[g.VertexBuffer].MeshBlob?.VertexCount ?? 0));
                }
            }
        }
        catch (Exception ex) { Console.WriteLine($"{e.Name} {ex.GetType().Name} {ex.Message}"); }
    }
    Console.WriteLine($"{drawables} drawables; with lod0..3: {string.Join(",", has)}; vertices lod0..3: {string.Join(",", v.Select(x => x.ToString("N0")))}");
    return 0;
}

if (args is ["index-grep", var igRoot, var igNeedle, ..])
{
    int take = args.Length >= 4 && int.TryParse(args[3], out var igTake) ? igTake : 200;
    var all = GameIndexer.LoadCached(igRoot, GameIndexer.DefaultIndexDir);
    var hits = all
        .Where(e => e.Name.Contains(igNeedle, StringComparison.OrdinalIgnoreCase)
            || e.Archive.Contains(igNeedle, StringComparison.OrdinalIgnoreCase)
            || e.Sub.Contains(igNeedle, StringComparison.OrdinalIgnoreCase))
        .OrderByDescending(e => e.Size)
        .Take(take)
        .ToList();
    Console.WriteLine($"{hits.Count:N0} match(es) (of {all.Count:N0} indexed):");
    foreach (var e in hits)
        Console.WriteLine($"  {e.Name,-48} {e.Category,-14} {e.Kind,-10} {e.Size,10:N0}  {e.Archive}@0x{e.Offset:x}  sub={e.Sub} tag={e.Tag}");
    return 0;
}

if (args is ["awc-survey", var awcRoot, var awcNeedle, ..])
{
    int take = args.Length >= 4 && int.TryParse(args[3], out var awcTake) ? awcTake : 200;
    int dumpBanks = args.Length >= 5 && int.TryParse(args[4], out var awcDump) ? awcDump : 12;
    ulong minBytes = args.Length >= 6 && ulong.TryParse(args[5], out var awcMinMb) ? awcMinMb * (1UL << 20) : 0;
    ulong maxBytes = args.Length >= 7 && ulong.TryParse(args[6], out var awcMaxMb) ? awcMaxMb * (1UL << 20) : ulong.MaxValue;
    var all = GameIndexer.LoadCached(awcRoot, GameIndexer.DefaultIndexDir);
    var entries = all
        .Where(e => e.Kind == ResourceKind.Audio)
        .Where(e => e.Size >= minBytes && e.Size <= maxBytes)
        .Where(e => awcNeedle == "*" || e.Name.Contains(awcNeedle, StringComparison.OrdinalIgnoreCase)
            || e.Archive.Contains(awcNeedle, StringComparison.OrdinalIgnoreCase))
        .OrderByDescending(e => e.Size)
        .Take(take)
        .ToList();
    Console.WriteLine($"surveying {entries.Count:N0} audio entr{(entries.Count == 1 ? "y" : "ies")} matching '{awcNeedle}'");
    var tagCounts = new SortedDictionary<byte, int>();
    var tagSizes = new SortedDictionary<byte, (int Min, int Max, long Total)>();
    var tagSamples = new SortedDictionary<byte, string>();
    var banks = new List<(IndexEntry Entry, RageForge.Core.Audio.AwcFile Awc)>();
    foreach (var e in entries)
    {
        byte[] header;
        try
        {
            header = ReadAwcHeader(awcRoot, e);
        }
        catch
        {
            continue;
        }
        if (RageForge.Core.Audio.AwcFile.Parse(header, (long)e.Size) is not { } awc)
            continue;
        banks.Add((e, awc));
        foreach (var c in awc.Streams.SelectMany(s => s).Where(c => c.Tag != RageForge.Core.Audio.AwcFile.TagData))
        {
            tagCounts[c.Tag] = tagCounts.GetValueOrDefault(c.Tag) + 1;
            var prev = tagSizes.GetValueOrDefault(c.Tag, (int.MaxValue, 0, 0));
            tagSizes[c.Tag] = (Math.Min(prev.Min, c.Size), Math.Max(prev.Max, c.Size), prev.Total + c.Size);
            tagSamples.TryAdd(c.Tag, $"{e.Name} stream chunk off 0x{c.Offset:x} size {c.Size}");
        }
    }
    Console.WriteLine($"parsed {banks.Count:N0} AWC header(s)");
    Console.WriteLine("distinct non-data chunk tags:");
    foreach (var (tag, count) in tagCounts)
    {
        var size = tagSizes[tag];
        Console.WriteLine($"  0x{tag:x2}  count {count,6:N0}  size min {size.Min,6} max {size.Max,7} total {size.Total,12:N0}  e.g. {tagSamples[tag]}");
    }

    foreach (var (entry, awc) in banks.Take(dumpBanks))
    {
        Console.WriteLine($"\nBANK {entry.Name}  {entry.Size:N0} bytes  flags 0x{awc.Flags:x4}  streams {awc.Streams.Count}");
        byte[]? full = null;
        if (entry.IsRaw && entry.Size <= 64UL * 1024 * 1024)
        {
            try { full = RageResource.ReadAll(Path.Combine(awcRoot, entry.Archive), entry.ToCarved()); } catch { }
        }
        foreach (var (chunks, si) in awc.Streams.Select((c, i) => (c, i)))
        {
            foreach (var c in chunks.Where(c => c.Tag != RageForge.Core.Audio.AwcFile.TagData))
            {
                Console.Write($"  s{si} tag 0x{c.Tag:x2} off 0x{c.Offset:x8} size {c.Size,7}");
                if (full is not null && c.Offset >= 0 && (long)c.Offset + Math.Min(c.Size, 128) <= full.Length)
                {
                    var span = full.AsSpan(c.Offset, Math.Min(c.Size, 128));
                    Console.Write("  " + Convert.ToHexString(span));
                    if (span.Length >= 4)
                    {
                        var words = new List<string>();
                        for (int k = 0; k < 8 && (k * 4) + 4 <= span.Length; k++)
                            words.Add(BinaryPrimitives.ReadUInt32LittleEndian(span[(k * 4)..]).ToString("x8"));
                        Console.Write($"  u32[0..] {string.Join(",", words)}");
                    }
                }
                Console.WriteLine();
            }
        }
    }
    return 0;
}

if (args is ["config-survey", var csRoot, var csNeedle, ..])
{
    int take = args.Length >= 4 && int.TryParse(args[3], out var csTake) ? csTake : 200;
    int show = args.Length >= 5 && int.TryParse(args[4], out var csShow) ? csShow : 30;
    var all = GameIndexer.LoadCached(csRoot, GameIndexer.DefaultIndexDir);
    var entries = all
        .Where(e => e.Category == AssetCategory.Binary)
        .Where(e => csNeedle == "*" || e.Name.Contains(csNeedle, StringComparison.OrdinalIgnoreCase)
            || e.Archive.Contains(csNeedle, StringComparison.OrdinalIgnoreCase))
        .OrderByDescending(e => e.Size)
        .Take(take)
        .ToList();
    Console.WriteLine($"surveying {entries.Count:N0} binary entr{(entries.Count == 1 ? "y" : "ies")} matching '{csNeedle}'");
    int parsed = 0, records = 0;
    var kinds = new SortedDictionary<byte, int>();
    var kindSamples = new SortedDictionary<byte, string>();
    var kindHex = new SortedDictionary<byte, string>();
    foreach (var e in entries)
    {
        byte[] data;
        try
        {
            data = RageResource.ReadAll(Path.Combine(csRoot, e.Archive), e.ToCarved());
        }
        catch
        {
            continue;
        }
        if (!RageForge.Core.Audio.RadioMetadata.TryParseIndexedConfig(data, out var recs))
            continue;
        parsed++;
        records += recs.Count;
        Console.WriteLine($"  {e.Name,-48} {e.Size,10:N0}  records {recs.Count,6:N0}  kinds {string.Join(",", recs.GroupBy(r => r.Kind).OrderBy(g => g.Key).Select(g => $"0x{g.Key:x2}:{g.Count()}"))}");
        foreach (var r in recs)
        {
            kinds[r.Kind] = kinds.GetValueOrDefault(r.Kind) + 1;
            if (kindSamples.TryAdd(r.Kind, e.Name))
            {
                int len = Math.Min(r.Length, 96);
                kindHex[r.Kind] = Convert.ToHexString(data.AsSpan(r.DataOffset, len));
            }
        }
    }
    Console.WriteLine($"\nparsed {parsed:N0} indexed config blob(s), {records:N0} record(s)");
    foreach (var (kind, count) in kinds)
        Console.WriteLine($"  kind 0x{kind:x2} ({kind,3}) count {count,7:N0}  sample blob {kindSamples[kind]}  first bytes {kindHex[kind]}");
    return 0;
}

static byte[] ReadAwcHeader(string root, IndexEntry e)
{
    var path = Path.Combine(root, e.Archive);
    if (!e.IsRaw)
        return e.Size > 64UL * 1024 * 1024 ? [] : RageResource.ReadAll(path, e.ToCarved());
    using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 16);
    long remaining = Math.Max(0, fs.Length - (long)e.Offset);
    int want = (int)Math.Min(Math.Min(1UL << 20, e.Size), (ulong)remaining);
    if (want < 16) return [];
    fs.Position = (long)e.Offset;
    var buffer = new byte[want];
    int total = 0;
    while (total < want)
    {
        int n = fs.Read(buffer, total, want - total);
        if (n <= 0) break;
        total += n;
    }
    return total == want ? buffer : buffer[..total];
}

if (args is ["awc-offset", var aoRoot, var aoArchive, var aoOffset, ..])
{
    string offsetText = aoOffset.StartsWith("0x", StringComparison.OrdinalIgnoreCase) ? aoOffset[2..] : aoOffset;
    if (!ulong.TryParse(offsetText, System.Globalization.NumberStyles.HexNumber, null, out ulong aoOff))
    {
        Console.Error.WriteLine("offset must be hex");
        return 1;
    }
    string archivePath = Path.Combine(aoRoot, aoArchive);
    using var fs = new FileStream(archivePath, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 16);
    long remaining = fs.Length - (long)aoOff;
    int want = (int)Math.Min(1UL << 20, (ulong)remaining);
    if (want < 16) { Console.WriteLine("past end"); return 1; }
    fs.Position = (long)aoOff;
    var header = new byte[want];
    int got = 0;
    while (got < want)
    {
        int n = fs.Read(header, got, want - got);
        if (n <= 0) break;
        got += n;
    }
    if (RageForge.Core.Audio.AwcFile.Parse(header.AsSpan(0, got), remaining) is not { } awc)
    {
        Console.WriteLine("not an AWC at this offset");
        return 1;
    }
    Console.WriteLine($"AWC at 0x{aoOff:x}: flags 0x{awc.Flags:x4} streams {awc.Streams.Count} extent 0x{awc.Extent:x} file remaining {remaining:N0}");
    Console.WriteLine("  ids " + string.Join(",", RageForge.Core.Audio.AwcFile.ReadStreamIds(header.AsSpan(0, got)).Select(id => $"0x{id:x}")));
    foreach (var (chunks, si) in awc.Streams.Select((c, i) => (c, i)))
    {
        foreach (var c in chunks)
        {
            if (c.Tag == RageForge.Core.Audio.AwcFile.TagData) continue;
            Console.Write($"  s{si} tag 0x{c.Tag:x2} off 0x{c.Offset:x} size {c.Size,7}");
            if (c.Size <= 4096 && (long)aoOff + c.Offset + c.Size <= fs.Length)
            {
                fs.Position = (long)aoOff + c.Offset;
                var payload = new byte[c.Size];
                int pn = 0;
                while (pn < payload.Length)
                {
                    int n = fs.Read(payload, pn, payload.Length - pn);
                    if (n <= 0) break;
                    pn += n;
                }
                Console.Write("  " + Convert.ToHexString(payload.AsSpan(0, Math.Min(pn, 128))));
                if (pn >= 4)
                {
                    var words = new List<string>();
                    for (int k = 0; k < 8 && (k * 4) + 4 <= pn; k++)
                        words.Add(BinaryPrimitives.ReadUInt32LittleEndian(payload.AsSpan(k * 4)).ToString("x8"));
                    Console.Write($"  u32 {string.Join(",", words)}");
                }
            }
            Console.WriteLine();
        }
    }
    return 0;
}

if (args is ["awc-at", var aaRoot, var aaArchive, var aaOffset, ..])
{
    string offsetText = aaOffset.StartsWith("0x", StringComparison.OrdinalIgnoreCase) ? aaOffset[2..] : aaOffset;
    if (!ulong.TryParse(offsetText, System.Globalization.NumberStyles.HexNumber, null, out ulong aaOff))
    {
        Console.Error.WriteLine("offset must be hex");
        return 1;
    }
    var all = GameIndexer.LoadCached(aaRoot, GameIndexer.DefaultIndexDir);
    var e = all.FirstOrDefault(x => x.Archive.Equals(aaArchive, StringComparison.OrdinalIgnoreCase) && x.Offset == aaOff);
    bool exact = e is not null;
    e ??= all.Where(x => x.Archive.Equals(aaArchive, StringComparison.OrdinalIgnoreCase)
            && x.Offset <= aaOff && x.Offset + x.Size > aaOff)
        .OrderBy(x => x.Size)
        .FirstOrDefault();
    if (e is null)
    {
        Console.WriteLine("entry not found");
        return 1;
    }
    Console.WriteLine($"{(exact ? "entry" : "containing entry")}: {e.Name}  {e.Size:N0} bytes  {e.Archive}@0x{e.Offset:x}  target +0x{aaOff - e.Offset:x}  streams {e.Streams.Length} raw {e.IsRaw}");
    byte[] data;
    try { data = RageResource.ReadAll(Path.Combine(aaRoot, e.Archive), e.ToCarved()); }
    catch (Exception ex) { Console.WriteLine($"read failed: {ex.Message}"); return 1; }
    DumpAwc(data, $"{e.Name}@0x{e.Offset:x}", 0);
    return 0;
}

static void DumpAwc(byte[] data, string label, int depth)
{
    if (!RageForge.Core.Audio.AwcFile.HasMagic(data))
    {
        Console.WriteLine($"{new string(' ', depth * 2)}{label}: not ADAT");
        return;
    }
    if (RageForge.Core.Audio.AwcFile.Parse(data, data.Length) is not { } awc)
    {
        Console.WriteLine($"{new string(' ', depth * 2)}{label}: ADAT header parse failed ({data.Length:N0} bytes)");
        return;
    }
    Console.WriteLine($"{new string(' ', depth * 2)}{label}: flags 0x{awc.Flags:x4} streams {awc.Streams.Count} extent 0x{awc.Extent:x}");
    foreach (var (chunks, si) in awc.Streams.Select((c, i) => (c, i)))
    {
        foreach (var c in chunks)
        {
            Console.Write($"{new string(' ', depth * 2)}  s{si} tag 0x{c.Tag:x2} off 0x{c.Offset:x} size {c.Size,7}");
            if (c.Offset >= 0 && c.Offset + c.Size <= data.Length && c.Size <= 256)
            {
                var span = data.AsSpan(c.Offset, c.Size);
                Console.Write("  " + Convert.ToHexString(span));
                if (span.Length >= 4)
                {
                    var words = new List<string>();
                    for (int k = 0; k < 8 && (k * 4) + 4 <= span.Length; k++)
                        words.Add(BinaryPrimitives.ReadUInt32LittleEndian(span[(k * 4)..]).ToString("x8"));
                    Console.Write($"  u32 {string.Join(",", words)}");
                }
            }
            Console.WriteLine();
        }
    }

    for (int i = 0; i + 4 <= data.Length; i += 0x1000)
    {
        if (data[i] != (byte)'A' || data[i + 1] != (byte)'D' || data[i + 2] != (byte)'A' || data[i + 3] != (byte)'T')
            continue;
        if (i == 0) continue;
        var nested = data.AsSpan(i);
        if (!RageForge.Core.Audio.AwcFile.HasMagic(nested)) continue;
        DumpAwc(nested.ToArray(), $"nested@0x{i:x}", depth + 1);
        break;
    }
}

if (args is ["awc-multi", var amRoot, var amTake])
{
    var all = GameIndexer.LoadCached(amRoot, GameIndexer.DefaultIndexDir);
    int found = 0, scanned = 0;
    foreach (var e in all.Where(e => e.Kind == ResourceKind.Audio))
    {
        if (found >= int.Parse(amTake)) break;
        var carved = e.ToCarved();
        byte[] head;
        try
        {
            using var f = RageResource.OpenShared(Path.Combine(amRoot, e.Archive));
            if (carved.IsRaw) { head = new byte[16]; f.Position = (long)carved.Offset; f.ReadExactly(head); }
            else head = RageResource.ReadStream(f, carved.Streams[0]);
        }
        catch (Exception ex) { if (scanned++ < 2) Console.WriteLine(ex.GetType().Name + " " + ex.Message); continue; }
        scanned++;
        if (head.Length < 8 || (BitConverter.ToUInt16(head, 6) & 4) == 0) continue;
        found++;
        var data = RageResource.ReadAll(Path.Combine(amRoot, e.Archive), carved);
        var awc = RageForge.Core.Audio.AwcFile.Parse(data, data.Length)!;
        var tracks = RageForge.Core.Audio.AwcDecoder.Decode(data);
        Console.WriteLine($"{e.Display} flags 0x{awc.Flags:x4} tracks {string.Join(",", tracks.Take(6).Select(t => $"{t.Channels}ch {t.Seconds:F1}s @{t.SampleRate}"))}");
        foreach (var c in awc.Streams.SelectMany(x => x).Where(c => c.Tag == RageForge.Core.Audio.AwcFile.TagStreamFormat).Take(1))
            for (int k = 0; k < Math.Min(4, (c.Size - 12) / 16); k++)
                Console.WriteLine("   ch " + Convert.ToHexString(data.AsSpan(c.Offset + 12 + k * 16, 16)));
    }
    Console.WriteLine($"scanned {scanned}");
    return 0;
}

if (args is ["awc-info", var aiRoot, var aiTake])
{
    var all = GameIndexer.LoadCached(aiRoot, GameIndexer.DefaultIndexDir);
    var tagStats = new Dictionary<byte, int>();
    foreach (var e in all.Where(e => e.Kind == ResourceKind.Audio).Take(int.Parse(aiTake)))
    {
        byte[] data;
        try { data = RageResource.ReadAll(Path.Combine(aiRoot, e.Archive), e.ToCarved()); } catch { continue; }
        if (RageForge.Core.Audio.AwcFile.Parse(data, data.Length) is not { } awc) continue;
        var tracks = RageForge.Core.Audio.AwcDecoder.Decode(data);
        Console.WriteLine($"{e.Display} flags 0x{awc.Flags:x4} streams {awc.Streams.Count} decoded {string.Join(",", tracks.Take(4).Select(t => $"{t.Channels}ch {t.Samples.Length / t.Channels}smp @{t.SampleRate}"))}");
        foreach (var chunks in awc.Streams.Take(3))
            foreach (var c in chunks.Where(c => c.Tag != RageForge.Core.Audio.AwcFile.TagData))
            {
                tagStats[c.Tag] = tagStats.GetValueOrDefault(c.Tag) + 1;
                var hex = Convert.ToHexString(data.AsSpan(c.Offset, Math.Min(c.Size, 48)));
                Console.WriteLine($"   tag 0x{c.Tag:x2} size {c.Size,6} {hex}");
            }
    }
    Console.WriteLine(string.Join(" ", tagStats.Select(kv => $"0x{kv.Key:x2}:{kv.Value}")));
    return 0;
}

if (args is ["area-stats", var asRoot, var asPlace, var asRadius])
{
    var all = GameIndexer.LoadCached(asRoot, GameIndexer.DefaultIndexDir);
    var place = all.First(e => e.Tag == "mp" && e.Name == asPlace);
    float radius = float.Parse(asRadius, System.Globalization.CultureInfo.InvariantCulture);
    var blocks = all.Where(e => e.Tag == "mp" && e.HasBounds && e.Bounds.W <= 1500f
        && System.Numerics.Vector2.Distance(new(e.Bounds.X, e.Bounds.Y), new(place.Bounds.X, place.Bounds.Y)) <= radius + MathF.Min(e.Bounds.W, 150f)).ToList();
    var entries = ModelLookup.Build(all).Models;
    var ents = new List<RageForge.Core.World.MapEntity>();
    foreach (var b in blocks)
        if (RageForge.Core.World.MapPlacement.Parse(RageResource.Load(Path.Combine(asRoot, b.Archive), b.ToCarved(), withGfx: false)) is { } mp)
            ents.AddRange(mp.Entities.Where(x => !(entries.TryGetValue(x.Archetype, out var m) && (m.Name.Contains("_lod") || m.Name.Contains("slod")))));
    var catalog = TextureCatalog.Build(asRoot).Resized(128, 160L << 20);
    long before = GC.GetTotalMemory(true);
    var scene = RageForge.Core.World.Scene.Build(ents, entries, asRoot, catalog);
    long after = GC.GetTotalMemory(true);
    var meshes = scene.Models.SelectMany(m => m.Meshes).ToList();
    long vtx = meshes.Sum(m => (long)m.Positions.Count), idx = meshes.Sum(m => (long)m.Indices.Count);
    var texs = meshes.Select(m => m.Texture).Concat(meshes.Select(m => m.NormalMap)).Where(t => t is not null).Select(t => t!.Value).ToList();
    Console.WriteLine($"{blocks.Count} blocks, {ents.Count} entities, {scene.Models.Count} models, {meshes.Count} meshes, {vtx:N0} vertices, {idx / 3:N0} triangles");
    Console.WriteLine($"managed after build: {(after - before) >> 20} MB, process working set {Environment.WorkingSet >> 20} MB");
    Console.WriteLine($"GPU geometry: {(vtx * 32 + idx * 4) >> 20} MB; textures refs {texs.Count} = {texs.Sum(t => (long)t.Rgba.Length) >> 20} MB, unique {texs.Select(t => t.Rgba).Distinct().Count()} = {texs.Select(t => t.Rgba).Distinct().Sum(a => (long)a.Length) >> 20} MB");
    var magenta = new Dictionary<string, int>();
    foreach (var m in meshes.Where(m => m.Texture is not null))
    {
        var rgba = m.Texture!.Value.Rgba;
        int n = rgba.Length / 4, hits = 0, transparent = 0;
        for (int i = 0; i < n; i++)
        {
            if (rgba[4 * i] > 200 && rgba[4 * i + 1] < 60 && rgba[4 * i + 2] > 200) hits++;
            if (rgba[4 * i + 3] < 128) transparent++;
        }
        if (hits * 20 < n) continue;
        string key = $"pass {m.Pass} cutout {m.TextureCutout} transparent>50% {transparent * 2 > n}";
        magenta[key] = magenta.GetValueOrDefault(key) + 1;
    }
    long bv = scene.Batches.Sum(b => (long)b.Vertices.Length / 8), bi = scene.Batches.Sum(b => (long)b.Indices.Length);
    var grp = scene.InstanceGroups;
    var instModels = grp.Select(g => g.Model).Distinct().ToList();
    Console.WriteLine($"instance groups {grp.Count} over {instModels.Count} models; draws if all visible: {grp.Sum(g => (long)scene.Models[g.Model].Meshes.Count)}; batches small/total {scene.Batches.Count(b => b.Small)}/{scene.Batches.Count}");
    foreach (var m in instModels.OrderByDescending(i => scene.Models[i].Meshes.Count).Take(5))
        Console.WriteLine($"   {scene.Models[m].Name}: {scene.Models[m].Meshes.Count} meshes, {grp.Where(g => g.Model == m).Sum(g => g.Transforms.Length)} instances");
    Console.WriteLine($"batches {scene.Batches.Count}: {bv:N0} vertices ({bv * 32 >> 20} MB), {bi / 3:N0} triangles ({bi * 4 >> 20} MB indices), small {scene.Batches.Count(b => b.Small)}");
    Console.WriteLine("meshes whose texture is >5% magenta:");
    foreach (var kv in magenta.OrderByDescending(k => k.Value)) Console.WriteLine($"  {kv.Value,5}  {kv.Key}");
    return 0;
}

if (args is ["load-profile", var lpRoot, var lpPlace, var lpRadius])
{
    var all = GameIndexer.LoadCached(lpRoot, GameIndexer.DefaultIndexDir);
    var place = all.First(e => e.Tag == "mp" && e.Name == lpPlace);
    float radius = float.Parse(lpRadius, System.Globalization.CultureInfo.InvariantCulture);
    var entries = ModelLookup.Build(all).Models;
    var sw = System.Diagnostics.Stopwatch.StartNew();
    var blocks = all.Where(e => e.Tag == "mp" && e.HasBounds && e.Bounds.W <= 1500f
        && System.Numerics.Vector2.Distance(new(e.Bounds.X, e.Bounds.Y), new(place.Bounds.X, place.Bounds.Y)) <= radius + MathF.Min(e.Bounds.W, 150f)).ToList();
    var ents = new List<RageForge.Core.World.MapEntity>();
    foreach (var b in blocks)
        if (RageForge.Core.World.MapPlacement.Parse(RageResource.Load(Path.Combine(lpRoot, b.Archive), b.ToCarved(), withGfx: false)) is { } mp)
            ents.AddRange(mp.Entities);
    Console.WriteLine($"placements: {blocks.Count} blocks, {ents.Count} entities in {sw.Elapsed.TotalSeconds:F1}s");
    foreach (var g in ents.GroupBy(e => BitConverter.SingleToInt32Bits(e.LodDistance)).OrderByDescending(g => g.Count()).Take(12))
        Console.WriteLine($"  +0x60 = 0x{g.Key:x8} ({BitConverter.Int32BitsToSingle(g.Key)}): {g.Count()}");
    foreach (var g in ents.GroupBy(e => e.Flags).OrderByDescending(g => g.Count()).Take(8))
        Console.WriteLine($"  flags 0x{g.Key:x8}: {g.Count()}");
    var catalog = TextureCatalog.Build(lpRoot).Resized(128, 1L << 30);
    var archetypes = ents.Select(e => e.Archetype).Distinct().Where(entries.ContainsKey).ToArray();
    long loadTicks = 0, meshTicks = 0, bytes = 0;
    var sizes = new System.Collections.Concurrent.ConcurrentDictionary<uint, (long Bytes, float Radius)>();
    var bare = new System.Collections.Concurrent.ConcurrentDictionary<string, (long Bytes, int Bare, int Total)>();
    sw.Restart();
    Parallel.ForEach(archetypes, new ParallelOptions { MaxDegreeOfParallelism = Environment.ProcessorCount }, hash =>
    {
        var entry = entries[hash].Entry;
        int? drawable = entries[hash].Drawable;
        var t0 = System.Diagnostics.Stopwatch.GetTimestamp();
        try
        {
            var r = RageResource.Load(Path.Combine(lpRoot, entry.Archive), entry.ToCarved(), withGfx: true);
            var t1 = System.Diagnostics.Stopwatch.GetTimestamp();
            Interlocked.Add(ref bytes, r.Sys.Length + r.Gfx.Length);
            var ms = Drawable.ExtractMeshes(r, catalog, drawable);
            long v = ms.Sum(m => (long)m.Positions.Count) * 32 + ms.Sum(m => (long)m.Indices.Count) * 4;
            var lo = new System.Numerics.Vector3(float.MaxValue); var hi = new System.Numerics.Vector3(float.MinValue);
            foreach (var m in ms) foreach (var q in m.Positions) { var w = new System.Numerics.Vector3(q.X, q.Y, q.Z); lo = System.Numerics.Vector3.Min(lo, w); hi = System.Numerics.Vector3.Max(hi, w); }
            sizes[hash] = (v, lo.X > hi.X ? 0f : (hi - lo).Length() / 2);
            long untex = ms.Where(m => m.Texture is null).Sum(m => (long)m.Positions.Count) * 32;
            if (untex > 0) bare[entry.Name] = (untex, ms.Count(m => m.Texture is null), ms.Count);
            Interlocked.Add(ref meshTicks, System.Diagnostics.Stopwatch.GetTimestamp() - t1);
            Interlocked.Add(ref loadTicks, t1 - t0);
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException)
        {
        }
    });
    double f = 1.0 / System.Diagnostics.Stopwatch.Frequency;
    Console.WriteLine($"models: {archetypes.Length} in {sw.Elapsed.TotalSeconds:F1}s wall; thread time load {loadTicks * f:F1}s ({bytes >> 20} MB), meshes+textures {meshTicks * f:F1}s");
    sw.Restart();
    var scene = RageForge.Core.World.Scene.Build(ents, entries, lpRoot, catalog);
    Console.WriteLine($"full Scene.Build (warm texture cache): {sw.Elapsed.TotalSeconds:F1}s, {scene.Batches.Count} batches, {scene.InstanceGroups.Count} groups");
    long batchBytes = scene.Batches.Sum(b => (long)b.Vertices.Length * 4 + (long)b.Indices.Length * 4);
    long modelBytes = scene.ModelBatches.Values.SelectMany(l => l).Sum(b => (long)b.Vertices.Length * 4 + (long)b.Indices.Length * 4);
    Console.WriteLine($"geometry: batched {batchBytes >> 20} MB, instanced models {modelBytes >> 20} MB");
    var counts = scene.Instances.GroupBy(i => i.Model).ToDictionary(g => g.Key, g => g.Count());
    Console.WriteLine($"untextured: {bare.Count} models, {bare.Values.Sum(v => v.Bytes) >> 20} MB");
    foreach (var (n, v) in bare.OrderByDescending(kv => kv.Value.Bytes).Take(15))
        Console.WriteLine($"  {n}: {v.Bare}/{v.Total} meshes bare, {v.Bytes >> 10} KB");
    var perArch = ents.GroupBy(e => e.Archetype).ToDictionary(g => g.Key, g => g.Count());
    foreach (var (lo, hi) in new[] { (0f, 2f), (2f, 5f), (5f, 10f), (10f, 20f), (20f, 50f), (50f, 1e9f) })
    {
        var ks = sizes.Where(kv => kv.Value.Radius >= lo && kv.Value.Radius < hi).ToList();
        long unique = ks.Sum(kv => kv.Value.Bytes), placed = ks.Sum(kv => kv.Value.Bytes * perArch.GetValueOrDefault(kv.Key));
        Console.WriteLine($"  radius [{lo}, {hi}): {ks.Count} models, {ks.Sum(kv => perArch.GetValueOrDefault(kv.Key))} entities, unique {unique >> 20} MB, placed {placed >> 20} MB");
    }
    return 0;
}

if (args is ["scene-stats", var ssRoot, var ssArchive, var ssOffset])
{
    var all = GameIndexer.LoadCached(ssRoot, GameIndexer.DefaultIndexDir);
    ulong off = Convert.ToUInt64(ssOffset.Replace("0x", ""), 16);
    var hit = all.First(e => e.Archive == ssArchive && e.Offset == off);
    var mp = RageForge.Core.World.MapPlacement.Parse(RageResource.Load(Path.Combine(ssRoot, ssArchive), hit.ToCarved(), withGfx: false))!;
    var entries = ModelLookup.Build(all).Models;
    var catalog = TextureCatalog.Build(ssRoot).Resized(256, 192L << 20);
    long before = GC.GetTotalMemory(true);
    var sw = System.Diagnostics.Stopwatch.StartNew();
    var scene = RageForge.Core.World.Scene.Build(mp, entries, ssRoot, catalog);
    long after = GC.GetTotalMemory(true);
    var meshes = scene.Models.SelectMany(m => m.Meshes).ToList();
    long vtx = meshes.Sum(m => (long)m.Positions.Count), idx = meshes.Sum(m => (long)m.Indices.Count);
    var texRefs = meshes.Select(m => m.Texture).Concat(meshes.Select(m => m.NormalMap)).Where(t => t is not null).Select(t => t!.Value).ToList();
    long perMesh = texRefs.Sum(t => (long)t.Rgba.Length);
    long unique = texRefs.Select(t => t.Rgba).Distinct().Sum(a => (long)a.Length);
    Console.WriteLine($"built in {sw.Elapsed.TotalSeconds:F1}s: {scene.Models.Count} models, {meshes.Count} meshes, {vtx:N0} vertices, {idx / 3:N0} triangles");
    Console.WriteLine($"managed heap after build: {(after - before) >> 20} MB");
    Console.WriteLine($"GPU vertex+index upload: {(vtx * 32 + idx * 4) >> 20} MB");
    Console.WriteLine($"textures uploaded per mesh: {texRefs.Count} = {perMesh >> 20} MB (+mips ~{perMesh * 4 / 3 >> 20} MB); unique: {texRefs.Select(t => t.Rgba).Distinct().Count()} = {unique >> 20} MB");
    return 0;
}

if (args is ["placement", var plRoot, var plArchive, var plOffset])
{
    var all = GameIndexer.LoadCached(plRoot, GameIndexer.DefaultIndexDir);
    ulong off = Convert.ToUInt64(plOffset.Replace("0x", ""), 16);
    var hit = all.FirstOrDefault(e => e.Archive == plArchive && e.Offset == off);
    if (hit is null) { Console.Error.WriteLine("No entry at that offset."); return 1; }
    var res = RageResource.Load(Path.Combine(plRoot, plArchive), hit.ToCarved(), withGfx: false);
    if (RageForge.Core.World.MapPlacement.Parse(res) is not { } mp) { Console.Error.WriteLine("Not a placement resource."); return 1; }
    var names = new Dictionary<uint, string>();
    foreach (var e in all.Where(e => e.Tag is "dr" or "ft"))
        names.TryAdd(RageForge.Core.Hashing.Joaat.Hash(e.Name), e.Name);
    string N(uint h) => names.TryGetValue(h, out var n) ? n : $"0x{h:x8}";
    int resolved = mp.Entities.Count(x => names.ContainsKey(x.Archetype));
    Console.WriteLine($"{(mp.IsInterior ? "interior" : "map placement")}: {mp.Entities.Count} entities ({resolved} resolved to models), {mp.Rooms.Count} rooms, {mp.PortalCount} portals, {mp.EntitySets.Count} entity sets, {mp.Entities.Select(x => x.Archetype).Distinct().Count()} unique archetypes");
    Console.WriteLine("rooms: " + string.Join(" ", mp.Rooms.Take(8).Select(r => $"0x{r.Name:x8}")));
    Console.WriteLine("entity sets: " + string.Join(" ", mp.EntitySets.Take(6).Select(s => $"0x{s.Name:x8}")));
    foreach (var e in mp.Entities.Take(int.TryParse(Environment.GetEnvironmentVariable("RAGEFORGE_ROWS"), out var rows) ? rows : 12))
        Console.WriteLine($"  {N(e.Archetype),-44} pos ({e.Position.X,8:F2} {e.Position.Y,8:F2} {e.Position.Z,8:F2})  rot ({e.Rotation.X:F2} {e.Rotation.Y:F2} {e.Rotation.Z:F2} {e.Rotation.W:F2})  scale {e.ScaleXY:F2}/{e.ScaleZ:F2}  parent {e.Parent}");
    return 0;
}

if (args is ["world-survey", var wsRoot, var wsPlace, var wsRadius])
{
    var all = GameIndexer.LoadCached(wsRoot, GameIndexer.DefaultIndexDir);
    var place = all.First(e => e.Tag == "mp" && e.Name == wsPlace);
    float radius = float.Parse(wsRadius, System.Globalization.CultureInfo.InvariantCulture);
    var center = new System.Numerics.Vector2(place.Bounds.X, place.Bounds.Y);
    var names = new Dictionary<uint, string>();
    foreach (var e in all.Where(e => e.Tag is "dr" or "ft"))
        names.TryAdd(RageForge.Core.Hashing.Joaat.Hash(e.Name), e.Name);
    var blocks = all.Where(e => e.Tag == "mp" && e.HasBounds
        && System.Numerics.Vector2.Distance(new(e.Bounds.X, e.Bounds.Y), center) <= radius + e.Bounds.W).ToList();
    Console.WriteLine($"{blocks.Count} blocks; radius buckets: " + string.Join(" ", blocks.GroupBy(b => b.Bounds.W switch { < 150 => "<150", < 500 => "<500", < 1500 => "<1500", < 4000 => "<4000", _ => ">=4000" }).Select(g => $"{g.Key}={g.Count()}")));
    var classes = new Dictionary<string, List<RageForge.Core.World.MapEntity>>();
    var unresolved = new List<(RageForge.Core.World.MapEntity E, string Block, float W)>();
    foreach (var b in blocks)
    {
        if (RageForge.Core.World.MapPlacement.Parse(RageResource.Load(Path.Combine(wsRoot, b.Archive), b.ToCarved(), withGfx: false)) is not { } mp) continue;
        foreach (var e in mp.Entities)
        {
            if (System.Numerics.Vector2.Distance(new(e.Position.X, e.Position.Y), center) > radius) continue;
            string cls;
            if (!names.TryGetValue(e.Archetype, out var n)) { cls = "unresolved"; unresolved.Add((e, b.Name, b.Bounds.W)); }
            else if (n.Contains("slod3")) cls = "slod3";
            else if (n.Contains("slod2")) cls = "slod2";
            else if (n.Contains("slod")) cls = "slod";
            else if (n.Contains("_lod") || n.StartsWith("lod_")) cls = "lod";
            else cls = "hd";
            cls += b.Bounds.W >= 1500 ? " (big block)" : string.Empty;
            if (!classes.TryGetValue(cls, out var list)) classes[cls] = list = [];
            list.Add(e);
        }
    }
    foreach (var (cls, list) in classes.OrderBy(kv => kv.Key))
        Console.WriteLine($"  {cls,-24} {list.Count,7} entities, lodDist: " + string.Join(" ", list.GroupBy(e => e.LodDistance).OrderByDescending(g => g.Count()).Take(5).Select(g => $"{g.Key}x{g.Count()}")));
    foreach (var g in unresolved.GroupBy(u => u.E.Archetype).OrderByDescending(g => g.Count()).Take(int.TryParse(Environment.GetEnvironmentVariable("RAGEFORGE_ROWS"), out var ur) ? ur : 15))
    {
        var u = g.First();
        Console.WriteLine($"  unresolved 0x{g.Key:x8} x{g.Count()} first at ({u.E.Position.X:F1} {u.E.Position.Y:F1} {u.E.Position.Z:F1}) lodDist {u.E.LodDistance} flags 0x{u.E.Flags:x8} block {u.Block} W {u.W:F0}");
    }
    return 0;
}

if (args is ["interior-link", var ilRoot, var ilPlace, var ilInterior, var ilRadius])
{
    var all = GameIndexer.LoadCached(ilRoot, GameIndexer.DefaultIndexDir);
    var place = all.First(e => e.Tag == "mp" && e.Name == ilPlace);
    var interior = all.First(e => e.Tag == "it" && e.Name == ilInterior);
    float radius = float.Parse(ilRadius, System.Globalization.CultureInfo.InvariantCulture);
    var center = new System.Numerics.Vector2(place.Bounds.X, place.Bounds.Y);
    var models = new HashSet<uint>(all.Where(e => e.Tag is "dr" or "ft").Select(e => RageForge.Core.Hashing.Joaat.Hash(e.Name)));
    var ir = RageResource.Load(Path.Combine(ilRoot, interior.Archive), interior.ToCarved(), withGfx: false);
    var sys = ir.Sys;
    foreach (var b in all.Where(e => e.Tag == "mp" && e.HasBounds && System.Numerics.Vector2.Distance(new(e.Bounds.X, e.Bounds.Y), center) <= radius + e.Bounds.W))
    {
        if (RageForge.Core.World.MapPlacement.Parse(RageResource.Load(Path.Combine(ilRoot, b.Archive), b.ToCarved(), withGfx: false)) is not { } mp) continue;
        foreach (var e in mp.Entities)
        {
            if (models.Contains(e.Archetype) || System.Numerics.Vector2.Distance(new(e.Position.X, e.Position.Y), center) > radius) continue;
            var hits = new List<int>();
            for (int o = 0; o + 4 <= sys.Length && hits.Count < 4; o += 4)
                if (BitConverter.ToUInt32(sys, o) == e.Archetype) hits.Add(o);
            var guidHits = new List<int>();
            for (int o = 0; o + 8 <= sys.Length && guidHits.Count < 4; o += 8)
                if (BitConverter.ToUInt64(sys, o) == e.Guid) guidHits.Add(o);
            if (hits.Count > 0 || guidHits.Count > 0 || e.Flags != 0x00180090)
                Console.WriteLine($"0x{e.Archetype:x8} at ({e.Position.X:F1} {e.Position.Y:F1} {e.Position.Z:F1}) flags 0x{e.Flags:x8} lod {e.LodDistance} guid {e.Guid:x16} block {b.Name}: archetype in interior at [{string.Join(",", hits.Select(h => $"0x{h:x}"))}] guid at [{string.Join(",", guidHits.Select(h => $"0x{h:x}"))}]");
        }
    }
    return 0;
}

if (args is ["drawable-tree", var dtRoot, var dtName])
{
    var all = GameIndexer.LoadCached(dtRoot, GameIndexer.DefaultIndexDir);
    var hit = dtName.Contains('@')
        ? all.First(e => e.Archive == dtName.Split('@')[0] && e.Offset == Convert.ToUInt64(dtName.Split('@')[1].Replace("0x", ""), 16))
        : all.First(e => e.Name == dtName && e.Tag is "dr" or "ft");
    var r = RageResource.Load(Path.Combine(dtRoot, hit.Archive), hit.ToCarved(), withGfx: true);
    var bufs = MeshBlob.FindBuffers(r);
    var geoms = Geometries.Find(r, bufs);
    Console.WriteLine($"{hit.Display}: sys {r.Sys.Length}, {geoms.Count} geometries");
    var targets = new Dictionary<int, string>();
    foreach (var (g, k) in geoms.Select((g, k) => (g, k)))
        for (int back = 0; back <= 0x80; back += 8)
            targets[(int)g.RecordOff - back] = $"G{k}({bufs[g.VertexBuffer].Bytes / 1024}KB)-{back:x}";
    for (int level = 0; level < 5 && targets.Count > 0; level++)
    {
        var refs = new SortedDictionary<int, string>();
        for (int o = 0; o + 8 <= r.Sys.Length; o += 8)
            if (r.SysOff(r.U64(o)) is { } t && targets.TryGetValue(t, out var label))
                refs[o] = label;
        Console.WriteLine($"level {level}: {refs.Count} pointers");
        var next = new Dictionary<int, string>();
        var runs = new List<(int Start, List<string> Items)>();
        foreach (var (o, label) in refs)
        {
            if (runs.Count > 0 && runs[^1].Start + 8 * runs[^1].Items.Count == o) runs[^1].Items.Add(label);
            else runs.Add((o, [label]));
        }
        foreach (var (start, items) in runs.Take(40))
        {
            Console.WriteLine($"  array @0x{start:x} [{items.Count}]: {string.Join(" ", items.Take(12))}");
            next[start] = $"A@0x{start:x}[{items.Count}]";
            for (int back = 8; back <= 0x40; back += 8)
                next.TryAdd(start - back, $"A@0x{start:x}[{items.Count}]-{back:x}");
        }
        targets = next;
    }
    return 0;
}

if (args is ["parent-probe", var ppRoot, var ppPlace, var ppRadius])
{
    var all = GameIndexer.LoadCached(ppRoot, GameIndexer.DefaultIndexDir);
    var place = all.First(e => e.Tag == "mp" && e.Name == ppPlace);
    var center = new System.Numerics.Vector2(place.Bounds.X, place.Bounds.Y);
    float radius = float.Parse(ppRadius, System.Globalization.CultureInfo.InvariantCulture);
    var guids = new Dictionary<ulong, (string Block, int Index, float Lod)>();
    var rows = new List<(string Block, int Index, byte[] Raw)>();
    foreach (var b in all.Where(e => e.Tag == "mp" && e.HasBounds && System.Numerics.Vector2.Distance(new(e.Bounds.X, e.Bounds.Y), center) <= radius + e.Bounds.W))
    {
        var r = RageResource.Load(Path.Combine(ppRoot, b.Archive), b.ToCarved(), withGfx: false);
        if (RageForge.Core.World.MapPlacement.ReadFields(r) is not { } f || !f.TryGetValue(RageForge.Core.World.MapPlacement.EntitiesField, out var ent)) continue;
        for (int k = 0; k < ent.Size / 0x90; k++)
        {
            int o = ent.Offset + k * 0x90;
            guids.TryAdd(r.U64(o + 8), (b.Name, k, r.F32(o + 0x60)));
            rows.Add((b.Name, k, r.Sys.AsSpan(o, 0x90).ToArray()));
        }
    }
    Console.WriteLine($"{rows.Count} entities, {guids.Count} guids");
    for (int at = 0x10; at + 8 <= 0x90; at += 4)
    {
        int hits = rows.Count(x => guids.ContainsKey(BitConverter.ToUInt64(x.Raw, at)) && BitConverter.ToUInt64(x.Raw, at) != BitConverter.ToUInt64(x.Raw, 8));
        if (hits > 0)
        {
            var sample = rows.First(x => guids.ContainsKey(BitConverter.ToUInt64(x.Raw, at)) && BitConverter.ToUInt64(x.Raw, at) != BitConverter.ToUInt64(x.Raw, 8));
            var target = guids[BitConverter.ToUInt64(sample.Raw, at)];
            Console.WriteLine($"  u64 at +0x{at:x2}: {hits} entities point at another entity's guid, e.g. {sample.Block}[{sample.Index}] -> {target.Block}[{target.Index}] lodDist {target.Lod}");
        }
    }
    return 0;
}

if (args is ["entity-raw", var erRoot, var erWhere, var erCount])
{
    var all = GameIndexer.LoadCached(erRoot, GameIndexer.DefaultIndexDir);
    var hit = all.First(e => e.Archive == erWhere.Split('@')[0] && e.Offset == Convert.ToUInt64(erWhere.Split('@')[1].Replace("0x", ""), 16));
    var r = RageResource.Load(Path.Combine(erRoot, hit.Archive), hit.ToCarved(), withGfx: false);
    var names = new Dictionary<uint, string>();
    foreach (var e in all.Where(e => e.Tag is "dr" or "ft")) names.TryAdd(RageForge.Core.Hashing.Joaat.Hash(e.Name), e.Name);
    var fields = RageForge.Core.World.MapPlacement.ReadFields(r)!;
    var (off, size) = fields[RageForge.Core.World.MapPlacement.EntitiesField];
    Console.WriteLine($"{hit.Display}: {size / 0x90} entities");
    for (int k = 0; k < Math.Min(int.Parse(erCount), size / 0x90); k++)
    {
        int b = off + k * 0x90;
        uint arch = r.U32(b + 0x44);
        string nm = names.TryGetValue(arch, out var s) ? s : $"0x{arch:x8}";
        var raw = string.Join(" ", Enumerable.Range(0, 0x14).Select(i => $"{r.U32(b + 0x40 + 4 * i):x8}"));
        Console.WriteLine($"  [{k,3}] {nm,-40} {raw}");
    }
    return 0;
}

if (args is ["dict-show", var dsRoot, var dsWhere])
{
    var all = GameIndexer.LoadCached(dsRoot, GameIndexer.DefaultIndexDir);
    var hit = all.First(e => e.Archive == dsWhere.Split('@')[0] && e.Offset == Convert.ToUInt64(dsWhere.Split('@')[1].Replace("0x", ""), 16));
    var r = RageResource.Load(Path.Combine(dsRoot, hit.Archive), hit.ToCarved(), withGfx: true);
    var catalog = TextureCatalog.Build(dsRoot).Resized(128, 1L << 28);
    var whole = Drawable.ExtractMeshes(r, catalog);
    Console.WriteLine($"{hit.Display}: whole resource {whole.Count} meshes, {whole.Sum(m => m.Positions.Count):N0} vertices");
    if (DrawableTree.Dictionary(r) is not { } children) { Console.WriteLine("not a drawable dictionary"); return 0; }
    foreach (var (hash, d) in children)
    {
        var meshes = Drawable.ExtractMeshes(r, catalog, d);
        var lo = new System.Numerics.Vector3(float.MaxValue); var hi = new System.Numerics.Vector3(float.MinValue);
        foreach (var m in meshes) foreach (var p in m.Positions) { lo = System.Numerics.Vector3.Min(lo, new(p.X, p.Y, p.Z)); hi = System.Numerics.Vector3.Max(hi, new(p.X, p.Y, p.Z)); }
        Console.WriteLine($"  0x{hash:x8} @0x{d:x}: shaderGroup 0x{DrawableTree.ShaderGroup(r, d):x}, textures {string.Join(" ", meshes.Select(m => m.TextureHash is { } th ? th.ToString("x16") : "none"))}");
        foreach (var m in meshes)
            foreach (var (slot, uv) in m.Uvs)
                Console.WriteLine($"    uv slot {slot}: u {uv.Min(x => x.U):F3}..{uv.Max(x => x.U):F3}  v {uv.Min(x => x.V):F3}..{uv.Max(x => x.V):F3}");
        Console.WriteLine($"  0x{hash:x8} @0x{d:x}: {meshes.Count} meshes ({meshes.Count(m => m.Texture is not null)} textured), {meshes.Sum(m => m.Positions.Count):N0} vertices, box {lo.X:F1},{lo.Y:F1},{lo.Z:F1} .. {hi.X:F1},{hi.Y:F1},{hi.Z:F1}");
    }
    return 0;
}

if (args is ["lod-uvs", var luRoot, var luPlace, var luRadius])
{
    var all = GameIndexer.LoadCached(luRoot, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    var place = all.First(e => e.Tag == "mp" && e.Name == luPlace);
    var center = new System.Numerics.Vector2(place.Bounds.X, place.Bounds.Y);
    float radius = float.Parse(luRadius, System.Globalization.CultureInfo.InvariantCulture);
    var archetypes = new HashSet<uint>();
    foreach (var b in all.Where(e => e.Tag == "mp" && e.HasBounds && System.Numerics.Vector2.Distance(new(e.Bounds.X, e.Bounds.Y), center) <= radius + e.Bounds.W))
        if (RageForge.Core.World.MapPlacement.Parse(RageResource.Load(Path.Combine(luRoot, b.Archive), b.ToCarved(), withGfx: false)) is { } mp)
            foreach (var e in mp.Entities)
                if (System.Numerics.Vector2.Distance(new(e.Position.X, e.Position.Y), center) <= radius && lookup.IsLodParent(e))
                    archetypes.Add(e.Archetype);
    var stats = new Dictionary<string, int>();
    var samples = new Dictionary<string, string>();
    foreach (var h in archetypes)
    {
        if (!lookup.Models.TryGetValue(h, out var m)) continue;
        var meshes = Drawable.ExtractMeshes(RageResource.Load(Path.Combine(luRoot, m.Entry.Archive), m.Entry.ToCarved(), withGfx: true), null, m.Drawable);
        foreach (var mesh in meshes)
        {
            string Span((uint Slot, List<Vec2> Uv) c) => c.Uv.Count == 0 ? "-" : $"s{c.Slot}:{c.Uv.Max(x => x.U) - c.Uv.Min(x => x.U):F2}x{c.Uv.Max(x => x.V) - c.Uv.Min(x => x.V):F2}";
            string key = string.Join(" ", mesh.Uvs.Select(Span));
            string shape = string.Join(" ", mesh.Uvs.Select(c => $"s{c.Slot}:{(c.Uv.Count > 0 && c.Uv.Max(x => x.U) - c.Uv.Min(x => x.U) > 0.9f ? "full" : "part")}"));
            stats[shape] = stats.GetValueOrDefault(shape) + 1;
            samples.TryAdd(shape, $"{m.Name}: {key}");
        }
    }
    Console.WriteLine($"{archetypes.Count} LOD archetypes");
    foreach (var (shape, n) in stats.OrderByDescending(kv => kv.Value))
        Console.WriteLine($"  {n,5} meshes  {shape,-30} e.g. {samples[shape]}");
    return 0;
}

if (args is ["blob-dump", var bdRoot, var bdName])
{
    var all = GameIndexer.LoadCached(bdRoot, GameIndexer.DefaultIndexDir);
    var hit = all.Where(e => e.Name == bdName && e.Tag is "dr" or "ft").OrderByDescending(e => e.Size).First();
    var r = RageResource.Load(Path.Combine(bdRoot, hit.Archive), hit.ToCarved(), withGfx: true);
    Console.WriteLine($"sys {r.Sys.Length} gfx {r.Gfx.Length}");
    foreach (var b in MeshBlob.FindBuffers(r))
        Console.WriteLine($"  buf struct 0x{b.StructOff:x} gfx 0x{b.GfxOff:x} bytes {b.Bytes} kind 0x{b.KindHint:x} blob {(b.MeshBlob is null ? "-" : "yes")}");
    foreach (var b in MeshBlob.FindBuffers(r).Where(b => b.MeshBlob is not null))
    {
        var h = b.MeshBlob!;
        var blob = r.Gfx.AsSpan(b.GfxOff, (int)Math.Min(b.Bytes, (ulong)(r.Gfx.Length - b.GfxOff)));
        Console.WriteLine($"gfx 0x{b.GfxOff:x} bytes {b.Bytes} magic 0x{BitConverter.ToUInt32(blob[..4]):x} float {h.FloatPositions} vcount {h.VertexCount}");
        Console.WriteLine("  sections " + string.Join(" ", h.Sections.Select(x => $"s{x.Slot}@0x{x.Offset:x}:f{x.Format:x2}")));
        Console.WriteLine($"  base {string.Join(",", h.PositionBase.Select(f => f.ToString("F4")))} step {string.Join(",", h.PositionStep.Select(f => f.ToString("E3")))}");
        Console.WriteLine("  head " + Convert.ToHexString(blob[..0x80]));
        Console.WriteLine("  pos0 " + Convert.ToHexString(blob.Slice(0x60, 0x40)));
    }
    return 0;
}

if (args is ["mesh-info", var miRoot, var miName])
{
    var all = GameIndexer.LoadCached(miRoot, GameIndexer.DefaultIndexDir);
    var hit = all.First(e => e.Name == miName && e.Tag is "dr" or "ft");
    var r = RageResource.Load(Path.Combine(miRoot, hit.Archive), hit.ToCarved(), withGfx: true);
    var meshes = Drawable.ExtractMeshes(r, null);
    foreach (var m in meshes.Take(12))
    {
        var uvs = string.Join(" ", m.Uvs.Select(c => $"s{c.Slot}[{c.Uv.Min(x => x.U):F2}..{c.Uv.Max(x => x.U):F2},{c.Uv.Min(x => x.V):F2}..{c.Uv.Max(x => x.V):F2}]"));
        string colors = m.Colors is { Length: > 0 } cs ? $"{cs.Length / 4} colors, rgba ranges " + string.Join(" ", Enumerable.Range(0, 4).Select(k => $"{cs.Where((_, i) => i % 4 == k).Min()}-{cs.Where((_, i) => i % 4 == k).Max()}")) : "no colors";
        Console.WriteLine($"{m.Pass,-7} {m.Positions.Count,6} v  tex {m.TextureHash?.ToString("x16") ?? "none"}  {uvs}  {colors}");
    }
    return 0;
}

if (args is ["bad-geom", var bgRoot, var bgPlace, var bgRadius])
{
    var all = GameIndexer.LoadCached(bgRoot, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    var place = all.First(e => e.Tag == "mp" && e.Name == bgPlace);
    var center = new System.Numerics.Vector2(place.Bounds.X, place.Bounds.Y);
    float radius = float.Parse(bgRadius, System.Globalization.CultureInfo.InvariantCulture);
    var archetypes = new HashSet<uint>();
    foreach (var blk in all.Where(e => e.Tag == "mp" && e.HasBounds && System.Numerics.Vector2.Distance(new(e.Bounds.X, e.Bounds.Y), center) <= radius + e.Bounds.W))
        if (RageForge.Core.World.MapPlacement.Parse(RageResource.Load(Path.Combine(bgRoot, blk.Archive), blk.ToCarved(), withGfx: false)) is { } mp)
            foreach (var e in mp.Entities)
                if (System.Numerics.Vector2.Distance(new(e.Position.X, e.Position.Y), center) <= radius)
                    archetypes.Add(e.Archetype);
    int checkedCount = 0, bad = 0;
    var rows = new System.Collections.Concurrent.ConcurrentBag<string>();
    Parallel.ForEach(archetypes, h =>
    {
        if (!lookup.Models.TryGetValue(h, out var m) || lookup.Radius(h) is not { } r) return;
        try
        {
            var meshes = Drawable.ExtractMeshes(RageResource.Load(Path.Combine(bgRoot, m.Entry.Archive), m.Entry.ToCarved(), withGfx: true), null, m.Drawable);
            Interlocked.Increment(ref checkedCount);
            foreach (var (mesh, k) in meshes.Select((x, k) => (x, k)))
            {
                float far = 0;
                int outside = 0;
                foreach (var p in mesh.Positions)
                {
                    float len = MathF.Sqrt(p.X * p.X + p.Y * p.Y + p.Z * p.Z);
                    far = MathF.Max(far, len);
                    if (len > r * 2f + 5f) outside++;
                }
                if (outside > 0)
                {
                    Interlocked.Increment(ref bad);
                    rows.Add($"{m.Name} mesh {k}/{meshes.Count}: {outside}/{mesh.Positions.Count} vertices beyond 2x radius {r:F1} (max {far:F1}) pass {mesh.Pass} uv slots {string.Join(",", mesh.Uvs.Select(u => u.Slot))}");
                }
            }
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException)
        {
        }
    });
    Console.WriteLine($"{checkedCount} models checked, {bad} bad meshes");
    foreach (var row in rows.OrderBy(x => x).Take(40))
        Console.WriteLine("  " + row);
    return 0;
}

if (args is ["shader-survey", var ssvRoot, var ssvPlace, var ssvRadius])
{
    var all = GameIndexer.LoadCached(ssvRoot, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    var place = all.First(e => e.Tag == "mp" && e.Name == ssvPlace);
    var center = new System.Numerics.Vector2(place.Bounds.X, place.Bounds.Y);
    float radius = float.Parse(ssvRadius, System.Globalization.CultureInfo.InvariantCulture);
    var archetypes = new HashSet<uint>();
    foreach (var blk in all.Where(e => e.Tag == "mp" && e.HasBounds && System.Numerics.Vector2.Distance(new(e.Bounds.X, e.Bounds.Y), center) <= radius + e.Bounds.W))
        if (RageForge.Core.World.MapPlacement.Parse(RageResource.Load(Path.Combine(ssvRoot, blk.Archive), blk.ToCarved(), withGfx: false)) is { } mp)
            foreach (var e in mp.Entities)
                if (System.Numerics.Vector2.Distance(new(e.Position.X, e.Position.Y), center) <= radius && !lookup.IsLodParent(e))
                    archetypes.Add(e.Archetype);
    var catalog = TextureCatalog.Build(ssvRoot).Resized(64, 1L << 28);
    var stats = new System.Collections.Concurrent.ConcurrentDictionary<(uint Shader, string Kind), (int Meshes, long Vertices, string Sample)>();
    Parallel.ForEach(archetypes, h =>
    {
        if (!lookup.Models.TryGetValue(h, out var m)) return;
        try
        {
            foreach (var mesh in Drawable.ExtractMeshes(RageResource.Load(Path.Combine(ssvRoot, m.Entry.Archive), m.Entry.ToCarved(), withGfx: true), catalog, m.Drawable))
            {
                string kind = mesh.Terrain is not null ? "terrain" : mesh.TerrainMaterial is not null ? "terrain-undecoded"
                    : mesh.TextureFallback ? "srgb-fallback" : mesh.Texture is not null ? "diffuse" : "untextured";
                bool vc = mesh.Colors is { Length: > 0 } cs && cs.Where((_, i) => i % 4 == 0).Distinct().Count() > 4;
                kind += vc ? " +vcolor" : "";
                stats.AddOrUpdate((mesh.Shader, kind), (1, mesh.Positions.Count, m.Name), (_, v) => (v.Meshes + 1, v.Vertices + mesh.Positions.Count, v.Sample));
            }
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException) { }
    });
    foreach (var ((shader, kind), v) in stats.Where(kv => kv.Key.Kind.StartsWith("srgb") || kv.Key.Kind.StartsWith("terrain")).OrderByDescending(kv => kv.Value.Vertices).Take(25))
        Console.WriteLine($"  shader 0x{shader:x8} {kind,-26} {v.Meshes,6} meshes {v.Vertices,10:N0} verts  e.g. {v.Sample}");
    return 0;
}

if (args is ["field-entities", var feRoot, var feWhere, var feField, var feCount])
{
    var all = GameIndexer.LoadCached(feRoot, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    var hit = all.First(e => e.Archive == feWhere.Split('@')[0] && e.Offset == Convert.ToUInt64(feWhere.Split('@')[1].Replace("0x", ""), 16));
    var r = RageResource.Load(Path.Combine(feRoot, hit.Archive), hit.ToCarved(), withGfx: false);
    var fields = RageForge.Core.World.MapPlacement.ReadFields(r)!;
    uint field = Convert.ToUInt32(feField.Replace("0x", ""), 16);
    var (off, size) = fields[field];
    Console.WriteLine($"{hit.Display} field 0x{field:x8}: {size} bytes = {size / 144.0:F2} records of 144");
    var counts = new Dictionary<string, int>();
    for (int k = 0; k < size / 144; k++)
    {
        int b = off + k * 144;
        uint arch = r.U32(b + 0x44);
        string nm = lookup.Models.TryGetValue(arch, out var m) ? m.Name : $"0x{arch:x8}";
        if (k < int.Parse(feCount))
            Console.WriteLine($"  [{k,3}] {nm,-50} pos ({r.F32(b + 0x38):F1} {r.F32(b + 0x3c):F1} {r.F32(b + 0x40):F1}) flags 0x{r.U32(b + 0x48):x8} lod {r.F32(b + 0x60)} child {r.F32(b + 0x64)} +5c 0x{r.U32(b + 0x5c):x8}");
        string key = string.Join("_", nm.Split('_').Take(3));
        counts[key] = counts.GetValueOrDefault(key) + 1;
    }
    Console.WriteLine("  by prefix: " + string.Join(", ", counts.OrderByDescending(kv => kv.Value).Take(10).Select(kv => $"{kv.Key} x{kv.Value}")));
    return 0;
}

if (args is ["who-places", var wpRoot, var wpName, var wpX, var wpY, var wpRadius])
{
    var all = GameIndexer.LoadCached(wpRoot, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    uint target = RageForge.Core.Hashing.Joaat.Hash(wpName);
    var p = new System.Numerics.Vector2(float.Parse(wpX, System.Globalization.CultureInfo.InvariantCulture), float.Parse(wpY, System.Globalization.CultureInfo.InvariantCulture));
    float radius = float.Parse(wpRadius, System.Globalization.CultureInfo.InvariantCulture);
    foreach (var blk in all.Where(e => e.Tag == "mp" && e.HasBounds && System.Numerics.Vector2.Distance(new(e.Bounds.X, e.Bounds.Y), p) <= radius + e.Bounds.W))
    {
        var r = RageResource.Load(Path.Combine(wpRoot, blk.Archive), blk.ToCarved(), withGfx: false);
        if (RageForge.Core.World.MapPlacement.ReadFields(r) is not { } f || !f.TryGetValue(RageForge.Core.World.MapPlacement.EntitiesField, out var ent)) continue;
        for (int k = 0; k < ent.Size / 144; k++)
        {
            int o = ent.Offset + k * 144;
            if (r.U32(o + 0x44) != target) continue;
            Console.WriteLine($"{blk.Display} [{k}] of {ent.Size / 144}: pos ({r.F32(o + 0x38):F1} {r.F32(o + 0x3c):F1}) flags 0x{r.U32(o + 0x48):x8}");
            Console.WriteLine("  +40.." + string.Join(" ", Enumerable.Range(0, 20).Select(i => $"{r.U32(o + 0x40 + 4 * i):x8}")));
            Console.WriteLine("  block header +60.." + string.Join(" ", Enumerable.Range(0, 8).Select(i => $"{r.U32(0x60 + 4 * i):x8}")) + "  fields " + string.Join(" ", f.Keys.Select(x => $"{x:x8}")));
        }
    }
    return 0;
}

if (args is ["small-fields", var sfRoot, .. var sfWhere])
{
    var all = GameIndexer.LoadCached(sfRoot, GameIndexer.DefaultIndexDir);
    foreach (var w in sfWhere)
    {
        var hit = all.First(e => e.Archive == w.Split('@')[0] && e.Offset == Convert.ToUInt64(w.Split('@')[1].Replace("0x", ""), 16));
        var r = RageResource.Load(Path.Combine(sfRoot, hit.Archive), hit.ToCarved(), withGfx: false);
        Console.WriteLine($"== {hit.Display}");
        foreach (var (h, f) in RageForge.Core.World.MapPlacement.ReadFields(r)!)
            if (f.Size <= 160)
                Console.WriteLine($"  field 0x{h:x8} size {f.Size,4}: " + string.Join(" ", Enumerable.Range(0, (f.Size + 3) / 4).Select(i => $"{r.U32(f.Offset + 4 * i):x8}")));
    }
    return 0;
}

if (args is ["field-rows", var frRoot, var frWhere, var frField, var frStride])
{
    var all = GameIndexer.LoadCached(frRoot, GameIndexer.DefaultIndexDir);
    var hit = all.First(e => e.Archive == frWhere.Split('@')[0] && e.Offset == Convert.ToUInt64(frWhere.Split('@')[1].Replace("0x", ""), 16));
    var r = RageResource.Load(Path.Combine(frRoot, hit.Archive), hit.ToCarved(), withGfx: false);
    var (off, size) = RageForge.Core.World.MapPlacement.ReadFields(r)![Convert.ToUInt32(frField.Replace("0x", ""), 16)];
    int stride = Convert.ToInt32(frStride.Replace("0x", ""), 16);
    var own = RageForge.Core.World.MapPlacement.ReadFields(r)!;
    Console.WriteLine($"{hit.Display}: own 0x4a {(own.TryGetValue(0x4a, out var a4) ? r.U32(a4.Offset).ToString("x8") : "-")} own 0x4f {(own.TryGetValue(0x4f, out var a5) ? r.U64(a5.Offset).ToString("x16") : "-")}");
    for (int o = off; o + stride <= off + size; o += stride)
        Console.WriteLine($"  +0x{o - off:x3}: " + string.Join(" ", Enumerable.Range(0, stride / 4).Select(i => $"{r.U32(o + 4 * i):x8}")));
    return 0;
}

if (args is ["lod-links", var llRoot])
{
    var all = GameIndexer.LoadCached(llRoot, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    var blocks = all.Where(e => e.Tag is "mp" or "it").ToList();
    var info = new System.Collections.Concurrent.ConcurrentDictionary<IndexEntry, (ulong Own, ulong[] Children, int Count, (System.Numerics.Vector3 Pos, uint Arch, int Parent)[] Ents)>();
    Parallel.ForEach(blocks.GroupBy(b => b.Archive), g =>
    {
        using var fs = RageResource.OpenShared(Path.Combine(llRoot, g.Key));
        foreach (var blk in g)
        {
            try
            {
                var r = RageResource.Load(fs, blk.ToCarved(), withGfx: false);
                if (RageForge.Core.World.MapPlacement.ReadFields(r) is not { } f || !f.TryGetValue(RageForge.Core.World.MapPlacement.EntitiesField, out var ent)) continue;
                ulong own = f.TryGetValue(0x4f, out var o) && o.Size >= 8 ? r.U64(o.Offset) : 0;
                var children = new List<ulong>();
                if (f.TryGetValue(0xd3593fa6, out var c))
                    for (int q = c.Offset; q + 8 <= c.Offset + c.Size; q += 8)
                        if (r.U64(q) is var u && u != 0 && u != own) children.Add(u);
                var ents = new (System.Numerics.Vector3, uint, int)[ent.Size / 144];
                for (int k = 0; k < ents.Length; k++)
                {
                    int b0 = ent.Offset + k * 144;
                    ents[k] = (new System.Numerics.Vector3(r.F32(b0 + 0x38), r.F32(b0 + 0x3c), r.F32(b0 + 0x40)), r.U32(b0 + 0x44), r.U16(b0 + 0x5c));
                }
                info[blk] = (own, [.. children], ents.Length, ents);
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException) { }
        }
    });
    var byOwn = info.Where(kv => kv.Value.Own != 0).GroupBy(kv => kv.Value.Own).ToDictionary(g => g.Key, g => g.Select(x => x.Key).ToList());
    var parentOf = new Dictionary<IndexEntry, IndexEntry>();
    int ambiguous = 0;
    bool reverse = Environment.GetEnvironmentVariable("RAGEFORGE_REVERSE") == "1";
    foreach (var (blk, v) in info)
        foreach (var childId in v.Children)
            if (byOwn.TryGetValue(childId, out var kids))
            {
                if (kids.Count > 1) ambiguous++;
                if (reverse) parentOf[blk] = kids[0];
                else foreach (var kid in kids) parentOf.TryAdd(kid, blk);
            }
    Console.WriteLine($"{info.Count} blocks parsed, {byOwn.Count} distinct own ids, {parentOf.Count} blocks with a parent block, {ambiguous} ambiguous child ids");
    long withIndex = 0, linked = 0, close = 0, far = 0, outOfRange = 0, noParentBlock = 0;
    var farSamples = new List<string>();
    foreach (var (blk, v) in info)
    {
        foreach (var e in v.Ents)
        {
            if (e.Parent == 0xffff) continue;
            withIndex++;
            if (!parentOf.TryGetValue(blk, out var pb)) { noParentBlock++; continue; }
            var pv = info[pb];
            if (e.Parent >= pv.Count) { outOfRange++; continue; }
            linked++;
            var pe = pv.Ents[e.Parent];
            float reach = (lookup.Radius(pe.Arch) ?? 50f) * 1.5f + 30f;
            float d = System.Numerics.Vector2.Distance(new(e.Pos.X, e.Pos.Y), new(pe.Pos.X, pe.Pos.Y));
            if (d <= reach) close++; else { far++; if (farSamples.Count < 8) farSamples.Add($"{blk.Name}->{pb.Name} d {d:F0} reach {reach:F0}"); }
        }
    }
    Console.WriteLine($"entities with parent index: {withIndex:N0}; no parent block {noParentBlock:N0}; index out of range {outOfRange:N0}; linked {linked:N0}: close {close:N0}, far {far:N0}");
    foreach (var x in farSamples) Console.WriteLine("  far: " + x);
    long none = info.Values.Sum(v => (long)v.Ents.Count(e => e.Parent == 0xffff));
    Console.WriteLine($"entities with 0xffff (no parent): {none:N0}");
    return 0;
}

if (args is ["parent-fields", var pfRoot])
{
    var all = GameIndexer.LoadCached(pfRoot, GameIndexer.DefaultIndexDir);
    var highs = new System.Collections.Concurrent.ConcurrentDictionary<string, long>();
    var sizes = new System.Collections.Concurrent.ConcurrentDictionary<string, long>();
    Parallel.ForEach(all.Where(e => e.Tag is "mp" or "it").GroupBy(b => b.Archive), g =>
    {
        using var fs = RageResource.OpenShared(Path.Combine(pfRoot, g.Key));
        foreach (var blk in g)
        {
            try
            {
                var r = RageResource.Load(fs, blk.ToCarved(), withGfx: false);
                if (RageForge.Core.World.MapPlacement.ReadFields(r) is not { } f || !f.TryGetValue(RageForge.Core.World.MapPlacement.EntitiesField, out var ent)) continue;
                int parents = f.TryGetValue(0x4f, out var pf) ? pf.Size / 8 : 0;
                sizes.AddOrUpdate($"0x4f x{parents}, 0x4a x{(f.TryGetValue(0x4a, out var a4) ? a4.Size / 4 : 0)}", 1, (_, v) => v + 1);
                for (int k = 0; k < ent.Size / 144; k++)
                {
                    uint v = r.U32(ent.Offset + k * 144 + 0x5c);
                    string hi = (v >> 16) == 0xffff ? "ffff" : (v >> 16) < 16 ? $"{v >> 16}" : "big";
                    string lo = (v & 0xffff) == 0xffff ? "none" : "idx";
                    highs.AddOrUpdate($"parents={Math.Min(parents, 6)} hi={hi} lo={lo}", 1, (_, c) => c + 1);
                }
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException) { }
        }
    });
    foreach (var (k, v) in sizes.OrderByDescending(kv => kv.Value).Take(12)) Console.WriteLine($"  blocks {k}: {v:N0}");
    foreach (var (k, v) in highs.OrderByDescending(kv => kv.Value).Take(25)) Console.WriteLine($"  entities {k}: {v:N0}");
    return 0;
}

if (args is ["lod-links2", var l2Root])
{
    var all = GameIndexer.LoadCached(l2Root, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    var info = new System.Collections.Concurrent.ConcurrentDictionary<IndexEntry, (ulong Name, ulong[] Parents, (System.Numerics.Vector3 Pos, uint Arch, uint Link)[] Ents)>();
    Parallel.ForEach(all.Where(e => e.Tag is "mp" or "it").GroupBy(b => b.Archive), g =>
    {
        using var fs = RageResource.OpenShared(Path.Combine(l2Root, g.Key));
        foreach (var blk in g)
        {
            try
            {
                var r = RageResource.Load(fs, blk.ToCarved(), withGfx: false);
                if (RageForge.Core.World.MapPlacement.ReadFields(r) is not { } f || !f.TryGetValue(RageForge.Core.World.MapPlacement.EntitiesField, out var ent)) continue;
                ulong name = f.TryGetValue(0xd3593fa6, out var c) && c.Size >= 24 ? r.U64(c.Offset + 0x10) : 0;
                var parents = f.TryGetValue(0x4f, out var pf) ? Enumerable.Range(0, pf.Size / 8).Select(i => r.U64(pf.Offset + 8 * i)).ToArray() : [];
                var ents = new (System.Numerics.Vector3, uint, uint)[ent.Size / 144];
                for (int k = 0; k < ents.Length; k++)
                {
                    int b0 = ent.Offset + k * 144;
                    ents[k] = (new System.Numerics.Vector3(r.F32(b0 + 0x38), r.F32(b0 + 0x3c), r.F32(b0 + 0x40)), r.U32(b0 + 0x44), r.U32(b0 + 0x5c));
                }
                info[blk] = (name, parents, ents);
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException) { }
        }
    });
    var byName = new Dictionary<ulong, IndexEntry>();
    int dupNames = 0;
    foreach (var (blk, v) in info)
        if (v.Name != 0 && !byName.TryAdd(v.Name, blk)) dupNames++;
    long linked = 0, close = 0, far = 0, noBlock = 0, badSlot = 0, badIndex = 0, roots = 0;
    var samples = new List<string>();
    foreach (var (blk, v) in info)
        foreach (var e in v.Ents)
        {
            int idx = (int)(e.Link & 0xffff), slot = (int)(e.Link >> 16);
            if (idx == 0xffff) { roots++; continue; }
            if (Environment.GetEnvironmentVariable("RAGEFORGE_CONCAT") == "1")
            {
                slot = 0;
                while (slot < v.Parents.Length && byName.TryGetValue(v.Parents[slot], out var cb) && idx >= info[cb].Ents.Length)
                {
                    idx -= info[cb].Ents.Length;
                    slot++;
                }
            }
            else if (slot == 0xffff) slot = 0;
            if (slot >= v.Parents.Length)
            {
                badSlot++;
                if (samples.Count < 14 && badSlot % 20000 == 1) samples.Add($"slot {slot} (0x{slot:x}) idx {idx} but {v.Parents.Length} parents in {blk.Name} ({v.Ents.Length} ents) links: " + string.Join(" ", v.Ents.Take(10).Select(x => $"{x.Link:x8}")));
                continue;
            }
            if (!byName.TryGetValue(v.Parents[slot], out var pb)) { noBlock++; continue; }
            var pe = info[pb].Ents;
            if (idx >= pe.Length) { badIndex++; continue; }
            linked++;
            float reach = (lookup.Radius(pe[idx].Arch) ?? 50f) * 1.5f + 30f;
            float d = System.Numerics.Vector2.Distance(new(e.Pos.X, e.Pos.Y), new(pe[idx].Pos.X, pe[idx].Pos.Y));
            if (d <= reach) close++; else { far++; if (samples.Count < 6) samples.Add($"{blk.Name} -> {pb.Name}[{idx}] d {d:F0} reach {reach:F0}"); }
        }
    Console.WriteLine($"{info.Count} blocks, {byName.Count} named, {dupNames} duplicate names");
    Console.WriteLine($"roots {roots:N0}; parent block not found {noBlock:N0}; slot beyond list {badSlot:N0}; index beyond parent {badIndex:N0}; linked {linked:N0}: close {close:N0}, far {far:N0}");
    foreach (var x in samples) Console.WriteLine("  far: " + x);
    return 0;
}

if (args is ["decal-survey", var dsvRoot, var dsvPlace, var dsvRadius])
{
    var all = GameIndexer.LoadCached(dsvRoot, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    var place = all.First(e => e.Tag == "mp" && e.Name == dsvPlace);
    var center = new System.Numerics.Vector2(place.Bounds.X, place.Bounds.Y);
    float radius = float.Parse(dsvRadius, System.Globalization.CultureInfo.InvariantCulture);
    var archetypes = new HashSet<uint>();
    foreach (var blk in all.Where(e => e.Tag == "mp" && e.HasBounds && System.Numerics.Vector2.Distance(new(e.Bounds.X, e.Bounds.Y), center) <= radius + e.Bounds.W))
        if (RageForge.Core.World.MapPlacement.Parse(RageResource.Load(Path.Combine(dsvRoot, blk.Archive), blk.ToCarved(), withGfx: false)) is { } mp)
            foreach (var e in mp.Entities)
                if (System.Numerics.Vector2.Distance(new(e.Position.X, e.Position.Y), center) <= radius && !lookup.IsLodParent(e))
                    archetypes.Add(e.Archetype);
    var catalog = TextureCatalog.Build(dsvRoot).Resized(32, 1L << 28);
    var stats = new System.Collections.Concurrent.ConcurrentDictionary<string, (int Meshes, string Sample)>();
    Parallel.ForEach(archetypes, h =>
    {
        if (!lookup.Models.TryGetValue(h, out var m)) return;
        try
        {
            foreach (var mesh in Drawable.ExtractMeshes(RageResource.Load(Path.Combine(dsvRoot, m.Entry.Archive), m.Entry.ToCarved(), withGfx: true), catalog, m.Drawable))
            {
                if (mesh.Pass is not (MaterialPass.Decal or MaterialPass.Alpha)) continue;
                string va = mesh.Colors is { Length: > 0 } cs ? $"vtxA {cs.Where((_, i) => i % 4 == 3).Min()}-{cs.Where((_, i) => i % 4 == 3).Max()}" : "no vtx colors";
                bool texAlpha = mesh.Texture is { } t && Enumerable.Range(0, (int)(t.Width * t.Height)).Any(i => t.Rgba[4 * i + 3] < 250);
                string key = $"{mesh.Pass} {va} texAlpha={texAlpha} cutout={mesh.TextureCutout} terrain={mesh.Terrain is not null}";
                stats.AddOrUpdate(key, (1, m.Name), (_, v) => (v.Meshes + 1, v.Sample));
            }
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException) { }
    });
    foreach (var (k, v) in stats.OrderByDescending(kv => kv.Value.Meshes).Take(20))
        Console.WriteLine($"  {v.Meshes,6}  {k,-60} e.g. {v.Sample}");
    return 0;
}

if (args is ["near-blocks", var nbRoot, var nbX, var nbY])
{
    var all = GameIndexer.LoadCached(nbRoot, GameIndexer.DefaultIndexDir);
    var p = new System.Numerics.Vector2(float.Parse(nbX, System.Globalization.CultureInfo.InvariantCulture), float.Parse(nbY, System.Globalization.CultureInfo.InvariantCulture));
    foreach (var e in all.Where(e => e.Tag == "mp" && e.HasBounds && e.Bounds.W < 300).OrderBy(e => System.Numerics.Vector2.Distance(new(e.Bounds.X, e.Bounds.Y), p)).Take(8))
        Console.WriteLine($"{e.Name,-40} ({e.Bounds.X:F0}, {e.Bounds.Y:F0}, {e.Bounds.Z:F0}) r {e.Bounds.W:F0}");
    return 0;
}

if (args is ["dict-pairing", var dpRoot, var dpDict, var dpArchetypes])
{
    var all = GameIndexer.LoadCached(dpRoot, GameIndexer.DefaultIndexDir);
    IndexEntry At(string w) => all.First(e => e.Archive == w.Split('@')[0] && e.Offset == Convert.ToUInt64(w.Split('@')[1].Replace("0x", ""), 16));
    var dict = RageResource.Load(Path.Combine(dpRoot, At(dpDict).Archive), At(dpDict).ToCarved(), withGfx: false);
    var arch = RageResource.Load(Path.Combine(dpRoot, At(dpArchetypes).Archive), At(dpArchetypes).ToCarved(), withGfx: false);
    var fields = RageForge.Core.World.MapPlacement.ReadFields(arch)!;
    var (ao, asz) = fields[RageForge.Core.World.ArchetypeDefs.Field];
    var boxes = new Dictionary<uint, string>();
    for (int b = ao; b + 0xb8 <= ao + asz; b += 0xb8)
        boxes[arch.U32(b + 0x74)] = $"{arch.F32(b + 0x40):F3},{arch.F32(b + 0x44):F3},{arch.F32(b + 0x48):F3} .. {arch.F32(b + 0x4c):F3},{arch.F32(b + 0x50):F3},{arch.F32(b + 0x54):F3}";
    foreach (var (hash, d) in DrawableTree.Dictionary(dict)!)
    {
        string box = $"{dict.F32(d + 0x30):F3},{dict.F32(d + 0x34):F3},{dict.F32(d + 0x38):F3} .. {dict.F32(d + 0x40):F3},{dict.F32(d + 0x44):F3},{dict.F32(d + 0x48):F3}";
        var match = boxes.Where(kv => kv.Value == box).Select(kv => $"0x{kv.Key:x8}");
        Console.WriteLine($"slot hash 0x{hash:x8} @0x{d:x}: box {box}");
        Console.WriteLine($"    archetype of slot hash: {(boxes.TryGetValue(hash, out var own) ? own : "not in this file")}");
        Console.WriteLine($"    archetypes with identical box: {string.Join(", ", match)}");
    }
    return 0;
}

if (args is ["lod-float", var lfRoot, var lfPlace, var lfRadius])
{
    var all = GameIndexer.LoadCached(lfRoot, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    var place = all.First(e => e.Tag == "mp" && e.Name == lfPlace);
    var center = new System.Numerics.Vector2(place.Bounds.X, place.Bounds.Y);
    float radius = float.Parse(lfRadius, System.Globalization.CultureInfo.InvariantCulture);
    var rows = new List<(RageForge.Core.World.MapEntity E, string Block)>();
    foreach (var b in all.Where(e => e.Tag == "mp" && e.HasBounds && System.Numerics.Vector2.Distance(new(e.Bounds.X, e.Bounds.Y), center) <= radius + e.Bounds.W))
        if (RageForge.Core.World.MapPlacement.Parse(RageResource.Load(Path.Combine(lfRoot, b.Archive), b.ToCarved(), withGfx: false)) is { } mp)
            foreach (var e in mp.Entities)
                if (System.Numerics.Vector2.Distance(new(e.Position.X, e.Position.Y), center) <= radius
                    && lookup.Models.TryGetValue(e.Archetype, out var m) && (e.ChildLodDistance > 0 || m.Name.Contains("lod")))
                    rows.Add((e, b.Name));
    Console.WriteLine($"{rows.Count} LOD entities");
    var cache = new Dictionary<uint, (float MinZ, float MaxZ, string Name)>();
    foreach (var (e, block) in rows)
    {
        if (!cache.TryGetValue(e.Archetype, out var z))
        {
            var m = lookup.Models[e.Archetype];
            var meshes = Drawable.ExtractMeshes(RageResource.Load(Path.Combine(lfRoot, m.Entry.Archive), m.Entry.ToCarved(), withGfx: true), null, m.Drawable);
            float lo = float.MaxValue, hi = float.MinValue;
            foreach (var mesh in meshes) foreach (var p in mesh.Positions) { lo = MathF.Min(lo, p.Z); hi = MathF.Max(hi, p.Z); }
            cache[e.Archetype] = z = (lo, hi, m.Name);
        }
        float worldMin = e.Position.Z + z.MinZ * e.ScaleZ;
        if (worldMin > 60)
            Console.WriteLine($"  floating {z.Name} pos z {e.Position.Z:F1} local z {z.MinZ:F1}..{z.MaxZ:F1} -> world min {worldMin:F1} lod {e.LodDistance} child {e.ChildLodDistance} flags 0x{e.Flags:x8} block {block}");
    }
    return 0;
}

if (args is ["lod-stats", var lsRoot])
{
    var all = GameIndexer.LoadCached(lsRoot, GameIndexer.DefaultIndexDir);
    var lookup = ModelLookup.Build(all);
    Console.WriteLine($"dictionaries: {all.Count(e => e.Children is not null):N0} ({all.Sum(e => e.Children?.Length ?? 0):N0} models), archetype files: {all.Count(e => e.Archetypes is not null):N0}");
    Console.WriteLine($"lookup: {lookup.Models.Count:N0} models, {lookup.Archetypes.Count:N0} archetypes");
    foreach (var h in new uint[] { 0x4bf5cd37, 0x44a79688, 0x89f75ed5 })
        Console.WriteLine(lookup.Models.TryGetValue(h, out var m) ? $"  0x{h:x8} -> {m.Name} lod {(lookup.Archetypes.TryGetValue(h, out var a) ? a.LodDistance : 0)}" : $"  0x{h:x8} missing");
    return 0;
}

if (args is ["tag-stats", var tsRoot])
{
    var all = GameIndexer.LoadCached(tsRoot, GameIndexer.DefaultIndexDir);
    foreach (var g in all.GroupBy(e => e.Tag ?? "(none)").OrderByDescending(g => g.Count()))
        Console.WriteLine($"  {g.Key,-8} {g.Count(),8}  e.g. {string.Join(", ", g.Take(3).Select(e => e.Name))}");
    var lookup = all.Where(e => e.Tag is not null).GroupBy(e => RageForge.Core.Hashing.Joaat.Hash(e.Name)).ToDictionary(g => g.Key, g => g.First());
    foreach (var h in new uint[] { 0x4bf5cd37, 0x89f75ed5, 0x44a79688 })
        Console.WriteLine(lookup.TryGetValue(h, out var hit) ? $"  0x{h:x8} = {hit.Display} in {hit.Archive}" : $"  0x{h:x8} not named");
    return 0;
}

if (args is ["hash-hunt", var hhRoot, var hhHash, var hhSubs])
{
    var all = GameIndexer.LoadCached(hhRoot, GameIndexer.DefaultIndexDir);
    Console.WriteLine("subs of named models: " + string.Join(" ", all.Where(e => e.Tag is "dr" or "ft").GroupBy(e => $"{e.Tag}:{e.Sub}").Select(g => $"{g.Key}={g.Count()}")));
    Console.WriteLine("subs of unnamed resources: " + string.Join(" ", all.Where(e => e.Tag is null && e.Kind == ResourceKind.Resource).GroupBy(e => e.Sub).OrderByDescending(g => g.Count()).Take(12).Select(g => $"{g.Key}={g.Count()}")));
    uint target = Convert.ToUInt32(hhHash.Replace("0x", ""), 16);
    var subs = hhSubs.Split(',');
    Console.WriteLine("kinds of untagged entries: " + string.Join(" ", all.Where(e => e.Tag is null).GroupBy(e => $"{e.Kind}/{e.Sub}").OrderByDescending(g => g.Count()).Take(10).Select(g => $"{g.Key}={g.Count()}")));
    var pool = all.Where(e => e.Kind is ResourceKind.Resource or ResourceKind.RageObj
        && (subs.Contains(e.Tag ?? string.Empty) || e.Tag is null && (subs.Contains(e.Sub) || subs.Contains(e.Kind.ToString())))).ToList();
    Console.WriteLine($"searching {pool.Count} resources");
    int found = 0;
    Parallel.ForEach(pool.GroupBy(e => e.Archive), g =>
    {
        using var fs = RageResource.OpenShared(Path.Combine(hhRoot, g.Key));
        foreach (var e in g)
        {
            if (Volatile.Read(ref found) >= 3) return;
            try
            {
                var sys = RageResource.Load(fs, e.ToCarved(), withGfx: false).Sys;
                for (int o = 0; o + 4 <= sys.Length; o += 4)
                    if (BitConverter.ToUInt32(sys, o) == target)
                    {
                        Interlocked.Increment(ref found);
                        lock (all)
                        {
                            Console.WriteLine($"hit {e.Archive} 0x{e.Offset:x} sub {e.Sub} sys {sys.Length} at +0x{o:x}");
                            for (int k = 0; k < 0x60 && k + 16 <= sys.Length; k += 16)
                                Console.WriteLine($"  +0x{k:x2}: {BitConverter.ToUInt32(sys, k):x8} {BitConverter.ToUInt32(sys, k + 4):x8} {BitConverter.ToUInt32(sys, k + 8):x8} {BitConverter.ToUInt32(sys, k + 12):x8}");
                        }
                        break;
                    }
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException)
            {
            }
        }
    });
    return 0;
}

if (args is ["sys-dump", var sdRoot, var sdWhere, var sdStart, var sdLength])
{
    var all = GameIndexer.LoadCached(sdRoot, GameIndexer.DefaultIndexDir);
    var hit = all.First(e => e.Archive == sdWhere.Split('@')[0] && e.Offset == Convert.ToUInt64(sdWhere.Split('@')[1].Replace("0x", ""), 16));
    var r = RageResource.Load(Path.Combine(sdRoot, hit.Archive), hit.ToCarved(), withGfx: false);
    int from = Convert.ToInt32(sdStart.Replace("0x", ""), 16), len = Convert.ToInt32(sdLength.Replace("0x", ""), 16);
    for (int o = from; o < Math.Min(from + len, r.Sys.Length - 15); o += 16)
        Console.WriteLine($"  +0x{o:x4}: {r.U32(o):x8} {r.U32(o + 4):x8} {r.U32(o + 8):x8} {r.U32(o + 12):x8}");
    return 0;
}

if (args is ["interior-header", var ihRoot, var ihName])
{
    var all = GameIndexer.LoadCached(ihRoot, GameIndexer.DefaultIndexDir);
    var hit = ihName.Contains('@')
        ? all.First(e => e.Archive == ihName.Split('@')[0] && e.Offset == Convert.ToUInt64(ihName.Split('@')[1].Replace("0x", ""), 16))
        : all.First(e => e.Tag == "it" && e.Name == ihName);
    var r = RageResource.Load(Path.Combine(ihRoot, hit.Archive), hit.ToCarved(), withGfx: false);
    Console.WriteLine($"sys {r.Sys.Length} bytes");
    for (int o = 0; o < Math.Min(0x100, r.Sys.Length); o += 16)
        Console.WriteLine($"  +0x{o:x3}: {r.U32(o):x8} {r.U32(o + 4):x8} {r.U32(o + 8):x8} {r.U32(o + 12):x8}");
    if (RageForge.Core.World.MapPlacement.ReadFields(r) is { } fields)
        foreach (var (h, f) in fields)
            Console.WriteLine($"  field 0x{h:x8} at 0x{f.Offset:x} size {f.Size}");
    return 0;
}

if (args is ["placement-survey", var svRoot, var svArchive])
{
    var all = GameIndexer.LoadCached(svRoot, GameIndexer.DefaultIndexDir);
    var res = all.Where(e => e.Archive == svArchive && e.Kind == ResourceKind.Resource && e.Tag is null).ToList();
    var survPath = Path.Combine(svRoot, svArchive);
    var bySub = res.GroupBy(e => e.Sub).Select(g => $"r{g.Key}={g.Count()}");
    Console.WriteLine($"unnamed resources: {string.Join(" ", bySub)}");
    var stats = new System.Collections.Concurrent.ConcurrentDictionary<string, int>();
    var fieldFreq = new System.Collections.Concurrent.ConcurrentDictionary<uint, int>();
    var samples = new System.Collections.Concurrent.ConcurrentBag<string>();
    Parallel.ForEach(res.Where(e => e.Sub == "7a"), () => RageResource.OpenShared(survPath), (e, _, fs) =>
    {
        try
        {
            var r = RageResource.Load(fs, e.ToCarved(), withGfx: false);
            int? table = r.SysOff(r.U64(0x38));
            int n = r.U16(0x4c);
            if (table is not { } t || n is 0 or > 512) { stats.AddOrUpdate("no table", 1, (_, c) => c + 1); return fs; }
            int ok = 0;
            uint entCount = 0;
            for (int i = 0; i < n; i++)
            {
                int row = t + 16 * i;
                uint h = r.U32(row), size = r.U32(row + 4);
                if (r.SysOff(r.U64(row + 8)) is null) break;
                ok++;
                fieldFreq.AddOrUpdate(h, 1, (_, c) => c + 1);
                if (h == 0xce501483) entCount = size / 144;
            }
            string kind = ok == n ? (entCount > 0 ? "table+entities" : "table, no 0xce501483") : $"table broken {ok}/{n}";
            stats.AddOrUpdate(kind, 1, (_, c) => c + 1);
            if (entCount > 0 && samples.Count < 12) samples.Add($"@0x{e.Offset:x} fields {n} entities {entCount}");
        }
        catch { stats.AddOrUpdate("error", 1, (_, c) => c + 1); }
        return fs;
    }, fs => fs.Dispose());
    foreach (var kv in stats.OrderByDescending(k => k.Value)) Console.WriteLine($"  {kv.Value,7:N0}  {kv.Key}");
    foreach (var s in samples) Console.WriteLine("  " + s);
    Console.WriteLine("most common field hashes:");
    foreach (var kv in fieldFreq.OrderByDescending(k => k.Value).Take(25)) Console.WriteLine($"  0x{kv.Key:x8} {kv.Value,7:N0}");
    return 0;
}

if (args is ["memory", var memRoot])
{
    long Mb() { GC.Collect(); GC.WaitForPendingFinalizers(); GC.Collect(); return GC.GetTotalMemory(true) >> 20; }
    long m0 = Mb();
    var idx = GameIndexer.LoadCached(memRoot, GameIndexer.DefaultIndexDir);
    long m1 = Mb();
    Console.WriteLine($"index: {idx.Count:N0} entries, {m1 - m0} MB managed");
    var cat = TextureCatalog.Build(memRoot);
    long m2 = Mb();
    Console.WriteLine($"texture catalog: {cat.Count:N0} textures, {m2 - m1} MB managed");
    Console.WriteLine($"process working set: {Environment.WorkingSet >> 20} MB");
    GC.KeepAlive(idx);
    GC.KeepAlive(cat);
    return 0;
}

if (args is ["drawables", var dpath, ..])
{
    if (!File.Exists(dpath)) { Console.Error.WriteLine($"File not found: {dpath}"); return 1; }
    ulong? dmax = args.Length >= 3 && ulong.TryParse(args[2], out var dm) ? dm * (1UL << 20) : null;
    ulong dstart = args.Length >= 4 && ulong.TryParse(args[3], out var ds) ? ds * (1UL << 20) : 0;

    Console.Error.Write("Scanning... ");
    var entries = Rpf9Carver.ScanArchive(dpath,
        (done, total) => Console.Error.Write($"\rScanning... {100.0 * done / total:F0}%   "), dmax, dstart);
    Console.Error.WriteLine("\rScanned.            ");

    int tagged = 0, drawables = 0, totalGeom = 0;
    long totalVerts = 0;
    var samples = new List<string>();
    foreach (var e in entries.Where(e => e.Kind is ResourceKind.Resource or ResourceKind.RageObj))
    {
        try
        {
            var sysOnly = RageResource.Load(dpath, e, withGfx: false);
            var nm = RageResource.FindResourceName(sysOnly.Sys);
            if (nm is not { } found || found.Tag is not ("dr" or "ft"))
                continue;
            tagged++;

            var r = RageResource.Load(dpath, e, withGfx: true);
            var bufs = MeshBlob.FindBuffers(r);
            var geoms = Geometries.Find(r, bufs);
            if (geoms.Count > 0)
            {
                drawables++;
                totalGeom += geoms.Count;
                long verts = geoms.Sum(g => (long)(bufs[g.VertexBuffer].MeshBlob?.VertexCount ?? 0));
                totalVerts += verts;
                if (samples.Count < 15)
                    samples.Add($"{e.Id}  {found.Name}.#{found.Tag}  {geoms.Count} geom, {verts} verts");
            }
        }
        catch { }
    }

    Console.WriteLine($"\n.#dr/.#ft resources: {tagged}   decodable drawables: {drawables}  ({totalGeom} geometries, {totalVerts:N0} vertices)");
    foreach (var s in samples)
        Console.WriteLine($"  {s}");
    return 0;
}

if (args is ["carve", var carvePath, ..])
{
    if (!File.Exists(carvePath))
    {
        Console.Error.WriteLine($"File not found: {carvePath}");
        return 1;
    }

    ulong? maxBytes = args.Length >= 3 && ulong.TryParse(args[2], out var limitMb) ? limitMb * (1UL << 20) : null;
    ulong startBytes = args.Length >= 4 && ulong.TryParse(args[3], out var startMb) ? startMb * (1UL << 20) : 0;

    Console.Error.Write("Scanning... ");
    var sw = System.Diagnostics.Stopwatch.StartNew();
    var entries = Rpf9Carver.ScanArchive(carvePath,
        (done, total) => Console.Error.Write($"\rScanning... {100.0 * done / total:F0}%   "), maxBytes, startBytes);
    Console.Error.WriteLine($"\rScanned in {sw.Elapsed.TotalSeconds:F1}s         ");

    var byKind = entries.GroupBy(e => e.Kind)
        .Select(g => (Kind: g.Key, Count: g.Count(), Mb: g.Sum(e => (double)e.Usize) / (1 << 20)))
        .OrderByDescending(x => x.Count);
    Console.WriteLine($"\n{entries.Count} entries:");
    foreach (var (kind, count, mb) in byKind)
        Console.WriteLine($"  {kind,-10} {count,7}  {mb,10:F1} MB");

    var subHist = entries.Where(e => e.Kind == ResourceKind.Resource)
        .GroupBy(e => e.Sub).Select(g => (Sub: g.Key, Count: g.Count()))
        .OrderByDescending(x => x.Count);
    Console.WriteLine("\nResource sub-types (type id):");
    foreach (var (sub, count) in subHist)
        Console.WriteLine($"  r{sub,-6} {count}");
    return 0;
}

Console.WriteLine("rageforge-probe - RageForge reverse-engineering probes");
Console.WriteLine();
Console.WriteLine("  rageforge-probe entity-schema <root>");
Console.WriteLine("  rageforge-probe tint-check <root> <everyNthBlock> <models>");
Console.WriteLine("  rageforge-probe schema-dump <root> <block>");
Console.WriteLine("  rageforge-probe lod-links3 <root>");
Console.WriteLine("  rageforge-probe block-parents <root> <block>");
Console.WriteLine("  rageforge-probe lod-links4 <root>");
Console.WriteLine("  rageforge-probe tier-diff <root> [x y radius]");
Console.WriteLine("  rageforge-probe near-entities <root> <x> <y> <radius>");
Console.WriteLine("  rageforge-probe lod-levels <root> <take>");
Console.WriteLine("  rageforge-probe lod-dict <root> <take>");
Console.WriteLine("  rageforge-probe ped-parts <root> <prefix> ...");
Console.WriteLine("  rageforge-probe awc-multi <root> <take>");
Console.WriteLine("  rageforge-probe awc-info <root> <take>");
Console.WriteLine("  rageforge-probe awc-offset <root> <archive> <hexOffset>");
Console.WriteLine("  rageforge-probe awc-export <root> <archive> <hexOffset> <out.json>");
Console.WriteLine("  rageforge-probe radio-export <root> <out.json>");
Console.WriteLine("  rageforge-probe station-registry <root>");
Console.WriteLine("  rageforge-probe config-survey <root> <needle> [take] [show]");
Console.WriteLine("  rageforge-probe config-kind <root> <blob> <kindHex> [take]");
Console.WriteLine("  rageforge-probe config-strings <root> <blob> <needle> [take]");
Console.WriteLine("  rageforge-probe config-refs <root> <blob> <key...>");
Console.WriteLine("  rageforge-probe area-stats <root> <place> <radius>");
Console.WriteLine("  rageforge-probe load-profile <root> <place> <radius>");
Console.WriteLine("  rageforge-probe scene-stats <root> <archive> <offset>");
Console.WriteLine("  rageforge-probe placement <root> <archive> <offset>");
Console.WriteLine("  rageforge-probe world-survey <root> <place> <radius>");
Console.WriteLine("  rageforge-probe interior-link <root> <place> <interior> <radius>");
Console.WriteLine("  rageforge-probe drawable-tree <root> <name>");
Console.WriteLine("  rageforge-probe parent-probe <root> <place> <radius>");
Console.WriteLine("  rageforge-probe entity-raw <root> <where> <count>");
Console.WriteLine("  rageforge-probe dict-show <root> <where>");
Console.WriteLine("  rageforge-probe lod-uvs <root> <place> <radius>");
Console.WriteLine("  rageforge-probe blob-dump <root> <name>");
Console.WriteLine("  rageforge-probe mesh-info <root> <name>");
Console.WriteLine("  rageforge-probe bad-geom <root> <place> <radius>");
Console.WriteLine("  rageforge-probe shader-survey <root> <place> <radius>");
Console.WriteLine("  rageforge-probe field-entities <root> <where> <field> <count>");
Console.WriteLine("  rageforge-probe who-places <root> <name> <x> <y> <radius>");
Console.WriteLine("  rageforge-probe small-fields <root> <where...>");
Console.WriteLine("  rageforge-probe field-rows <root> <where> <field> <stride>");
Console.WriteLine("  rageforge-probe lod-links <root>");
Console.WriteLine("  rageforge-probe parent-fields <root>");
Console.WriteLine("  rageforge-probe lod-links2 <l2Root>");
Console.WriteLine("  rageforge-probe decal-survey <root> <place> <radius>");
Console.WriteLine("  rageforge-probe near-blocks <root> <x> <y>");
Console.WriteLine("  rageforge-probe dict-pairing <root> <dict> <archetypes>");
Console.WriteLine("  rageforge-probe lod-float <root> <place> <radius>");
Console.WriteLine("  rageforge-probe lod-stats <root>");
Console.WriteLine("  rageforge-probe tag-stats <root>");
Console.WriteLine("  rageforge-probe hash-hunt <root> <hash> <subs>");
Console.WriteLine("  rageforge-probe sys-dump <root> <where> <start> <length>");
Console.WriteLine("  rageforge-probe interior-header <root> <name>");
Console.WriteLine("  rageforge-probe placement-survey <root> <archive>");
Console.WriteLine("  rageforge-probe find-u32 <root> <archive> <out> <values...>");
Console.WriteLine("  rageforge-probe pso-find <root> <archive> <out> <names...>");
Console.WriteLine("  rageforge-probe memory <root>");
Console.WriteLine("  rageforge-probe txd-probe <archive> ...");
Console.WriteLine("  rageforge-probe audio-export <archive> <index> <out>");
Console.WriteLine("  rageforge-probe export-glb <archive> <maxMb> <startMb> <out>");
Console.WriteLine("  rageforge-probe drawables <archive> ...");
Console.WriteLine("  rageforge-probe carve <archive> ...");
return args.Length == 0 ? 0 : 1;
