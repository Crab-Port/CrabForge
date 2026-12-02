/* RAGEFORGE - Material fallback tests */

using System.Buffers.Binary;
using RageForge.Core.Carve;
using RageForge.Core.Model;

namespace RageForge.Core.Tests;

public class MaterialFallbackTests
{
    private const ulong Sys = 0x5000_0000UL;

    private static void Put16(byte[] b, int o, ushort v) => BinaryPrimitives.WriteUInt16LittleEndian(b.AsSpan(o), v);
    private static void Put32(byte[] b, int o, uint v) => BinaryPrimitives.WriteUInt32LittleEndian(b.AsSpan(o), v);
    private static void Put64(byte[] b, int o, ulong v) => BinaryPrimitives.WriteUInt64LittleEndian(b.AsSpan(o), v);

    private static byte[] MaterialResource()
    {
        var sys = new byte[0x540];
        const int shader = 0x180, parameters = 0x200, slots = 0x280;
        Put64(sys, 0x100, Sys | shader);
        "atem"u8.CopyTo(sys.AsSpan(shader + 4));
        Put64(sys, shader + 0x10, Sys | slots);
        Put64(sys, shader + 0x20, Sys | parameters);

        const int count = 4;
        sys[parameters + 1] = count;
        uint[] paramNames = [0xc8e8_c282, 0x3463_94ea, 0x0df4_7048, 0x8e0d_63ee];
        ulong[] hashes = [0x1111_1111_1111_1111, 0x2222_2222_2222_2222, 0x3333_3333_3333_3333, 0x4444_4444_4444_4444];
        for (int k = 0; k < count; k++)
        {
            Put32(sys, parameters + 8 + 8 * k, paramNames[k]);
            Put32(sys, parameters + 12 + 8 * k, (uint)(4 * k));
            int texturePointer = 0x300 + 0x40 * k;
            Put64(sys, slots + 8 * k, Sys | (uint)texturePointer);
            Put64(sys, texturePointer + 0x10, 0x980);
            int reference = 0x400 + 0x40 * k;
            Put64(sys, texturePointer + 0x30, Sys | (uint)reference);
            Put64(sys, reference + 8, hashes[k]);
            Put32(sys, reference + 0x10, 6);
        }
        return sys;
    }

    [Fact]
    public void Keeps_all_declared_color_slots_as_fallback_candidates()
    {
        var resource = RageResource.FromPages(MaterialResource(), []);
        var geometries = new List<Geometry> { new() { VertexBuffer = 0, IndexBuffer = 0, RecordOff = 0x1000 } };

        var material = Assert.Single(Materials.Resolve(resource, geometries, catalog: null));

        Assert.Equal(
            [0x1111_1111_1111_1111UL, 0x2222_2222_2222_2222UL, 0x3333_3333_3333_3333UL, 0x4444_4444_4444_4444UL],
            material.ColorCandidates.Select(c => c.Hash).ToArray());
        Assert.Equal(0x1111_1111_1111_1111UL, material.StreamHash);
        Assert.False(material.Fallback);
        Assert.Collection(material.ColorCandidates,
            c => Assert.Equal(0x1111_1111_1111_1111UL, c.Hash),
            c => Assert.Equal(0x2222_2222_2222_2222UL, c.Hash),
            c => Assert.Equal(0x3333_3333_3333_3333UL, c.Hash),
            c => Assert.Equal(0x4444_4444_4444_4444UL, c.Hash));
    }
}
