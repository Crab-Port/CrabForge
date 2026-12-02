/* RAGEFORGE - AWC Marker Tests */

using System.Buffers.Binary;
using RageForge.Core.Audio;
using RageForge.Core.Hashing;

namespace RageForge.Core.Tests;

public class AwcMarkerTests
{
    [Fact]
    public void Parses_known_marker_hashes_and_raw_values()
    {
        var data = BuildAwcWithMarkers(
        [
            (Joaat.Hash("BEAT"), 2.0f, 0u, 0u),
            (Joaat.Hash("DJ"), 0f, 211_000u, 0u),
            (0xDEAD_BEEFu, 0f, 0u, 1u),
        ]);

        Assert.NotNull(AwcFile.Parse(data, data.Length));
        var awc = AwcFile.Parse(data, data.Length)!;
        var tracks = awc.ReadMarkerTracks(data);

        var track = Assert.Single(tracks);
        Assert.Equal(0, track.StreamIndex);
        Assert.Equal(48_000, track.SampleRate);
        Assert.Equal(1.0, track.DurationSeconds, 3);
        Assert.Equal(3, track.Markers.Count);

        Assert.Equal("BEAT", track.Markers[0].KnownName);
        Assert.Equal(2.0, track.Markers[0].TimeSeconds, 3);
        Assert.Equal(0u, track.Markers[0].Value);

        Assert.Equal("DJ", track.Markers[1].KnownName);
        Assert.Equal(211_000u, track.Markers[1].Value);

        Assert.Null(track.Markers[2].KnownName);
        Assert.Equal(1u, track.Markers[2].Flags);
    }

    [Fact]
    public void Marker_name_table_is_built_from_joaat_names()
    {
        Assert.Equal("INTRO", AwcFile.MarkerName(Joaat.Hash("INTRO")));
        Assert.Equal("OUTRO", AwcFile.MarkerName(Joaat.Hash("OUTRO")));
        Assert.Equal("CROSSFADE", AwcFile.MarkerName(Joaat.Hash("CROSSFADE")));
        Assert.Null(AwcFile.MarkerName(0xDEAD_BEEF));

        var marker = new AwcMarker(
            Joaat.Hash("DJ"), "DJ", 0, Joaat.Hash("INTRO_START"), 123, 0);
        Assert.Equal("INTRO_START", marker.ParamName);
    }

    [Fact]
    public void Ignores_non_marker_chunks_and_truncated_records()
    {
        var data = BuildAwcWithMarkers(
        [
            (Joaat.Hash("BEAT"), 1.0f, 0u, 0u),
        ],
        markerPadding: 8);

        var awc = AwcFile.Parse(data, data.Length)!;
        var track = Assert.Single(awc.ReadMarkerTracks(data));
        Assert.Single(track.Markers);
    }

    private static byte[] BuildAwcWithMarkers(
        IReadOnlyList<(uint Hash, float Time, uint Value, uint Flags)> markers,
        int markerPadding = 0)
    {
        const int formatSize = 10;
        int markerSize = markers.Count * 16 + markerPadding;
        int doff = 16 + 4 + 16;
        int formatAt = doff;
        int markerAt = formatAt + formatSize;
        var buf = new byte[markerAt + markerSize];

        "ADAT"u8.CopyTo(buf);
        BinaryPrimitives.WriteUInt16LittleEndian(buf.AsSpan(6), 0xFF20);
        BinaryPrimitives.WriteInt32LittleEndian(buf.AsSpan(8), 1);
        BinaryPrimitives.WriteInt32LittleEndian(buf.AsSpan(12), doff);

        BinaryPrimitives.WriteUInt32LittleEndian(buf.AsSpan(16), 2u << 29);

        int chunkPos = 20;
        ulong formatChunk = ((ulong)AwcFile.TagFormat << 56) | ((ulong)formatSize << 28) | (uint)formatAt;
        BinaryPrimitives.WriteUInt64LittleEndian(buf.AsSpan(chunkPos), formatChunk);
        chunkPos += 8;
        ulong markerChunk = ((ulong)AwcFile.TagMarkers << 56) | ((ulong)(uint)markerSize << 28) | (uint)markerAt;
        BinaryPrimitives.WriteUInt64LittleEndian(buf.AsSpan(chunkPos), markerChunk);

        BinaryPrimitives.WriteUInt32LittleEndian(buf.AsSpan(formatAt), 48_000);
        BinaryPrimitives.WriteUInt16LittleEndian(buf.AsSpan(formatAt + 8), 48_000);

        for (int i = 0; i < markers.Count; i++)
        {
            var at = markerAt + i * 16;
            var (hash, time, value, flags) = markers[i];
            BinaryPrimitives.WriteUInt32LittleEndian(buf.AsSpan(at), hash);
            BinaryPrimitives.WriteSingleLittleEndian(buf.AsSpan(at + 4), time);
            BinaryPrimitives.WriteUInt32LittleEndian(buf.AsSpan(at + 8), value);
            BinaryPrimitives.WriteUInt32LittleEndian(buf.AsSpan(at + 12), flags);
        }
        return buf;
    }
}
