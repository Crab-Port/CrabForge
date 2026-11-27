/* RAGEFORGE - LOD Format Tests */

using System.Buffers.Binary;
using RageForge.Core.Carve;
using RageForge.Core.Model;
using RageForge.Core.World;

namespace RageForge.Core.Tests;

public class LodFormatTests
{
    private const ulong Sys = 0x5000_0000UL;

    private static void Put16(byte[] b, int o, ushort v) => BinaryPrimitives.WriteUInt16LittleEndian(b.AsSpan(o), v);
    private static void Put32(byte[] b, int o, uint v) => BinaryPrimitives.WriteUInt32LittleEndian(b.AsSpan(o), v);
    private static void PutF(byte[] b, int o, float v) => BinaryPrimitives.WriteSingleLittleEndian(b.AsSpan(o), v);
    private static void Put64(byte[] b, int o, ulong v) => BinaryPrimitives.WriteUInt64LittleEndian(b.AsSpan(o), v);

    private static readonly uint[] TileHashes = [0x0000_0101, 0x0000_0202, 0x0000_0303, 0x0000_0404];
    private static readonly int[] TileDrawables = [0x700, 0x7e0, 0x620, 0x540];

    private static byte[] Dictionary()
    {
        var sys = new byte[0x2800];
        const int items = 0x21b0, hashes = 0x26a0;
        Put64(sys, 0x20, Sys | hashes);
        Put16(sys, 0x28, 4);
        Put16(sys, 0x2a, 4);
        Put64(sys, 0x30, Sys | items);
        Put16(sys, 0x38, 4);
        Put16(sys, 0x3a, 4);
        for (int k = 0; k < 4; k++)
        {
            Put32(sys, hashes + 4 * k, TileHashes[k]);
            Put64(sys, items + 8 * k, Sys | (uint)TileDrawables[k]);
            int d = TileDrawables[k];
            int collection = 0x2400 + 0x40 * k, models = collection + 0x10, model = 0x1c00 + 0x40 * k, geoms = model + 0x30;
            Put64(sys, d + 0x10, Sys | 0x1e80);
            Put64(sys, d + 0x50, Sys | (uint)collection);
            Put64(sys, collection, Sys | (uint)models);
            Put16(sys, collection + 8, 1);
            Put64(sys, models, Sys | (uint)model);
            Put64(sys, model + 8, Sys | (uint)geoms);
            Put16(sys, model + 0x10, 1);
            Put64(sys, geoms, Sys | (uint)(0x1000 + 0x80 * k));
        }
        return sys;
    }

    [Fact]
    public void Reads_drawable_dictionary_children()
    {
        var children = DrawableTree.Dictionary(RageResource.FromPages(Dictionary(), []));

        Assert.NotNull(children);
        Assert.Equal(TileHashes, children!.Select(c => c.Hash));
        Assert.Equal(TileDrawables, children.Select(c => c.Drawable));
    }

    [Fact]
    public void Follows_high_lod_to_its_geometry_structs()
    {
        var r = RageResource.FromPages(Dictionary(), []);

        var geoms = DrawableTree.GeometryStructs(r, 0x7e0);

        Assert.Equal([0x1080], geoms!);
        Assert.Equal(0x1e80, DrawableTree.ShaderGroup(r, 0x7e0));
        Assert.Null(DrawableTree.GeometryStructs(r, 0x7e0, lod: 1));
    }

    [Fact]
    public void Rejects_resources_without_matching_counts()
    {
        var sys = Dictionary();
        Put16(sys, 0x38, 3);

        Assert.Null(DrawableTree.Dictionary(RageResource.FromPages(sys, [])));
    }

    [Fact]
    public void Reads_archetype_lod_distance_and_radius()
    {
        var sys = new byte[0x400];
        const int table = 0x300, records = 0x60;
        Put64(sys, 0x38, Sys | table);
        Put16(sys, 0x4c, 1);
        Put32(sys, table, ArchetypeDefs.Field);
        Put32(sys, table + 4, 2 * ArchetypeDefs.RecordSize);
        Put64(sys, table + 8, Sys | records);
        PutF(sys, records + 0x38, 450f);
        PutF(sys, records + 0x64, 45.27f);
        Put32(sys, records + 0x74, 0x1111_1111);
        PutF(sys, records + ArchetypeDefs.RecordSize + 0x38, 1000f);
        Put32(sys, records + ArchetypeDefs.RecordSize + 0x74, 0x2222_2222);

        var defs = ArchetypeDefs.Parse(RageResource.FromPages(sys, []));

        Assert.NotNull(defs);
        Assert.Equal(new ArchetypeDef(0x1111_1111, 450f, 45.27f), defs![0]);
        Assert.Equal(1000f, defs[1].LodDistance);
    }
}
