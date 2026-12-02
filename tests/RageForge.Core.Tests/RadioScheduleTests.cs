/* RAGEFORGE - Radio Schedule Tests */

using System.Buffers.Binary;
using RageForge.Core.Audio;
using RageForge.Core.Hashing;

namespace RageForge.Core.Tests;

public class RadioScheduleTests
{
    [Fact]
    public void Parses_named_pools_and_lists_from_synthetic_config()
    {
        var config = BuildScheduleConfig();

        var pools = RadioMetadata.ParseNamedPools(config);
        var lists = RadioMetadata.ParseNamedLists(config);

        Assert.Equal(2, pools.Count);
        Assert.Equal("TEST_FM_SONGS", pools[0].Name);
        Assert.Equal(2, pools[0].Count);
        Assert.Equal(RadioPoolKind.Songs, pools[0].Kind);
        Assert.Equal("HOST_CHATTER", pools[1].Name);
        Assert.Equal(RadioPoolKind.Host, pools[1].Kind);

        var list = Assert.Single(lists);
        Assert.Equal("TEST_FM_IDS", list.Name);
        Assert.Equal(7u, list.HeaderValue);
        Assert.Equal(2, list.Entries.Count);
        Assert.Equal("TEST_ID_A", list.Entries[0].Name);
        Assert.Equal(7u, list.Entries[0].Value);
    }

    [Fact]
    public void Parses_station_schedule_and_matches_pool_names()
    {
        var config = BuildScheduleConfig();
        const string registry = "Core.RadioStation.TEST_FM\nCore.RadioStation.OTHER";

        var schedule = RadioMetadata.ParseSchedule(config, registry);

        Assert.Equal(2, schedule.Stations.Count);
        var test = Assert.Single(schedule.StationPools, s => s.Station.DisplayName == "Test FM");
        Assert.Single(test.Pools);
        Assert.Equal("TEST_FM_SONGS", test.Pools[0].Name);
        Assert.Single(test.Lists);

        var other = Assert.Single(schedule.StationPools, s => s.Station.DisplayName == "Other");
        Assert.Empty(other.Pools);
        Assert.Single(schedule.UnassignedPools);
        Assert.Equal("HOST_CHATTER", schedule.UnassignedPools[0].Name);
    }

    [Theory]
    [InlineData("SONGS", RadioPoolKind.Songs)]
    [InlineData("SONGS_W_TRANSITIONS", RadioPoolKind.SongsWithTransitions)]
    [InlineData("FULL_SONG_RADIO", RadioPoolKind.FullSongRadio)]
    [InlineData("RADIO_PRE-SONG", RadioPoolKind.PreSong)]
    [InlineData("HOST_CHATTER", RadioPoolKind.Host)]
    [InlineData("ADS", RadioPoolKind.Ads)]
    [InlineData("NEWS", RadioPoolKind.News)]
    [InlineData("WEATHER", RadioPoolKind.Weather)]
    [InlineData("TEST_JINGLE", RadioPoolKind.Jingles)]
    [InlineData("TEST_ID_01", RadioPoolKind.Idents)]
    [InlineData("TEST_UNKNOWN", RadioPoolKind.Other)]
    public void Classifies_pool_names_without_game_specific_titles(string name, RadioPoolKind expected)
    {
        Assert.Equal(expected, RadioMetadata.ClassifyPoolName(name));
    }

    [Fact]
    public void Exports_schedule_json_without_paths_or_titles()
    {
        var schedule = RadioMetadata.ParseSchedule(BuildScheduleConfig(), "Core.RadioStation.TEST_FM");
        var document = RadioMetadataExporter.Build(schedule);

        var json = RadioMetadataExporter.ToJson(document);

        Assert.Contains("crabforge-radio-metadata-v1", json);
        Assert.Contains("TEST_FM_SONGS", json);
        Assert.DoesNotContain(":\\", json);
    }

    [Fact]
    public void Exports_cue_document_with_known_marker_names()
    {
        var track = new AwcMarkerTrack(
            0,
            48_000,
            1.0,
            [new AwcMarker(Joaat.Hash("BEAT"), "BEAT", 1.0, 0, 0, 0)]);
        var document = RadioMetadataExporter.BuildCues(
            [new RadioCueSource("synthetic@0x0", track)]);

        string json = RadioMetadataExporter.ToCueJson(document);

        Assert.Contains("crabforge-radio-metadata-v1", json);
        Assert.Contains("BEAT", json);
        Assert.Contains("synthetic@0x0", json);
    }

    [Fact]
    public void Parses_station_tracklists_and_cue_tables()
    {
        var config = BuildStationScheduleConfig();
        const string registry = "Core.RadioStation.TEST_FM";

        var cues = RadioMetadata.ParseTrackCues(config);
        var schedule = Assert.Single(RadioMetadata.ParseStationSchedules(config, registry));

        var cue = Assert.Single(cues);
        Assert.Equal(0x2464u, cue.SoundId);
        var pair = Assert.Single(cue.Cues);
        Assert.Equal(Joaat.Hash("INTRO_START"), pair.MarkerHash);
        Assert.Equal(48_000u, pair.SampleOffset);

        var list = Assert.Single(schedule.Lists);
        Assert.Equal("MUSIC", list.Type);
        Assert.Equal(0xB2u, list.GroupId);
        Assert.Equal([0x2464u, 0x2465u], list.SoundIds);
        Assert.Single(schedule.Tracks);
        Assert.Equal(0x2464u, schedule.Tracks[0].SoundId);
    }

    [Fact]
    public void Detects_intro_and_outro_cue_marker_names()
    {
        Assert.Equal("INTRO_START", AwcFile.MarkerName(Joaat.Hash("INTRO_START")));
        Assert.Equal("INTRO_END", AwcFile.MarkerName(Joaat.Hash("INTRO_END")));
        Assert.Equal("OUTRO_START", AwcFile.MarkerName(Joaat.Hash("OUTRO_START")));
        Assert.Equal("OUTRO_END", AwcFile.MarkerName(Joaat.Hash("OUTRO_END")));
    }

    private static byte[] BuildStationScheduleConfig()
    {
        var settings = new byte[76];
        settings[0] = 0x11;
        BinaryPrimitives.WriteUInt32LittleEndian(settings.AsSpan(8), 0xB2);
        var list = new byte[12 + 2 * 4];
        list[0] = 0x02;
        BinaryPrimitives.WriteUInt32LittleEndian(list.AsSpan(8), 2);
        BinaryPrimitives.WriteUInt32LittleEndian(list.AsSpan(12), 0x2464);
        BinaryPrimitives.WriteUInt32LittleEndian(list.AsSpan(16), 0x2465);
        var cue = new byte[28];
        cue[0] = 0x13;
        BinaryPrimitives.WriteUInt32LittleEndian(cue.AsSpan(8), 2);
        BinaryPrimitives.WriteUInt32LittleEndian(cue.AsSpan(12), 0);
        BinaryPrimitives.WriteUInt32LittleEndian(cue.AsSpan(16), 0x2464);
        BinaryPrimitives.WriteUInt32LittleEndian(cue.AsSpan(20), Joaat.Hash("INTRO_START"));
        BinaryPrimitives.WriteUInt32LittleEndian(cue.AsSpan(24), 48_000);

        int settingsStart = 4;
        int listStart = settingsStart + settings.Length;
        int cueStart = listStart + list.Length;
        int size = 4 + settings.Length + list.Length + cue.Length;
        var dataRegion = new byte[size];
        BinaryPrimitives.WriteUInt32LittleEndian(dataRegion, RadioMetadata.ConfigMagic);
        settings.CopyTo(dataRegion, settingsStart);
        list.CopyTo(dataRegion, listStart);
        cue.CopyTo(dataRegion, cueStart);

        var result = new byte[8 + size + 20 + 3 * 8];
        BinaryPrimitives.WriteUInt32LittleEndian(result, 1);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(4), (uint)size);
        dataRegion.CopyTo(result, 8);
        int indexAt = 8 + size;
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt), 4);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 4), 0);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 8), 4);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 12), 0);
        BinaryPrimitives.WriteInt32LittleEndian(result.AsSpan(indexAt + 16), 3);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 20), Joaat.Hash("Core.RadioStation.TEST_FM_MUSIC"));
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 24), (uint)settingsStart);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 28), 0xAAAA_0002);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 32), (uint)listStart);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 36), 0xAAAA_0003);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 40), (uint)cueStart);
        return result;
    }

    private static byte[] BuildScheduleConfig()
    {
        var poolA = BuildPool("TEST_FM_SONGS", groupId: 0x1234, count: 2, kindHint: 0x45);
        var poolB = BuildPool("HOST_CHATTER", groupId: 0x2345, count: 3, kindHint: 0x10);
        var list = BuildList("TEST_FM_IDS", [("TEST_ID_A", 7u), ("TEST_ID_B", 9u)]);

        int poolStart = 4;
        int poolBStart = poolStart + poolA.Length;
        int listStart = poolBStart + poolB.Length;
        int size = 4 + poolA.Length + poolB.Length + list.Length;
        var dataRegion = new byte[size];
        BinaryPrimitives.WriteUInt32LittleEndian(dataRegion, RadioMetadata.ConfigMagic);
        poolA.CopyTo(dataRegion, poolStart);
        poolB.CopyTo(dataRegion, poolBStart);
        list.CopyTo(dataRegion, listStart);

        var result = new byte[8 + size + 20 + 3 * 8];
        BinaryPrimitives.WriteUInt32LittleEndian(result, 1);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(4), (uint)size);
        dataRegion.CopyTo(result, 8);

        int indexAt = 8 + size;
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt), 4);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 4), 0);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 8), 4);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 12), 0);
        BinaryPrimitives.WriteInt32LittleEndian(result.AsSpan(indexAt + 16), 3);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 20), 0xAAAA_0001);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 24), (uint)poolStart);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 28), 0xAAAA_0002);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 32), (uint)poolBStart);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 36), 0xAAAA_0003);
        BinaryPrimitives.WriteUInt32LittleEndian(result.AsSpan(indexAt + 40), (uint)listStart);
        return result;
    }

    private static byte[] BuildPool(string name, uint groupId, int count, byte kindHint)
    {
        var pool = new byte[104];
        pool[0] = 0x69;
        System.Text.Encoding.ASCII.GetBytes(name).CopyTo(pool, 5);
        BinaryPrimitives.WriteUInt32LittleEndian(pool.AsSpan(72), groupId);
        BinaryPrimitives.WriteUInt32LittleEndian(pool.AsSpan(76), 0);
        pool[96] = kindHint;
        BinaryPrimitives.WriteUInt32LittleEndian(pool.AsSpan(100), (uint)count);
        return pool;
    }

    private static byte[] BuildList(string name, IReadOnlyList<(string Name, uint Value)> entries)
    {
        int count = entries.Count + 1;
        var list = new byte[8 + count * 68];
        list[0] = 0x67;
        BinaryPrimitives.WriteUInt16LittleEndian(list.AsSpan(6), (ushort)count);
        System.Text.Encoding.ASCII.GetBytes(name).CopyTo(list, 8);
        BinaryPrimitives.WriteUInt32LittleEndian(list.AsSpan(72), 7);
        for (int i = 0; i < entries.Count; i++)
        {
            int at = 8 + (i + 1) * 68;
            System.Text.Encoding.ASCII.GetBytes(entries[i].Name).CopyTo(list, at);
            BinaryPrimitives.WriteUInt32LittleEndian(list.AsSpan(at + 64), entries[i].Value);
        }
        return list;
    }
}
