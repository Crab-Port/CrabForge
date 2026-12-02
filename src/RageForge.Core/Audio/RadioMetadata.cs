/* RAGEFORGE - Radio Bank Metadata */

using System.Buffers.Binary;
using System.Text;
using System.Text.RegularExpressions;
using RageForge.Core.Hashing;

namespace RageForge.Core.Audio;

public sealed record RadioStation(string Key, string DisplayName);

public sealed record RadioSongName(string Name, uint HashB, int SoundRecordIndex);

public sealed record RadioArtist(string Name, uint Hash, int SoundRecordIndex);

public sealed record RadioMusicRecord(uint HashA, uint HashB, uint StreamId, int DurationMs, ushort ConfigId);

public readonly record struct IndexedConfigRecord(uint Key, int DataOffset, int Length, byte Kind);

public enum RadioPoolKind
{
    Songs,
    SongsWithTransitions,
    FullSongRadio,
    PreSong,
    Host,
    Ads,
    Idents,
    Jingles,
    News,
    Weather,
    Other,
}

public sealed record RadioNamedPool(
    uint Key,
    string Name,
    int Count,
    uint GroupId,
    uint Flags,
    byte KindHint,
    RadioPoolKind Kind);

public sealed record RadioNamedListEntry(string Name, uint Value);

public sealed record RadioNamedList(
    uint Key,
    string Name,
    uint HeaderValue,
    IReadOnlyList<RadioNamedListEntry> Entries);

public sealed record RadioCuePair(uint MarkerHash, uint SampleOffset);

public sealed record RadioTrackCue(
    uint Key,
    uint SoundId,
    IReadOnlyList<RadioCuePair> Cues);

public sealed record RadioStationTrackList(
    uint SettingsKey,
    uint ListKey,
    byte ListKind,
    string Type,
    uint GroupId,
    IReadOnlyList<uint> SoundIds);

public sealed record RadioStationSchedule(
    RadioStation Station,
    IReadOnlyList<RadioStationTrackList> Lists,
    IReadOnlyList<RadioTrackCue> Tracks);

public sealed record RadioStationPools(
    RadioStation Station,
    IReadOnlyList<RadioNamedPool> Pools,
    IReadOnlyList<RadioNamedList> Lists);

public sealed record RadioSchedule(
    IReadOnlyList<RadioStation> Stations,
    IReadOnlyList<RadioNamedPool> Pools,
    IReadOnlyList<RadioNamedList> Lists,
    IReadOnlyList<RadioStationPools> StationPools,
    IReadOnlyList<RadioNamedPool> UnassignedPools);

public enum RadioBankKind
{
    Music,
    Mix,
    Host,
}

public static partial class RadioMetadata
{
    public const string StationPrefix = "Core.RadioStation.";

    public const ulong MinBankSize = 30UL << 20;

    public const int MaxMusicStreams = 250;

    [GeneratedRegex(@"Core\.RadioStation\.([A-Za-z0-9_]+)")]
    private static partial Regex StationKeyPattern();

    public static IReadOnlyList<RadioStation> ParseStationRegistry(string text)
    {
        if (string.IsNullOrEmpty(text))
            return [];

        var stations = new List<RadioStation>();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (Match match in StationKeyPattern().Matches(text))
        {
            var key = match.Value;
            if (!seen.Add(key))
                continue;
            stations.Add(new RadioStation(key, FormatStationName(match.Groups[1].Value)));
        }
        return stations;
    }

    public static string FormatStationName(string identifier)
    {
        if (string.IsNullOrWhiteSpace(identifier))
            return string.Empty;

        var parts = identifier.Split(new[] { '_', '-', '.' }, StringSplitOptions.RemoveEmptyEntries);
        var sb = new StringBuilder(identifier.Length);
        foreach (var part in parts)
        {
            if (sb.Length > 0)
                sb.Append(' ');
            AppendToken(sb, part);
        }
        return sb.ToString();
    }

    private static readonly HashSet<string> PreservedAcronyms = new(StringComparer.OrdinalIgnoreCase)
    {
        "FM", "AM", "DJ", "HD", "TV", "MC", "VIP", "USA", "UK",
    };

    private static void AppendToken(StringBuilder sb, string token)
    {
        if (token.Length == 0)
            return;

        if (PreservedAcronyms.Contains(token))
        {
            sb.Append(token.ToUpperInvariant());
            return;
        }

        bool allUpper = true, allLower = true;
        foreach (var c in token)
        {
            if (char.IsLetter(c) && !char.IsUpper(c)) allUpper = false;
            if (char.IsLetter(c) && !char.IsLower(c)) allLower = false;
        }

        if (!allUpper && !allLower)
        {
            sb.Append(token);
            return;
        }

        sb.Append(char.ToUpperInvariant(token[0]));
        for (int i = 1; i < token.Length; i++)
            sb.Append(char.ToLowerInvariant(token[i]));
    }

    public static RadioBankKind? Classify(ulong size, int streamCount, AudioGroup group)
    {
        if (streamCount < 2 || streamCount > MaxMusicStreams)
            return null;

        if (size >= MinBankSize)
            return streamCount == 2 ? RadioBankKind.Mix : RadioBankKind.Music;

        bool musicGroup = group is AudioGroup.MusicAndStreams or AudioGroup.MultichannelStems;
        if (!musicGroup)
            return null;

        return streamCount == 2 ? RadioBankKind.Mix : RadioBankKind.Music;
    }

    /// <summary>
    /// User labels such as "Example FM Host Voice Lines" identify voice-line banks that are
    /// deliberately outside the music/song catalog.
    /// </summary>
    public static bool LooksLikeHostVoiceLabel(string? label)
    {
        if (string.IsNullOrWhiteSpace(label))
            return false;

        return HasWord(label, "host")
            || label.Contains("voice line", StringComparison.OrdinalIgnoreCase)
            || label.Contains("voice-line", StringComparison.OrdinalIgnoreCase)
            || label.Contains("voiceline", StringComparison.OrdinalIgnoreCase)
            || label.Contains("dj voice", StringComparison.OrdinalIgnoreCase);
    }

    /// <summary>
    /// Loose shape filter for unlabeled dialogue/voice banks that may be station host pools.
    /// Label matching remains the authoritative assignment.
    /// </summary>
    public static bool LooksLikeHostCandidate(int streamCount, AudioGroup group) =>
        streamCount is >= 50 and <= 500
        && group is AudioGroup.DialogueAndVoice or AudioGroup.LargeSfxBanks;

    /// <summary>
    /// Narrower anchor shape for the unassigned-host shortlist: large-SFX bank,
    /// 5-30 MiB, 50-500 streams, and short clips (at most 10 s).
    /// </summary>
    public static bool LooksLikeHostAnchorShape(ulong size, int streamCount, AudioGroup group, float maxTrackSeconds) =>
        streamCount is >= 50 and <= 500
        && group == AudioGroup.LargeSfxBanks
        && size is >= 5UL * 1024 * 1024 and <= 30UL * 1024 * 1024
        && maxTrackSeconds <= 10f;

    private static bool HasWord(string text, string word)
    {
        int at = 0;
        while ((at = text.IndexOf(word, at, StringComparison.OrdinalIgnoreCase)) >= 0)
        {
            bool startsWord = at == 0 || !char.IsLetterOrDigit(text[at - 1]);
            int end = at + word.Length;
            bool endsWord = end == text.Length || !char.IsLetterOrDigit(text[end]);
            if (startsWord && endsWord)
                return true;
            at = end;
        }
        return false;
    }

    /// <summary>
    /// Matches a host-line label to a station by normalized prefix, so
    /// "Example FM Host Voice Lines" belongs to "Example FM".
    /// </summary>
    public static bool LabelTargetsStation(string? label, string? stationName)
    {
        string station = NormalizeLabelToken(stationName);
        if (station.Length == 0)
            return false;

        return NormalizeLabelToken(label).StartsWith(station, StringComparison.Ordinal);
    }

    private static string NormalizeLabelToken(string? value)
    {
        if (string.IsNullOrWhiteSpace(value))
            return string.Empty;

        var sb = new StringBuilder(value.Length);
        foreach (char c in value)
            if (char.IsLetterOrDigit(c))
                sb.Append(char.ToLowerInvariant(c));
        return sb.ToString();
    }

    public const uint ConfigMagic = 0x045A88EA;

    private static ReadOnlySpan<byte> MusicMarker => [0x0C, 0x01];
    private static ReadOnlySpan<byte> MusicConfigMarker => [0x02, 0x00, 0x0C, 0x00];
    private static ReadOnlySpan<byte> MusicTailMarker => [0x00, 0x00, 0x02, 0x23];

    public static bool TryParseIndexedConfig(ReadOnlySpan<byte> data, out IReadOnlyList<IndexedConfigRecord> records)
    {
        records = [];
        if (data.Length < 32)
            return false;
        uint family = BinaryPrimitives.ReadUInt32LittleEndian(data);
        uint size = BinaryPrimitives.ReadUInt32LittleEndian(data[4..]);
        if (family > 65535 || size < 5 || size > data.Length - 28)
            return false;
        if (BinaryPrimitives.ReadUInt32LittleEndian(data[8..]) != ConfigMagic)
            return false;

        int indexAt = 8 + (int)size;
        if (indexAt + 20 > data.Length)
            return false;
        if (BinaryPrimitives.ReadUInt32LittleEndian(data[indexAt..]) != 4
            || BinaryPrimitives.ReadUInt32LittleEndian(data[(indexAt + 4)..]) != 0
            || BinaryPrimitives.ReadUInt32LittleEndian(data[(indexAt + 8)..]) != 4
            || BinaryPrimitives.ReadUInt32LittleEndian(data[(indexAt + 12)..]) != 0)
            return false;

        int count = BinaryPrimitives.ReadInt32LittleEndian(data[(indexAt + 16)..]);
        if (count <= 0 || count > (data.Length - indexAt - 20) / 8)
            return false;

        var entries = new (uint Key, int Offset)[count];
        var offsets = new int[count];
        for (int i = 0; i < count; i++)
        {
            int at = indexAt + 20 + i * 8;
            uint key = BinaryPrimitives.ReadUInt32LittleEndian(data[at..]);
            int offset = (int)BinaryPrimitives.ReadUInt32LittleEndian(data[(at + 4)..]);
            if (offset < 4 || offset >= size)
                return false;
            entries[i] = (key, offset);
            offsets[i] = offset;
        }

        Array.Sort(offsets);
        if (offsets[0] != 4)
            return false;
        var lengths = new Dictionary<int, int>(count);
        for (int i = 0; i < count; i++)
        {
            int end = i + 1 < count ? offsets[i + 1] : (int)size;
            if (end <= offsets[i])
                return false;
            lengths[offsets[i]] = end - offsets[i];
        }

        var result = new List<IndexedConfigRecord>(count);
        foreach (var (key, offset) in entries)
        {
            int length = lengths[offset];
            int dataOffset = 8 + offset;
            if (dataOffset + length > data.Length)
                return false;
            result.Add(new IndexedConfigRecord(key, dataOffset, length, data[dataOffset]));
        }
        records = result;
        return true;
    }

    /// <summary>
    /// Parses 0x69 named pool/sound records. Observed layout (104 bytes):
    /// kind at 0, NUL-terminated name at +5 (64 bytes), u32 group id at +0x48,
    /// u32 flags at +0x4c, byte kind hint at +0x60, u32 count at +0x64.
    /// </summary>
    public static IReadOnlyList<RadioNamedPool> ParseNamedPools(ReadOnlySpan<byte> gameConfig)
    {
        if (!TryParseIndexedConfig(gameConfig, out var records))
            return [];

        var result = new List<RadioNamedPool>();
        foreach (var record in records)
        {
            if (record.Kind != 0x69 || record.Length < 104)
                continue;
            var span = gameConfig.Slice(record.DataOffset, record.Length);
            string name = ReadFixedString(span, 5, 64);
            if (name.Length < 1 || name.Any(c => c < 0x20 || c > 0x7E))
                continue;
            int count = (int)BinaryPrimitives.ReadUInt32LittleEndian(span[100..]);
            if (count < 0) continue;
            result.Add(new RadioNamedPool(
                record.Key,
                name,
                count,
                BinaryPrimitives.ReadUInt32LittleEndian(span[72..]),
                BinaryPrimitives.ReadUInt32LittleEndian(span[76..]),
                span[96],
                ClassifyPoolName(name)));
        }
        return result;
    }

    /// <summary>
    /// Parses 0x67 named string-list records. Observed layout:
    /// u16 element count at +6, first 64-byte name at +8, then count-1 entries of
    /// 64-byte name + u32 value (68 bytes each).
    /// </summary>
    public static IReadOnlyList<RadioNamedList> ParseNamedLists(ReadOnlySpan<byte> gameConfig)
    {
        if (!TryParseIndexedConfig(gameConfig, out var records))
            return [];

        var result = new List<RadioNamedList>();
        foreach (var record in records)
        {
            if (record.Kind != 0x67 || record.Length < 8)
                continue;
            var span = gameConfig.Slice(record.DataOffset, record.Length);
            int count = BinaryPrimitives.ReadUInt16LittleEndian(span[6..]);
            if (count < 1 || (long)8 + (long)count * 68 > span.Length)
                continue;
            string listName = ReadFixedString(span, 8, 64);
            if (listName.Length < 1 || listName.Any(c => c < 0x20 || c > 0x7E))
                continue;

            var entries = new List<RadioNamedListEntry>(Math.Max(0, count - 1));
            for (int i = 1; i < count; i++)
            {
                int at = 8 + i * 68;
                string entryName = ReadFixedString(span, at, 64);
                if (entryName.Length == 0) continue;
                entries.Add(new RadioNamedListEntry(
                    entryName,
                    BinaryPrimitives.ReadUInt32LittleEndian(span[(at + 64)..])));
            }
            result.Add(new RadioNamedList(
                record.Key,
                listName,
                span.Length >= 0x4C ? BinaryPrimitives.ReadUInt32LittleEndian(span[0x48..]) : 0,
                entries));
        }
        return result;
    }

    public static RadioSchedule ParseSchedule(ReadOnlySpan<byte> gameConfig, string? stationRegistryText = null)
    {
        var stations = string.IsNullOrWhiteSpace(stationRegistryText)
            ? []
            : ParseStationRegistry(stationRegistryText);
        var pools = ParseNamedPools(gameConfig);
        var lists = ParseNamedLists(gameConfig);

        var stationPools = new List<RadioStationPools>(stations.Count);
        var assigned = new HashSet<uint>();
        foreach (var station in stations)
        {
            var stationPoolList = pools
                .Where(p => RecordTargetsStation(p.Name, station))
                .ToList();
            var stationListList = lists
                .Where(l => RecordTargetsStation(l.Name, station))
                .ToList();
            foreach (var pool in stationPoolList) assigned.Add(pool.Key);
            stationPools.Add(new RadioStationPools(station, stationPoolList, stationListList));
        }

        var unassigned = pools.Where(p => !assigned.Contains(p.Key)).ToList();
        return new RadioSchedule(stations, pools, lists, stationPools, unassigned);
    }

    /// <summary>
    /// Parses 0x13 cue tables. Observed layout: 12-byte header, u32 pair count at +8,
    /// then count pairs of (u32 marker hash, u32 sample offset). The first pair is
    /// (0, sound id); the remaining pairs are cue markers such as INTRO_START/END.
    /// </summary>
    public static IReadOnlyList<RadioTrackCue> ParseTrackCues(ReadOnlySpan<byte> gameConfig)
    {
        if (!TryParseIndexedConfig(gameConfig, out var records))
            return [];

        var result = new List<RadioTrackCue>();
        foreach (var record in records)
        {
            if (record.Kind != 0x13 || record.Length < 20)
                continue;
            var span = gameConfig.Slice(record.DataOffset, record.Length);
            int count = (int)BinaryPrimitives.ReadUInt32LittleEndian(span[8..]);
            if (count < 1 || count > 100_000 || 12L + count * 8L > span.Length)
                continue;
            if (BinaryPrimitives.ReadUInt32LittleEndian(span[12..]) != 0)
                continue;

            uint soundId = BinaryPrimitives.ReadUInt32LittleEndian(span[16..]);
            var cues = new List<RadioCuePair>(count - 1);
            for (int i = 1; i < count; i++)
            {
                int at = 12 + i * 8;
                cues.Add(new RadioCuePair(
                    BinaryPrimitives.ReadUInt32LittleEndian(span[at..]),
                    BinaryPrimitives.ReadUInt32LittleEndian(span[(at + 4)..])));
            }
            result.Add(new RadioTrackCue(record.Key, soundId, cues));
        }
        return result;
    }

    /// <summary>
    /// Resolves native station settings records (kind 0x11) to their adjacent
    /// sound-id lists (kind 0x02/0x8F) or inline ADS lists, then attaches any
    /// matching 0x13 cue table by sound id.
    /// </summary>
    public static IReadOnlyList<RadioStationSchedule> ParseStationSchedules(
        ReadOnlySpan<byte> gameConfig,
        string? stationRegistryText = null)
    {
        if (string.IsNullOrWhiteSpace(stationRegistryText)
            || !TryParseIndexedConfig(gameConfig, out var records))
            return [];

        var stations = ParseStationRegistry(stationRegistryText);
        var ordered = records.OrderBy(r => r.DataOffset).ToList();
        var cues = ParseTrackCues(gameConfig)
            .GroupBy(c => c.SoundId)
            .ToDictionary(g => g.Key, g => g.First());
        var result = new List<RadioStationSchedule>(stations.Count);
        string[] types = ["MUSIC", "IDENT", "ADS", "NEWS", "WEATHER", "HOST", "JINGLE"];

        foreach (var station in stations)
        {
            var lists = new List<RadioStationTrackList>();
            var tracks = new List<RadioTrackCue>();
            var seenTracks = new HashSet<uint>();
            var candidates = new List<(string Type, uint Key)>();
            string id = StationIdentifier(station.Key);
            foreach (string type in types)
            {
                candidates.Add((type, Joaat.Hash(station.Key + "_" + type)));
            }
            candidates.Add(("ADS", Joaat.Hash("RADIO_" + id + "_ADS")));

            foreach (var (type, settingsKey) in candidates)
            {
                int pos = ordered.FindIndex(r => r.Key == settingsKey);
                if (pos < 0) continue;
                var settings = ordered[pos];
                if (settings.Kind != 0x11 || settings.Length < 12) continue;
                var next = pos + 1 < ordered.Count ? ordered[pos + 1] : default;
                if (!TryReadTrackList(gameConfig, settings, next, out uint listKey, out byte listKind, out var soundIds))
                    continue;

                uint groupId = BinaryPrimitives.ReadUInt32LittleEndian(
                    gameConfig.Slice(settings.DataOffset + 8, 4));
                lists.Add(new RadioStationTrackList(settingsKey, listKey, listKind, type, groupId, soundIds));
                foreach (uint soundId in soundIds)
                {
                    if (cues.TryGetValue(soundId, out var cue) && seenTracks.Add(soundId))
                        tracks.Add(cue);
                }
            }

            result.Add(new RadioStationSchedule(station, lists, tracks));
        }
        return result;
    }

    private static bool TryReadTrackList(
        ReadOnlySpan<byte> data,
        IndexedConfigRecord settings,
        IndexedConfigRecord next,
        out uint listKey,
        out byte listKind,
        out IReadOnlyList<uint> soundIds)
    {
        listKey = 0;
        listKind = 0;
        soundIds = [];

        if (next.Length >= 12 && next.Kind is 0x02 or 0x8F)
        {
            var span = data.Slice(next.DataOffset, next.Length);
            int count = (int)BinaryPrimitives.ReadUInt32LittleEndian(span[8..]);
            if (count > 0 && count <= 100_000 && 12L + count * 4L <= span.Length)
            {
                var ids = new uint[count];
                for (int i = 0; i < count; i++)
                    ids[i] = BinaryPrimitives.ReadUInt32LittleEndian(span[(12 + i * 4)..]);
                listKey = next.Key;
                listKind = next.Kind;
                soundIds = ids;
                return true;
            }
        }

        if (settings.Length >= 0x4C)
        {
            var span = data.Slice(settings.DataOffset, settings.Length);
            if (BinaryPrimitives.ReadUInt32LittleEndian(span[0x44..]) != 0xFFFFFFFF)
                return false;
            int count = (int)BinaryPrimitives.ReadUInt32LittleEndian(span[0x48..]);
            if (count <= 0 || count > 100_000 || 0x4CL + count * 4L > span.Length)
                return false;
            var ids = new uint[count];
            for (int i = 0; i < count; i++)
                ids[i] = BinaryPrimitives.ReadUInt32LittleEndian(span[(0x4C + i * 4)..]);
            listKey = settings.Key;
            listKind = settings.Kind;
            soundIds = ids;
            return true;
        }

        return false;
    }

    public static RadioPoolKind ClassifyPoolName(string name)
    {
        if (string.IsNullOrWhiteSpace(name))
            return RadioPoolKind.Other;

        string upper = name.ToUpperInvariant();
        bool songWord = HasWord(upper, "SONG") || HasWord(upper, "SONGS");
        if (songWord && upper.Contains("TRANSITION", StringComparison.Ordinal))
            return RadioPoolKind.SongsWithTransitions;
        if (songWord && (HasWord(upper, "PRE") || upper.Contains("PRE-", StringComparison.Ordinal)))
            return RadioPoolKind.PreSong;
        if (HasWord(upper, "FULL") && songWord)
            return RadioPoolKind.FullSongRadio;
        if (songWord || HasWord(upper, "MUSIC") || HasWord(upper, "TRACK") || HasWord(upper, "TRACKS"))
            return RadioPoolKind.Songs;
        if (HasWord(upper, "HOST") || HasWord(upper, "CHATTER") || HasWord(upper, "DJ")
            || upper.Contains("TALK", StringComparison.Ordinal))
            return RadioPoolKind.Host;
        if (HasWord(upper, "AD") || HasWord(upper, "ADS") || upper.Contains("ADVERT", StringComparison.Ordinal)
            || upper.Contains("COMMERCIAL", StringComparison.Ordinal))
            return RadioPoolKind.Ads;
        if (HasWord(upper, "NEWS"))
            return RadioPoolKind.News;
        if (HasWord(upper, "WEATHER"))
            return RadioPoolKind.Weather;
        if (HasWord(upper, "JINGLE"))
            return RadioPoolKind.Jingles;
        if (HasWord(upper, "IDENT") || HasWord(upper, "ID") || upper.Contains("STINGER", StringComparison.Ordinal))
            return RadioPoolKind.Idents;
        return RadioPoolKind.Other;
    }

    public static string StationIdentifier(string stationKey) =>
        stationKey.StartsWith(StationPrefix, StringComparison.OrdinalIgnoreCase)
            ? stationKey[StationPrefix.Length..]
            : stationKey;

    public static bool RecordTargetsStation(string recordName, RadioStation station)
    {
        if (string.IsNullOrWhiteSpace(recordName))
            return false;

        string normalizedRecord = NormalizeLabelToken(recordName);
        foreach (string candidate in new[] { StationIdentifier(station.Key), station.DisplayName })
        {
            string normalized = NormalizeLabelToken(candidate);
            if (normalized.Length >= 5)
            {
                if (normalizedRecord.Contains(normalized, StringComparison.Ordinal))
                    return true;
            }
            else if (normalized.Length > 0 && HasWord(recordName, candidate))
            {
                return true;
            }
        }
        return false;
    }

    private static string ReadFixedString(ReadOnlySpan<byte> span, int offset, int maxLength)
    {
        if (offset < 0 || offset >= span.Length)
            return string.Empty;
        var field = span.Slice(offset, Math.Min(maxLength, span.Length - offset));
        int end = field.IndexOf((byte)0);
        if (end < 0) end = field.Length;
        return Encoding.ASCII.GetString(field[..end]).Trim();
    }

    public static IReadOnlyList<RadioSongName> ParseSongNames(ReadOnlySpan<byte> gameConfig)
    {
        if (!TryParseIndexedConfig(gameConfig, out var records))
            return [];

        var result = new List<RadioSongName>();
        var seen = new HashSet<uint>();
        foreach (var record in records)
        {
            if (record.Kind != 12 || record.Length < 20)
                continue;

            var span = gameConfig.Slice(record.DataOffset, record.Length);
            int end = span[12..].IndexOf((byte)0);
            if (end <= 1)
                continue;
            string name = Encoding.ASCII.GetString(span.Slice(12, end));
            if (name.Length < 2 || name.Any(c => c < 0x20 || c > 0x7E))
                continue;

            uint hash = Joaat.Hash(name);
            if (!seen.Add(hash))
                continue;

            int soundRecord = 0;
            if (span.Length >= 16
                && BinaryPrimitives.ReadUInt32LittleEndian(span[(span.Length - 12)..]) == 1
                && BinaryPrimitives.ReadUInt32LittleEndian(span[(span.Length - 4)..]) == 0)
            {
                soundRecord = (int)BinaryPrimitives.ReadUInt32LittleEndian(span[(span.Length - 8)..]);
            }
            result.Add(new RadioSongName(name, hash, soundRecord));
        }
        return result;
    }

    public static IReadOnlyList<RadioArtist> ParseArtistNames(ReadOnlySpan<byte> gameConfig)
    {
        if (!TryParseIndexedConfig(gameConfig, out var records))
            return [];

        var result = new List<RadioArtist>();
        var seen = new HashSet<uint>();
        foreach (var record in records)
        {
            if (record.Kind != 7 || record.Length < 20)
                continue;

            var span = gameConfig.Slice(record.DataOffset, record.Length);
            int nameStart = 5;
            int end = span[nameStart..].IndexOf((byte)0);
            if (end <= 1)
                continue;
            string name = Encoding.ASCII.GetString(span.Slice(nameStart, end));
            if (name.Length < 2 || name.Any(c => c < 0x20 || c > 0x7E))
                continue;

            uint hash = Joaat.Hash(name);
            if (!seen.Add(hash))
                continue;

            int soundRecord = span.Length >= 4
                ? (int)BinaryPrimitives.ReadUInt32LittleEndian(span[^4..])
                : 0;
            result.Add(new RadioArtist(name, hash, soundRecord));
        }
        return result;
    }

    public static IReadOnlyList<RadioMusicRecord> ParseMusicRecords(ReadOnlySpan<byte> data)
    {
        var result = new List<RadioMusicRecord>();
        var seen = new HashSet<uint>();
        int at = 4;
        while (at + 24 <= data.Length)
        {
            int found = data[at..].IndexOf(MusicMarker);
            if (found < 0)
                break;
            found += at;
            at = found + 2;

            if (found < 4 || found + 20 > data.Length
                || !data.Slice(found + 4, 4).SequenceEqual(MusicConfigMarker)
                || !data.Slice(found + 16, 4).SequenceEqual(MusicTailMarker))
                continue;

            uint duration = BinaryPrimitives.ReadUInt32LittleEndian(data[(found - 4)..]);
            if (duration < 20_000 || duration > 2_000_000)
                continue;

            uint hashB = BinaryPrimitives.ReadUInt32LittleEndian(data[(found + 12)..]);
            if (!seen.Add(hashB))
                continue;

            result.Add(new RadioMusicRecord(
                HashA: BinaryPrimitives.ReadUInt32LittleEndian(data[(found + 8)..]),
                HashB: hashB,
                StreamId: hashB & 0x1FFF_FFFFu,
                DurationMs: (int)duration,
                ConfigId: BinaryPrimitives.ReadUInt16LittleEndian(data[(found + 2)..])));
            at = found + 46;
        }
        return result;
    }

    public static string Label(RadioBankKind kind) => kind switch
    {
        RadioBankKind.Mix => "Two-Stream Mix",
        RadioBankKind.Host => "Host / Voice",
        _ => "Music Bank",
    };

    public static string Description(RadioBankKind? kind) => kind switch
    {
        RadioBankKind.Music => "Multi-track radio music banks (3-250 streams)",
        RadioBankKind.Mix => "Two-stream radio remix / DJ banks",
        RadioBankKind.Host => "Unlabeled host-shaped voice banks: 5-30 MiB, 50-500 streams, short clips",
        _ => "Every radio music bank, mix, and host candidate",
    };
}
