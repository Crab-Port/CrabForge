/* RAGEFORGE - Gfx10 Layout Tests */

using RageForge.Core.Ttpf;

namespace RageForge.Core.Tests;

public class Gfx10LayoutTests
{
    [Fact]
    public void Sizes_match_store_spacing()
    {
        Assert.Equal(4096ul, Gfx10Layout.Create(Swizzle.S4K, 16, 16, 6, 8)!.Total);

        var l = Gfx10Layout.Create(Swizzle.S4K, 32, 32, 7, 8)!;
        Assert.Equal(12288ul, l.Total);
        Assert.Equal(4096ul, l.Mips[0].Offset);
        Assert.True(l.Mips[1].IsTail);
        Assert.Equal(16u, l.Mips[1].TailX);
        Assert.Equal(0u, l.Mips[1].TailY);

        Assert.Equal(16384ul, Gfx10Layout.Create(Swizzle.S4K, 32, 16, 6, 16)!.Total);
    }

    [Fact]
    public void Arrays_and_cube_copies_match_store_spacing()
    {
        var l = Gfx10Layout.Create(Swizzle.D64K, 64, 64, 9, 16)!.WithSlices(8);
        Assert.Equal(1ul << 20, l.Total);
        Assert.Equal((8ul * 65536, 9ul * 65536), l.MipSpan(0));
        Assert.Equal(11ul * 65536, l.Addr(0, 3, 0, 0));

        var c = Gfx10Layout.Create(Swizzle.S4K, 32, 32, 6, 16)!.WithCubeCopies(6, 3, null)!;
        Assert.Equal(18ul * 4096, c.Base);
        Assert.Equal((18ul + 36) * 4096, c.Total);

        var c2 = Gfx10Layout.Create(Swizzle.S4K, 128, 128, 7, 8)!.WithCubeCopies(6, 4, null)!;
        Assert.Equal(104ul * 4096, c2.Base);
        Assert.Equal((104ul + 258) * 4096, c2.Total);
    }

    [Fact]
    public void Standard_4k_swizzle_orders_uncompressed_elements()
    {
        var r32 = Gfx10Layout.Create(Swizzle.S4K, 64, 64, 1, 4)!;
        Assert.Equal((32u, 32u), (r32.BlockWidth, r32.BlockHeight));
        Assert.Equal(16ul, r32.Addr(0, 0, 0, 1));
        Assert.Equal(128ul, r32.Addr(0, 0, 4, 0));
        Assert.Equal(256ul, r32.Addr(0, 0, 0, 8));
        Assert.Equal(4096ul, r32.Addr(0, 0, 32, 0));
        Assert.Equal(8192ul, r32.Addr(0, 0, 0, 32));

        var r16 = Gfx10Layout.Create(Swizzle.S4K, 64, 32, 1, 2)!;
        Assert.Equal((64u, 32u), (r16.BlockWidth, r16.BlockHeight));
        Assert.Equal(16ul, r16.Addr(0, 0, 0, 1));
        Assert.Equal(128ul, r16.Addr(0, 0, 8, 0));
        Assert.Equal(256ul, r16.Addr(0, 0, 0, 8));
        Assert.Equal(2048ul, r16.Addr(0, 0, 32, 0));

        var r8 = Gfx10Layout.Create(Swizzle.S4K, 64, 64, 1, 1)!;
        Assert.Equal((64u, 64u), (r8.BlockWidth, r8.BlockHeight));
        Assert.Equal(16ul, r8.Addr(0, 0, 0, 1));
        Assert.Equal(255ul, r8.Addr(0, 0, 15, 15));
        Assert.Equal(256ul, r8.Addr(0, 0, 0, 16));
        Assert.Equal(512ul, r8.Addr(0, 0, 16, 0));

        var mips = Gfx10Layout.Create(Swizzle.S4K, 32, 32, 2, 4)!;
        Assert.Equal(8192ul, mips.Total);
        Assert.True(mips.Mips[1].IsTail);
    }
}
