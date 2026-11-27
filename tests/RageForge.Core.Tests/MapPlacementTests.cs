/* RAGEFORGE - Map Placement Tests */

using System.Buffers.Binary;
using RageForge.Core.Carve;
using RageForge.Core.Hashing;
using RageForge.Core.World;

namespace RageForge.Core.Tests;

public class MapPlacementTests
{
    [Theory]
    [InlineData("diffuseTex", 0xc8e8c282u)]
    [InlineData("test_place_armory", 0xde06697fu)]
    [InlineData("TEST_PLACE_ARMORY", 0xde06697fu)]
    public void Joaat_matches_game_hashes(string text, uint expected) =>
        Assert.Equal(expected, Joaat.Hash(text));

    private static void Put32(byte[] b, int o, uint v) => BinaryPrimitives.WriteUInt32LittleEndian(b.AsSpan(o), v);
    private static void PutF(byte[] b, int o, float v) => BinaryPrimitives.WriteSingleLittleEndian(b.AsSpan(o), v);
    private static void Put64(byte[] b, int o, ulong v) => BinaryPrimitives.WriteUInt64LittleEndian(b.AsSpan(o), v);

    private static byte[] Interior()
    {
        var sys = new byte[0x1000];
        const int table = 0x100, entities = 0x200, rooms = 0x400;
        Put64(sys, 0x38, 0x5000_0000UL | table);
        BinaryPrimitives.WriteUInt16LittleEndian(sys.AsSpan(0x4c), 2);

        Put32(sys, table, MapPlacement.EntitiesField);
        Put32(sys, table + 4, 2 * 0x90);
        Put64(sys, table + 8, 0x5000_0000UL | entities);
        Put32(sys, table + 16, MapPlacement.RoomsField);
        Put32(sys, table + 20, 2 * 0x70);
        Put64(sys, table + 24, 0x5000_0000UL | rooms);

        for (int i = 0; i < 2; i++)
        {
            int b = entities + i * 0x90;
            PutF(sys, b + 0x1c, 1f);
            PutF(sys, b + 0x38, 2.047f + i);
            PutF(sys, b + 0x3c, 9.581f);
            PutF(sys, b + 0x40, 6.176f);
            Put32(sys, b + 0x44, Joaat.Hash(i == 0 ? "test_place_armory" : "test_place_armory2"));
            PutF(sys, b + 0x54, 1f);
            PutF(sys, b + 0x58, 1f);
            Put32(sys, b + 0x5c, uint.MaxValue);
        }
        Put32(sys, rooms + 0x70, 0x3333_3333);
        return sys;
    }

    [Fact]
    public void Parses_entities_and_rooms()
    {
        var mp = MapPlacement.Parse(RageResource.FromPages(Interior(), []));
        Assert.NotNull(mp);
        Assert.True(mp!.IsInterior);
        Assert.Equal(2, mp.Entities.Count);
        Assert.Equal(0xde06697fu, mp.Entities[0].Archetype);
        Assert.Equal(2.047f, mp.Entities[0].Position.X, 3);
        Assert.Equal(3.047f, mp.Entities[1].Position.X, 3);
        Assert.Equal(1f, mp.Entities[0].Rotation.W);
        Assert.Equal(-1, mp.Entities[0].Parent);
        Assert.Equal(2, mp.Rooms.Count);
        Assert.Equal(0x3333_3333u, mp.Rooms[1].Name);
    }

    [Fact]
    public void Rejects_resources_without_entity_table()
    {
        Assert.Null(MapPlacement.Parse(RageResource.FromPages(new byte[0x200], [])));
    }
}
