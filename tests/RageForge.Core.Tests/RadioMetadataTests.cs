/* RAGEFORGE - Radio Metadata Tests */

using System.Buffers.Binary;
using RageForge.Core.Audio;

namespace RageForge.Core.Tests;

public class RadioMetadataTests
{
    [Fact]
    public void Parses_station_registry_keys_and_display_names()
    {
        const string text = """
            # synthetic registry
            Core.RadioStation.TEST_ONE = Test One
            Core.RadioStation.TEST_TWO.Name = Test Two
            Core.RadioStation.TEST_ONE = Test One (duplicate)
            Something.Else = ignored
            Core.RadioStation.TEST_THREE
            Core.RadioStation.
            """;

        var stations = RadioMetadata.ParseStationRegistry(text);

        Assert.Equal(3, stations.Count);
        Assert.Equal("Core.RadioStation.TEST_ONE", stations[0].Key);
        Assert.Equal("Test One", stations[0].DisplayName);
        Assert.Equal("Core.RadioStation.TEST_TWO", stations[1].Key);
        Assert.Equal("Test Two", stations[1].DisplayName);
        Assert.Equal("Core.RadioStation.TEST_THREE", stations[2].Key);
        Assert.Equal("Test Three", stations[2].DisplayName);
    }

    [Fact]
    public void Ignores_text_without_station_keys()
    {
        var stations = RadioMetadata.ParseStationRegistry("Core.Other.RADIO_ONE\nno keys here");

        Assert.Empty(stations);
    }

    [Fact]
    public void Formats_mixed_and_upper_identifiers()
    {
        Assert.Equal("Alpha Beta", RadioMetadata.FormatStationName("ALPHA_BETA"));
        Assert.Equal("MixedCase", RadioMetadata.FormatStationName("MixedCase"));
        Assert.Equal("Radio One", RadioMetadata.FormatStationName("radio-one"));
    }

    [Fact]
    public void Preserves_common_acronyms()
    {
        Assert.Equal("Sample FM", RadioMetadata.FormatStationName("SAMPLE_FM"));
        Assert.Equal("DJ Test", RadioMetadata.FormatStationName("DJ_TEST"));
        Assert.Equal("Test UK", RadioMetadata.FormatStationName("TEST_UK"));
        Assert.Equal("USA Test", RadioMetadata.FormatStationName("USA_TEST"));
    }

    [Fact]
    public void Reads_ordered_29_bit_stream_ids_from_header()
    {
        uint[] ids = [0x0000_0123u, 0x0000_ABCDu, 0x0ABC_DEF1u];
        var header = BuildHeader(ids, chunksPerStream: 2);

        var actual = AwcFile.ReadStreamIds(header);

        Assert.Equal(ids, actual);
    }

    [Fact]
    public void Reads_stream_payload_and_duration_from_header()
    {
        var header = BuildHeader([0x0000_0042u], chunksPerStream: 2, sampleCount: 48_000, sampleRate: 48_000);

        var infos = AwcFile.ReadStreamInfos(header);

        Assert.Single(infos);
        Assert.Equal(0x0000_0042u, infos[0].Id);
        Assert.Equal(10 + 100, infos[0].PayloadBytes);
        Assert.InRange(infos[0].Seconds, 0.99f, 1.01f);
        Assert.Equal(48_000, infos[0].SampleRate);
        Assert.Equal(1, infos[0].Channels);
    }

    [Fact]
    public void Classifies_large_multi_track_and_two_stream_banks()
    {
        const ulong large = 40UL << 20;

        Assert.Equal(RadioBankKind.Music, RadioMetadata.Classify(large, 3, AudioGroup.Unknown));
        Assert.Equal(RadioBankKind.Music, RadioMetadata.Classify(large, 250, AudioGroup.Unknown));
        Assert.Equal(RadioBankKind.Mix, RadioMetadata.Classify(large, 2, AudioGroup.Unknown));
        Assert.Null(RadioMetadata.Classify(large, 251, AudioGroup.Unknown));
        Assert.Null(RadioMetadata.Classify(large, 1, AudioGroup.Unknown));
    }

    [Fact]
    public void Falls_back_to_music_groups_for_smaller_banks()
    {
        Assert.Equal(RadioBankKind.Music, RadioMetadata.Classify(1UL << 20, 3, AudioGroup.MusicAndStreams));
        Assert.Equal(RadioBankKind.Music, RadioMetadata.Classify(1UL << 20, 4, AudioGroup.MultichannelStems));
        Assert.Equal(RadioBankKind.Mix, RadioMetadata.Classify(1UL << 20, 2, AudioGroup.MusicAndStreams));
        Assert.Null(RadioMetadata.Classify(1UL << 20, 3, AudioGroup.Unknown));
        Assert.Null(RadioMetadata.Classify(1UL << 20, 300, AudioGroup.MusicAndStreams));
    }

    [Theory]
    [InlineData("Test FM Host Voice Lines", true)]
    [InlineData("TestFM Host Voice Lines", true)]
    [InlineData("Test FM Voice Lines", true)]
    [InlineData("Test FM DJ Voice", true)]
    [InlineData("Test FM", false)]
    [InlineData("Test FM Music Bank", false)]
    [InlineData("Ghost Town", false)]
    [InlineData(null, false)]
    public void Detects_host_voice_labels(string? label, bool expected)
    {
        Assert.Equal(expected, RadioMetadata.LooksLikeHostVoiceLabel(label));
    }

    [Theory]
    [InlineData("Test FM Host Voice Lines", "Test FM", true)]
    [InlineData("TestFM Host Voice Lines", "Test FM", true)]
    [InlineData("Test FM - Host Voice Lines", "Test FM", true)]
    [InlineData("Alpha Rock Host Voice Lines", "Alpha Rock", true)]
    [InlineData("Test FM Host Voice Lines", "Alpha Rock", false)]
    [InlineData("Test FM Extra Host Voice Lines", "Test FM", true)]
    [InlineData("", "Test FM", false)]
    public void Matches_host_labels_to_station_prefixes(string label, string station, bool expected)
    {
        Assert.Equal(expected, RadioMetadata.LabelTargetsStation(label, station));
    }

    [Theory]
    [InlineData(50, AudioGroup.DialogueAndVoice, true)]
    [InlineData(287, AudioGroup.LargeSfxBanks, true)]
    [InlineData(500, AudioGroup.DialogueAndVoice, true)]
    [InlineData(49, AudioGroup.DialogueAndVoice, false)]
    [InlineData(501, AudioGroup.DialogueAndVoice, false)]
    [InlineData(287, AudioGroup.MusicAndStreams, false)]
    [InlineData(287, AudioGroup.Unknown, false)]
    public void Detects_host_candidate_bank_shapes(int streamCount, AudioGroup group, bool expected)
    {
        Assert.Equal(expected, RadioMetadata.LooksLikeHostCandidate(streamCount, group));
    }

    [Theory]
    [InlineData(13UL << 20, 287, AudioGroup.LargeSfxBanks, 4.5f, true)]
    [InlineData(5UL << 20, 50, AudioGroup.LargeSfxBanks, 0f, true)]
    [InlineData(30UL << 20, 500, AudioGroup.LargeSfxBanks, 10f, true)]
    [InlineData(5UL << 20, 287, AudioGroup.DialogueAndVoice, 4.5f, false)]
    [InlineData(4UL << 20, 287, AudioGroup.LargeSfxBanks, 4.5f, false)]
    [InlineData(31UL << 20, 287, AudioGroup.LargeSfxBanks, 4.5f, false)]
    [InlineData(13UL << 20, 287, AudioGroup.LargeSfxBanks, 10.1f, false)]
    public void Detects_anchor_shaped_host_banks(
        ulong size, int streamCount, AudioGroup group, float maxTrackSeconds, bool expected)
    {
        Assert.Equal(expected, RadioMetadata.LooksLikeHostAnchorShape(size, streamCount, group, maxTrackSeconds));
    }

    [Fact]
    public void Parses_indexed_song_config_names()
    {
        var data = BuildSongConfig("TEST_SONG", soundRecord: 0x1234);

        Assert.True(RadioMetadata.TryParseIndexedConfig(data, out var records));
        Assert.Equal(2, records.Count);

        var songs = RadioMetadata.ParseSongNames(data);
        Assert.Single(songs);
        Assert.Equal("TEST_SONG", songs[0].Name);
        Assert.Equal(0x1234, songs[0].SoundRecordIndex);
        Assert.Equal(RageForge.Core.Hashing.Joaat.Hash("TEST_SONG"), songs[0].HashB);
    }

    [Fact]
    public void Parses_artist_names_from_kind7_config()
    {
        var data = BuildArtistConfig("TEST_ARTIST", soundRecord: 0x1234);

        var artists = RadioMetadata.ParseArtistNames(data);

        Assert.Single(artists);
        Assert.Equal("TEST_ARTIST", artists[0].Name);
        Assert.Equal(0x1234, artists[0].SoundRecordIndex);
        Assert.Equal(RageForge.Core.Hashing.Joaat.Hash("TEST_ARTIST"), artists[0].Hash);
    }

    [Fact]
    public void Parses_music_records_from_config_blob()
    {
        var blob = new byte[128];
        BinaryPrimitives.WriteUInt32LittleEndian(blob.AsSpan(4), 123_456);
        blob[8] = 0x0C;
        blob[9] = 0x01;
        BinaryPrimitives.WriteUInt16LittleEndian(blob.AsSpan(10), 0x002A);
        blob[12] = 0x02;
        blob[13] = 0x00;
        blob[14] = 0x0C;
        blob[15] = 0x00;
        BinaryPrimitives.WriteUInt32LittleEndian(blob.AsSpan(16), 0x1111_2222);
        BinaryPrimitives.WriteUInt32LittleEndian(blob.AsSpan(20), 0xABCD_EF01);
        blob[24] = 0x00;
        blob[25] = 0x00;
        blob[26] = 0x02;
        blob[27] = 0x23;

        var records = RadioMetadata.ParseMusicRecords(blob);

        Assert.Single(records);
        Assert.Equal(0x1111_2222u, records[0].HashA);
        Assert.Equal(0xABCD_EF01u, records[0].HashB);
        Assert.Equal(0x0BCD_EF01u, records[0].StreamId);
        Assert.Equal(123_456, records[0].DurationMs);
        Assert.Equal((ushort)0x002A, records[0].ConfigId);
    }

    private static byte[] BuildArtistConfig(string name, int soundRecord)
    {
        const int recordLength = 76;
        var dataRegion = new byte[4 + recordLength];
        BinaryPrimitives.WriteUInt32LittleEndian(dataRegion.AsSpan(0), RadioMetadata.ConfigMagic);
        int recordStart = 4;
        dataRegion[recordStart] = 7;
        System.Text.Encoding.ASCII.GetBytes(name).CopyTo(dataRegion, recordStart + 5);
        BinaryPrimitives.WriteUInt32LittleEndian(
            dataRegion.AsSpan(recordStart + recordLength - 4),
            (uint)soundRecord);

        int size = dataRegion.Length;
        var result = new byte[8 + size + 20 + 8];
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(0), 99);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(4), (uint)size);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(8), RadioMetadata.ConfigMagic);
        dataRegion.CopyTo(result, 8);

        int indexAt = 8 + size;
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt), 4);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 4), 0);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 8), 4);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 12), 0);
        BinaryPrimitives.WriteInt32LittleEndian(result.AsSpan(indexAt + 16), 1);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 20), 0xAAAA_0001);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 24), (uint)recordStart);
        return result;
    }

    private static byte[] BuildSongConfig(string name, int soundRecord)
    {
        var nameBytes = System.Text.Encoding.ASCII.GetBytes(name);
        int songLength = 12 + nameBytes.Length + 1;
        songLength = (songLength + 15) & ~15;
        songLength += 16;
        var dataRegion = new byte[4 + songLength + 32];
        BinaryPrimitives.WriteUInt32LittleEndian(dataRegion.AsSpan(0), RadioMetadata.ConfigMagic);
        int songStart = 4;
        dataRegion[songStart] = 12;
        dataRegion[songStart + 1] = 0xAA;
        dataRegion[songStart + 2] = 0xAA;
        dataRegion[songStart + 3] = 0xAA;
        dataRegion[songStart + 4] = 0xAA;
        dataRegion[songStart + 8] = 0x11;
        dataRegion[songStart + 9] = 0x22;
        dataRegion[songStart + 10] = 0x33;
        dataRegion[songStart + 11] = 0x44;
        nameBytes.CopyTo(dataRegion, songStart + 12);
        int songEnd = songStart + songLength;
        BinaryPrimitives.WriteUInt32LittleEndian(dataRegion.AsSpan(songEnd - 12), 1);
        BinaryPrimitives.WriteUInt32LittleEndian(dataRegion.AsSpan(songEnd - 8), (uint)soundRecord);
        BinaryPrimitives.WriteUInt32LittleEndian(dataRegion.AsSpan(songEnd - 4), 0);

        int otherStart = songEnd;
        dataRegion[otherStart] = 2;

        int size = dataRegion.Length;
        var result = new byte[8 + size + 20 + 2 * 8];
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(0), 99);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(4), (uint)size);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(8), RadioMetadata.ConfigMagic);
        dataRegion.CopyTo(result, 8);

        int indexAt = 8 + size;
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt), 4);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 4), 0);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 8), 4);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 12), 0);
        BinaryPrimitives.WriteInt32LittleEndian(result.AsSpan(indexAt + 16), 2);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 20), 0xAAAA_0001);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 24), (uint)songStart);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 28), 0xAAAA_0002);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 32), (uint)otherStart);
        return result;
    }

    private static byte[] BuildHeader(uint[] ids, int chunksPerStream, uint sampleCount = 48_000, int sampleRate = 48_000)
    {
        int streamCount = ids.Length;
        int totalChunks = streamCount * chunksPerStream;
        int doff = 16 + streamCount * 4 + totalChunks * 8;
        int formatSize = 10;
        int payloadArea = streamCount * formatSize;
        var buf = new byte[doff + payloadArea];

        "ADAT"u8.CopyTo(buf);
        BinaryPrimitives.WriteUInt16LittleEndian(buf.AsSpan(6), 0xFF20);
        BinaryPrimitives.WriteInt32LittleEndian(buf.AsSpan(8), streamCount);
        BinaryPrimitives.WriteInt32LittleEndian(buf.AsSpan(12), doff);

        for (int s = 0; s < streamCount; s++)
        {
            uint entry = ((uint)chunksPerStream << 29) | (ids[s] & 0x1FFF_FFFFu);
            BinaryPrimitives.WriteUInt32LittleEndian(buf.AsSpan(16 + s * 4), entry);
        }

        int chunkPos = 16 + streamCount * 4;
        int payloadPos = doff;
        for (int s = 0; s < streamCount; s++)
        {
            ulong formatChunk = ((ulong)AwcFile.TagFormat << 56) | ((ulong)(uint)formatSize << 28) | (uint)payloadPos;
            BinaryPrimitives.WriteUInt64LittleEndian(buf.AsSpan(chunkPos), formatChunk);
            chunkPos += 8;

            BinaryPrimitives.WriteUInt32LittleEndian(buf.AsSpan(payloadPos), sampleCount);
            BinaryPrimitives.WriteUInt16LittleEndian(buf.AsSpan(payloadPos + 8), (ushort)sampleRate);
            payloadPos += formatSize;

            for (int k = 1; k < chunksPerStream; k++)
            {
                ulong dataChunk = ((ulong)AwcFile.TagData << 56) | (100UL << 28) | (uint)(doff + payloadArea);
                BinaryPrimitives.WriteUInt64LittleEndian(buf.AsSpan(chunkPos), dataChunk);
                chunkPos += 8;
            }
        }

        return buf;
    }
}
