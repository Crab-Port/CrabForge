/* RAGEFORGE - AWC Container */

using System.Buffers.Binary;
using RageForge.Core.Hashing;

namespace RageForge.Core.Audio;

public readonly record struct AwcChunk(byte Tag, int Offset, int Size);

public readonly record struct AwcMarker(
    uint NameHash,
    string? KnownName,
    double TimeSeconds,
    uint RawParam,
    uint Value,
    uint Flags)
{
    public string? ParamName => AwcFile.MarkerName(RawParam);
}

public sealed record AwcMarkerTrack(
    int StreamIndex,
    int SampleRate,
    double DurationSeconds,
    IReadOnlyList<AwcMarker> Markers);

public sealed class AwcFile
{
    public const byte TagData = 0x55;
    public const byte TagStreamFormat = 0x48;
    public const byte TagFormat = 0x76;
    public const byte TagMarkers = 0xBD;

    private static readonly IReadOnlyDictionary<uint, string> MarkerNames = BuildMarkerNames();

    public required ushort Flags { get; init; }
    public required List<List<AwcChunk>> Streams { get; init; }
    public required int Extent { get; init; }
    public uint[] StreamIds { get; init; } = [];

    public bool Multichannel => (Flags & 0x04) != 0;

    public static string? MarkerName(uint hash) => MarkerNames.TryGetValue(hash, out var name) ? name : null;

    private static IReadOnlyDictionary<uint, string> BuildMarkerNames()
    {
        string[] names =
        [
            "INTRO", "OUTRO", "DJ", "BEAT", "ROCKOUT", "FADE", "FADE_IN", "FADE_OUT",
            "CROSSFADE", "TALKOVER", "TALK", "JINGLE", "IDENT", "AD", "NEWS", "WEATHER",
            "MUSIC", "HOST", "TRACK", "SONG", "MARKER", "START", "END", "CUE",
            "INTRO_START", "INTRO_END", "OUTRO_START", "OUTRO_END",
            "DJ_START", "DJ_END", "FADE_START", "FADE_END", "MIX_START", "MIX_END",
            "TRACK_START", "TRACK_END", "SONG_START", "SONG_END",
            "LOOP_START", "LOOP_END", "BEAT_START", "BEAT_END",
            "ROCKOUT_START", "ROCKOUT_END", "TALKOVER_START", "TALKOVER_END",
            "CROSSFADE_START", "CROSSFADE_END",
        ];
        var map = new Dictionary<uint, string>(names.Length);
        foreach (var name in names)
            map[Joaat.Hash(name)] = name;
        return map;
    }

    /// <summary>
    /// Parses a 0xBD marker chunk. Observed radio AWCs store fixed 16-byte records:
    /// u32 name hash, f32 value/time, u32 value, u32 flags.
    /// </summary>
    public static IReadOnlyList<AwcMarker> ParseMarkers(ReadOnlySpan<byte> data, AwcChunk chunk)
    {
        if (chunk.Tag != TagMarkers || chunk.Size < 16 || chunk.Offset < 0
            || (long)chunk.Offset + chunk.Size > data.Length)
            return [];

        int count = chunk.Size / 16;
        var markers = new List<AwcMarker>(count);
        for (int i = 0; i < count; i++)
        {
            var record = data.Slice(chunk.Offset + i * 16, 16);
            uint hash = BinaryPrimitives.ReadUInt32LittleEndian(record);
            uint rawParam = BinaryPrimitives.ReadUInt32LittleEndian(record[4..]);
            float rawTime = BinaryPrimitives.ReadSingleLittleEndian(record[4..]);
            double time = float.IsFinite(rawTime) && rawTime is >= 0 and <= 86_400 ? rawTime : 0;
            uint value = BinaryPrimitives.ReadUInt32LittleEndian(record[8..]);
            uint flags = BinaryPrimitives.ReadUInt32LittleEndian(record[12..]);
            markers.Add(new AwcMarker(hash, MarkerName(hash), time, rawParam, value, flags));
        }
        return markers;
    }

    /// <summary>
    /// Returns per-stream marker tracks. Only streams carrying a 0xBD chunk are returned.
    /// </summary>
    public IReadOnlyList<AwcMarkerTrack> ReadMarkerTracks(ReadOnlySpan<byte> data)
    {
        var infos = ReadStreamInfos(data);
        var result = new List<AwcMarkerTrack>();
        for (int i = 0; i < Streams.Count; i++)
        {
            var markers = new List<AwcMarker>();
            foreach (var chunk in Streams[i])
            {
                if (chunk.Tag != TagMarkers) continue;
                markers.AddRange(ParseMarkers(data, chunk));
            }
            if (markers.Count == 0) continue;

            int rate = infos.Length > i ? infos[i].SampleRate : 0;
            if (rate <= 0)
                rate = infos.Select(x => x.SampleRate).FirstOrDefault(x => x > 0);
            if (rate <= 0) rate = 48_000;
            double seconds = infos.Length > i ? infos[i].Seconds : 0;
            result.Add(new AwcMarkerTrack(i, rate, seconds, markers));
        }
        return result;
    }

    public static bool HasMagic(ReadOnlySpan<byte> b) => b.Length >= 16 && b[..4].SequenceEqual("ADAT"u8);

    public static AwcFile? Parse(ReadOnlySpan<byte> b, long available = long.MaxValue)
    {
        if (!HasMagic(b))
            return null;
        ushort flags = BinaryPrimitives.ReadUInt16LittleEndian(b[6..]);
        int sc = (int)BinaryPrimitives.ReadUInt32LittleEndian(b[8..]);
        int doff = (int)BinaryPrimitives.ReadUInt32LittleEndian(b[12..]);
        if (sc <= 0 || sc > 4096 || doff < 16 || doff > b.Length)
            return null;

        var counts = new int[sc];
        for (int x = Math.Max(16, (doff - sc * 60) & ~1); x + sc * 4 <= doff; x += 2)
        {
            int total = 0;
            for (int i = 0; i < sc; i++)
            {
                counts[i] = (int)(BinaryPrimitives.ReadUInt32LittleEndian(b[(x + i * 4)..]) >> 29);
                total += counts[i];
            }
            if (total == 0 || x + sc * 4 + total * 8 != doff)
                continue;

            int off = x + sc * 4;
            int extent = doff;
            bool ok = true;
            var streams = new List<List<AwcChunk>>(sc);
            var streamIds = new uint[sc];
            for (int i = 0; i < sc; i++)
                streamIds[i] = BinaryPrimitives.ReadUInt32LittleEndian(b[(x + i * 4)..]) & 0x1FFF_FFFFu;
            for (int i = 0; i < sc; i++)
            {
                int n = counts[i];
                var chunks = new List<AwcChunk>(n);
                for (int k = 0; k < n; k++)
                {
                    ulong v = BinaryPrimitives.ReadUInt64LittleEndian(b[off..]);
                    off += 8;
                    var c = new AwcChunk((byte)(v >> 56), (int)(v & 0x0FFF_FFFF), (int)((v >> 28) & 0x0FFF_FFFF));
                    if ((long)c.Offset + c.Size > available) ok = false;
                    extent = Math.Max(extent, c.Offset + c.Size);
                    chunks.Add(c);
                }
                streams.Add(chunks);
            }
            if (ok)
                return new AwcFile { Flags = flags, Streams = streams, Extent = extent, StreamIds = streamIds };
        }
        return null;
    }

    /// <summary>
    /// Fast, allocation-free header inspection on an initial AWC prefix (typically &lt;= 64 KB)
    /// without requiring the full audio payload bytes to be present.
    /// </summary>
    public static AwcMetadata? InspectHeader(ReadOnlySpan<byte> b, ulong fileSize)
    {
        if (!HasMagic(b))
            return null;

        ushort flags = BinaryPrimitives.ReadUInt16LittleEndian(b[6..]);
        int sc = (int)BinaryPrimitives.ReadUInt32LittleEndian(b[8..]);
        int doff = (int)BinaryPrimitives.ReadUInt32LittleEndian(b[12..]);
        if (sc <= 0 || sc > 4096 || doff < 16 || doff > b.Length)
            return null;

        bool multichannel = (flags & 0x04) != 0;
        var counts = new int[sc];
        for (int x = Math.Max(16, (doff - sc * 60) & ~1); x + sc * 4 <= doff; x += 2)
        {
            int total = 0;
            for (int i = 0; i < sc; i++)
            {
                counts[i] = (int)(BinaryPrimitives.ReadUInt32LittleEndian(b[(x + i * 4)..]) >> 29);
                total += counts[i];
            }
            if (total == 0 || x + sc * 4 + total * 8 != doff)
                continue;

            int off = x + sc * 4;
            var features = multichannel ? AwcFeatures.Multichannel : AwcFeatures.None;
            int streamCount = sc;
            int sampleRate = 0;
            float maxTrackSeconds = 0f;
            float totalSeconds = 0f;

            foreach (int n in counts)
            {
                for (int k = 0; k < n; k++)
                {
                    ulong v = BinaryPrimitives.ReadUInt64LittleEndian(b[off..]);
                    off += 8;
                    byte tag = (byte)(v >> 56);
                    int coff = (int)(v & 0x0FFF_FFFF);
                    int csize = (int)((v >> 28) & 0x0FFF_FFFF);

                    if (tag is 0x5A or 0xD9)
                        features |= AwcFeatures.Granular;
                    else if (tag == 0xBD)
                        features |= AwcFeatures.Markers;
                    else if (tag is 0x5C or 0xB2)
                        features |= AwcFeatures.SpeechChunks;

                    if (tag == TagFormat && coff >= doff && coff + 10 <= b.Length && csize >= 10)
                    {
                        uint sampleCount = BinaryPrimitives.ReadUInt32LittleEndian(b[coff..]);
                        int rate = BinaryPrimitives.ReadUInt16LittleEndian(b[(coff + 8)..]);
                        int validRate = rate is >= 8000 and <= 96000 ? rate : 48_000;
                        if (sampleRate == 0 && rate is >= 8000 and <= 96000)
                            sampleRate = rate;
                        float dur = sampleCount / (float)validRate;
                        if (dur > maxTrackSeconds) maxTrackSeconds = dur;
                        totalSeconds += dur;
                    }
                    else if (multichannel && tag == TagStreamFormat && coff >= doff && coff + 12 <= b.Length && csize >= 12)
                    {
                        int nch = (int)BinaryPrimitives.ReadUInt32LittleEndian(b[(coff + 8)..]);
                        if (nch is > 0 and <= 64)
                        {
                            streamCount = nch;
                            for (int c = 0; c < nch && coff + 12 + c * 16 + 12 <= b.Length; c++)
                            {
                                uint declared = BinaryPrimitives.ReadUInt32LittleEndian(b[(coff + 12 + c * 16 + 4)..]);
                                int rate = BinaryPrimitives.ReadUInt16LittleEndian(b[(coff + 12 + c * 16 + 10)..]);
                                int validRate = rate is >= 8000 and <= 96000 ? rate : 48_000;
                                if (sampleRate == 0 && rate is >= 8000 and <= 96000)
                                    sampleRate = rate;
                                float dur = declared / (float)validRate;
                                if (dur > maxTrackSeconds) maxTrackSeconds = dur;
                                totalSeconds += dur;
                            }
                        }
                    }
                }
            }

            if (sampleRate is > 0 and <= 32_000)
                features |= AwcFeatures.LowSampleRate;

            return new AwcMetadata(flags, streamCount, sampleRate, maxTrackSeconds, totalSeconds, features);
        }

        return null;
    }

    /// <summary>
    /// Returns the ordered 29-bit stream IDs from an AWC header without needing the audio payload.
    /// </summary>
    public static uint[] ReadStreamIds(ReadOnlySpan<byte> headerBytes)
    {
        var infos = ReadStreamInfos(headerBytes);
        if (infos.Length == 0)
            return [];

        var ids = new uint[infos.Length];
        for (int i = 0; i < infos.Length; i++)
            ids[i] = infos[i].Id;
        return ids;
    }

    /// <summary>
    /// Reads the per-stream layout (29-bit ID, payload bytes, duration and sample rate) from an AWC header.
    /// </summary>
    public static AwcStreamInfo[] ReadStreamInfos(ReadOnlySpan<byte> b)
    {
        if (!HasMagic(b))
            return [];

        ushort flags = BinaryPrimitives.ReadUInt16LittleEndian(b[6..]);
        int sc = (int)BinaryPrimitives.ReadUInt32LittleEndian(b[8..]);
        int doff = (int)BinaryPrimitives.ReadUInt32LittleEndian(b[12..]);
        if (sc <= 0 || sc > 4096 || doff < 16 || doff > b.Length)
            return [];

        bool multichannel = (flags & 0x04) != 0;
        var counts = new int[sc];
        for (int x = Math.Max(16, (doff - sc * 60) & ~1); x + sc * 4 <= doff; x += 2)
        {
            int total = 0;
            for (int i = 0; i < sc; i++)
            {
                counts[i] = (int)(BinaryPrimitives.ReadUInt32LittleEndian(b[(x + i * 4)..]) >> 29);
                total += counts[i];
            }
            if (total == 0 || x + sc * 4 + total * 8 != doff)
                continue;

            int off = x + sc * 4;
            var infos = new AwcStreamInfo[sc];
            for (int i = 0; i < sc; i++)
            {
                uint entry = BinaryPrimitives.ReadUInt32LittleEndian(b[(x + i * 4)..]);
                uint id = entry & 0x1FFF_FFFFu;
                long payload = 0;
                int sampleRate = 0;
                int channels = 1;
                float seconds = 0f;

                for (int k = 0; k < counts[i]; k++)
                {
                    ulong v = BinaryPrimitives.ReadUInt64LittleEndian(b[off..]);
                    off += 8;
                    byte tag = (byte)(v >> 56);
                    int coff = (int)(v & 0x0FFF_FFFF);
                    int csize = (int)((v >> 28) & 0x0FFF_FFFF);
                    payload += csize;

                    if (tag == TagFormat && coff >= doff && coff + 10 <= b.Length && csize >= 10)
                    {
                        uint sampleCount = BinaryPrimitives.ReadUInt32LittleEndian(b[coff..]);
                        int rate = BinaryPrimitives.ReadUInt16LittleEndian(b[(coff + 8)..]);
                        int validRate = rate is >= 8000 and <= 96000 ? rate : 48_000;
                        if (sampleRate == 0 && rate is >= 8000 and <= 96000)
                            sampleRate = rate;
                        float dur = sampleCount / (float)validRate;
                        if (dur > seconds) seconds = dur;
                    }
                    else if (multichannel && tag == TagStreamFormat && coff >= doff && coff + 12 <= b.Length && csize >= 12)
                    {
                        int nch = (int)BinaryPrimitives.ReadUInt32LittleEndian(b[(coff + 8)..]);
                        if (nch is > 0 and <= 64)
                        {
                            channels = nch;
                            float longest = 0f;
                            for (int c = 0; c < nch && coff + 12 + c * 16 + 12 <= b.Length; c++)
                            {
                                uint declared = BinaryPrimitives.ReadUInt32LittleEndian(b[(coff + 12 + c * 16 + 4)..]);
                                int rate = BinaryPrimitives.ReadUInt16LittleEndian(b[(coff + 12 + c * 16 + 10)..]);
                                int validRate = rate is >= 8000 and <= 96000 ? rate : 48_000;
                                if (sampleRate == 0 && rate is >= 8000 and <= 96000)
                                    sampleRate = rate;
                                float dur = declared / (float)validRate;
                                if (dur > longest) longest = dur;
                            }
                            if (longest > seconds) seconds = longest;
                        }
                    }
                }

                infos[i] = new AwcStreamInfo(id, payload, seconds, sampleRate, channels);
            }

            return infos;
        }

        return [];
    }
}

public readonly record struct AwcStreamInfo(uint Id, long PayloadBytes, float Seconds, int SampleRate, int Channels);

[Flags]
public enum AwcFeatures : byte
{
    None = 0,
    Multichannel = 1,
    Granular = 2,
    Markers = 4,
    SpeechChunks = 8,
    LowSampleRate = 16,
}

public enum AudioGroup : byte
{
    MusicAndStreams = 0,
    MultichannelStems = 1,
    EnginesAndGranular = 2,
    DialogueAndVoice = 3,
    LargeSfxBanks = 4,
    SmallSfxBanks = 5,
    SingleShortSounds = 6,
    Unknown = 7,
}

public readonly record struct AwcMetadata(
    ushort Flags,
    int StreamCount,
    int SampleRate,
    float MaxTrackSeconds,
    float TotalDurationSeconds,
    AwcFeatures Features);

public static class AudioClassifier
{
    public static AudioGroup Classify(AwcMetadata meta, ulong fileSize)
    {
        if (meta.Features.HasFlag(AwcFeatures.Granular))
            return AudioGroup.EnginesAndGranular;

        if (meta.Features.HasFlag(AwcFeatures.Multichannel))
            return meta.StreamCount >= 3 ? AudioGroup.MultichannelStems : AudioGroup.MusicAndStreams;

        if (meta.MaxTrackSeconds >= 45f && !meta.Features.HasFlag(AwcFeatures.LowSampleRate))
            return AudioGroup.MusicAndStreams;

        if (fileSize >= 2_000_000UL && meta.StreamCount <= 4 && !meta.Features.HasFlag(AwcFeatures.LowSampleRate))
            return AudioGroup.MusicAndStreams;

        if (meta.Features.HasFlag(AwcFeatures.LowSampleRate)
            || (meta.Features.HasFlag(AwcFeatures.SpeechChunks) && meta.MaxTrackSeconds < 45f))
            return AudioGroup.DialogueAndVoice;

        if (meta.StreamCount >= 10)
            return AudioGroup.LargeSfxBanks;

        if (meta.StreamCount >= 2)
            return AudioGroup.SmallSfxBanks;

        return AudioGroup.SingleShortSounds;
    }

    public static string Label(AudioGroup g) => g switch
    {
        AudioGroup.MusicAndStreams => "Music & Long Streams",
        AudioGroup.MultichannelStems => "Multichannel / Stems",
        AudioGroup.EnginesAndGranular => "Engines & Granular",
        AudioGroup.DialogueAndVoice => "Dialogue & Voice",
        AudioGroup.LargeSfxBanks => "Large SFX Banks (10+)",
        AudioGroup.SmallSfxBanks => "Small Banks (2-9)",
        AudioGroup.SingleShortSounds => "Single Short Sounds",
        _ => "Unclassified Audio",
    };

    public static string Glyph(AudioGroup g) => g switch
    {
        AudioGroup.MusicAndStreams => "\uE8D6",
        AudioGroup.MultichannelStems => "\uE90A",
        AudioGroup.EnginesAndGranular => "\uEC48",
        AudioGroup.DialogueAndVoice => "\uE720",
        AudioGroup.LargeSfxBanks => "\uE8F1",
        AudioGroup.SmallSfxBanks => "\uE8B7",
        AudioGroup.SingleShortSounds => "\uE767",
        _ => "\uE946",
    };

    public static string Description(AudioGroup g) => g switch
    {
        AudioGroup.MusicAndStreams => "Stereo / 2ch streams, long tracks (>= 45s) or large non-voice streams",
        AudioGroup.MultichannelStems => "3+ channel adaptive score stems and surround ambience streams",
        AudioGroup.EnginesAndGranular => "AWCs containing granular engine/vehicle loop chunks (0x5A / 0xD9)",
        AudioGroup.DialogueAndVoice => "32 kHz voice assets or AWCs carrying speech/animation chunks (0x5C / 0xB2)",
        AudioGroup.LargeSfxBanks => "48 kHz sound effect banks with 10 or more tracks",
        AudioGroup.SmallSfxBanks => "48 kHz sound banks with 2 to 9 tracks",
        AudioGroup.SingleShortSounds => "Single-track 48 kHz SFX and one-shots",
        _ => "AWCs whose headers could not be parsed inside the preview prefix",
    };
}
