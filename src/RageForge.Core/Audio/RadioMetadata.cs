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
