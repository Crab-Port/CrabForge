/* RAGEFORGE - Tint And LOD Tests */

using System.Buffers.Binary;
using System.Numerics;
using RageForge.Core.Carve;
using RageForge.Core.Model;
using RageForge.Core.Ttpf;
using RageForge.Core.World;

namespace RageForge.Core.Tests;

public class TintAndLodTests
{
    private static void Put16(byte[] b, int o, ushort v) => BinaryPrimitives.WriteUInt16LittleEndian(b.AsSpan(o), v);
    private static void Put32(byte[] b, int o, uint v) => BinaryPrimitives.WriteUInt32LittleEndian(b.AsSpan(o), v);
    private static void Put64(byte[] b, int o, ulong v) => BinaryPrimitives.WriteUInt64LittleEndian(b.AsSpan(o), v);
    private static void PutF(byte[] b, int o, float v) => BinaryPrimitives.WriteSingleLittleEndian(b.AsSpan(o), v);
    private static ulong Ptr(int o) => 0x5000_0000UL | (uint)o;

    private static byte[] Block(bool schema, int tintAt, int levelAt)
    {
        var sys = new byte[0x2000];
        const int fields = 0x100, block = 0x200, parents = 0x300, entities = 0x400, structs = 0x700, members = 0x800;
        Put64(sys, 0x38, Ptr(fields));
        Put16(sys, 0x4c, 3);
        Put32(sys, fields, MapPlacement.BlockField);
        Put32(sys, fields + 4, 0x100);
        Put64(sys, fields + 8, Ptr(block));
        Put32(sys, fields + 16, MapPlacement.ParentBlocksField);
        Put32(sys, fields + 20, 16);
        Put64(sys, fields + 24, Ptr(parents));
        Put32(sys, fields + 32, MapPlacement.EntitiesField);
        Put32(sys, fields + 36, 3 * 0x90);
        Put64(sys, fields + 40, Ptr(entities));

        Put64(sys, block + 0x10, 0x1122_3344_5566_7788UL);
        Put32(sys, block + 0x18, 2);
        Put64(sys, parents, 0xaaaa_0000_0000_0001UL);
        Put64(sys, parents + 8, 0xbbbb_0000_0000_0002UL);

        uint[] tints = [0, 3, 7];
        byte[] levels = [0, 1, 5];
        for (int i = 0; i < 3; i++)
        {
            int b = entities + i * 0x90;
            PutF(sys, b + 0x1c, 1f);
            PutF(sys, b + 0x54, 1f);
            PutF(sys, b + 0x58, 1f);
            Put32(sys, b + 0x5c, i == 0 ? 0xffff_0004u : i == 1 ? 0x0002_0006u : uint.MaxValue);
            Put32(sys, b + tintAt, tints[i]);
            sys[b + levelAt] = levels[i];
        }

        if (schema)
        {
            Put64(sys, 0x28, Ptr(structs));
            Put16(sys, 0x48, 1);
            Put32(sys, structs, MapPlacement.EntitiesField);
            Put64(sys, structs + 0x10, Ptr(members));
            Put32(sys, structs + 0x18, 0x90);
            Put16(sys, structs + 0x1e, 2);
            Put32(sys, members, MapPlacement.TintMember);
            Put32(sys, members + 4, (uint)tintAt);
            Put32(sys, members + 8, 0x15);
            Put32(sys, members + 16, MapPlacement.LodLevelMember);
            Put32(sys, members + 20, (uint)levelAt);
            Put32(sys, members + 24, 0x60);
        }
        return sys;
    }

    [Fact]
    public void Entity_tint_and_lod_level_come_from_the_schema_offsets()
    {
        var mp = MapPlacement.Parse(RageResource.FromPages(Block(schema: true, tintAt: 0x74, levelAt: 0x80), []))!;
        Assert.Equal(new uint[] { 0, 3, 7 }, mp.Entities.Select(e => e.Tint));
        Assert.Equal(new[] { LodLevel.Hd, LodLevel.Lod, LodLevel.OrphanHd }, mp.Entities.Select(e => e.Level));
        var st = PlacementSchema.Struct(RageResource.FromPages(Block(true, 0x74, 0x80), []), MapPlacement.EntitiesField)!;
        Assert.Equal(0x90, st.Size);
        Assert.Equal(0x74, st.OffsetOf(MapPlacement.TintMember));
    }

    [Fact]
    public void Without_schema_tint_and_lod_level_use_the_game_offsets()
    {
        var mp = MapPlacement.Parse(RageResource.FromPages(Block(schema: false, tintAt: MapPlacement.DefaultTintOffset, levelAt: MapPlacement.DefaultLodLevelOffset), []))!;
        Assert.Equal(new uint[] { 0, 3, 7 }, mp.Entities.Select(e => e.Tint));
        Assert.Equal(LodLevel.Lod, mp.Entities[1].Level);
        Assert.True(mp.Entities[1].IsLod);
        Assert.False(mp.Entities[2].IsLod);
        Assert.Equal(0x1122_3344_5566_7788UL, mp.Name);
        Assert.Equal(new[] { 0xaaaa_0000_0000_0001UL, 0xbbbb_0000_0000_0002UL }, mp.ParentBlocks);
    }

    [Fact]
    public void Only_links_with_an_empty_high_half_are_lod_parents()
    {
        var mp = MapPlacement.Parse(RageResource.FromPages(Block(false, 0x70, 0x7e), []))!;
        Assert.Equal(4, mp.Entities[0].LodParentIndex);
        Assert.Equal(-1, mp.Entities[1].LodParentIndex);
        Assert.Equal(-1, mp.Entities[2].LodParentIndex);
    }

    private static MapEntity Entity(Vector2 at, LodLevel level, int parent = -1) =>
        new(1, new Vector3(at, 0), Quaternion.Identity, 1, 1, parent, 100, 0, 0, Level: level);

    private static MapPlacement Placement(params MapEntity[] entities) => new()
    {
        Entities = entities, Rooms = [], EntitySets = [], PortalCount = 0, Fields = new Dictionary<uint, (int, int)>(),
    };

    [Fact]
    public void Lod_parent_is_the_nearest_higher_level_entity_among_parent_blocks()
    {
        var child = Entity(new(100, 100), LodLevel.Hd, unchecked((int)0xffff_0001));
        var hdNeighbours = Placement(Entity(new(0, 0), LodLevel.Hd), Entity(new(100, 100), LodLevel.Hd));
        var farLods = Placement(Entity(new(0, 0), LodLevel.Lod), Entity(new(900, 900), LodLevel.Lod));
        var nearLods = Placement(Entity(new(0, 0), LodLevel.Lod), Entity(new(101, 100), LodLevel.Lod));
        Assert.Equal((2, 1), MapPlacement.ResolveLodParent(child, [hdNeighbours, null, nearLods, farLods]));
        Assert.Equal((1, 1), MapPlacement.ResolveLodParent(child, [hdNeighbours, farLods]));
        Assert.Null(MapPlacement.ResolveLodParent(child, [hdNeighbours]));
        Assert.Null(MapPlacement.ResolveLodParent(child with { Parent = 0x0003_0001 }, [nearLods]));
    }

    private static TintPalette Palette()
    {
        var rgba = new byte[4 * (256 + 2)];
        for (int i = 0; i < 256; i++)
        {
            rgba[4 * i] = (byte)(i / 64 * 60);
            rgba[4 * i + 1] = (byte)(i % 64);
        }
        return TintPalette.FromRgba(rgba);
    }

    [Fact]
    public void Palette_rows_follow_the_extra_texel_count()
    {
        var palette = Palette();
        Assert.Equal(64, palette.RowLength);
        Assert.Equal(4, palette.Rows);
        Assert.Equal(0xff00_0578u, palette.Colour(2, 5) & 0xffff_ffffu);
    }

    private static DecodedMesh TintedQuad() => new()
    {
        Positions = [new(0, 0, 0), new(1, 0, 0), new(1, 1, 0), new(0, 1, 0)],
        Indices = [0, 1, 2, 0, 2, 3],
        Colors = [0, 0, 5, 255, 0, 0, 5, 255, 0, 0, 5, 255, 0, 0, 5, 255],
        Tint = Palette(),
    };

    [Fact]
    public void Baked_batches_tint_each_instance_with_its_own_row()
    {
        var mesh = TintedQuad();
        mesh.KeepTintIndex();
        var model = new SceneModel(1, "quad", [mesh], new Vector3(0.5f, 0.5f, 0), 1f) { TintRows = 4 };
        var scene = new Scene
        {
            Models = [model],
            Instances = [new SceneInstance(0, 0, Matrix4x4.Identity, 0), new SceneInstance(0, 1, Matrix4x4.CreateTranslation(5, 0, 0), 3)],
            MissingModels = 0,
        };
        var batch = Assert.Single(SceneBatcher.Build(scene));
        uint first = BitConverter.SingleToUInt32Bits(batch.Vertices[8]);
        uint last = BitConverter.SingleToUInt32Bits(batch.Vertices[7 * SceneBatcher.Stride + 8]);
        Assert.Equal(0u, first & 0xff);
        Assert.Equal(180u, last & 0xff);
        Assert.Equal(5u, (last >> 8) & 0xff);
    }

    private static DecodedMesh BigTintedMesh(int vertices)
    {
        var colours = new byte[4 * vertices];
        for (int i = 0; i < vertices; i++) colours[4 * i + 2] = 5;
        return new DecodedMesh
        {
            Positions = [.. Enumerable.Range(0, vertices).Select(i => new Vec3(i % 3, i / 3 % 2, 0))],
            Indices = [0, 1, 2],
            Colors = colours,
            Tint = Palette(),
        };
    }

    [Fact]
    public void Instanced_groups_are_split_by_tint_row()
    {
        var mesh = BigTintedMesh(20_000);
        mesh.KeepTintIndex();
        var model = new SceneModel(1, "quad", [mesh], Vector3.Zero, 1f) { TintRows = 4 };
        Assert.Equal(3, model.RowOf(9));
        var instances = Enumerable.Range(0, 4).Select(i => new SceneInstance(0, i, Matrix4x4.CreateTranslation(i, 0, 0), i % 2)).ToList();
        var scene = new Scene { Models = [model], Instances = instances, MissingModels = 0 };
        var groups = SceneBatcher.Groups(scene);
        var merged = SceneBatcher.MergeModels(scene, [(0, 0), (0, 1)]);
        Assert.Equal(2, groups.Count);
        Assert.Equal(new[] { 0, 1 }, groups.Select(g => g.Tint).Order());
        uint row0 = BitConverter.SingleToUInt32Bits(merged[(0, 0)][0].Vertices[8]);
        uint row1 = BitConverter.SingleToUInt32Bits(merged[(0, 1)][0].Vertices[8]);
        Assert.Equal(0u, row0 & 0xff);
        Assert.Equal(60u, row1 & 0xff);
    }
}
