/* RAGEFORGE - Texture Format Tests */

using RageForge.Core.Ttpf;

namespace RageForge.Core.Tests;

public class TextureFormatTests
{
    [Theory]
    [InlineData(54u, TtpfFormat.R16F, 2u)]
    [InlineData(10u, TtpfFormat.Rgba16F, 8u)]
    [InlineData(11u, TtpfFormat.Rgba16, 8u)]
    [InlineData(65u, TtpfFormat.R8, 1u)]
    [InlineData(95u, TtpfFormat.Bc6U, 16u)]
    [InlineData(96u, TtpfFormat.Bc6S, 16u)]
    public void Maps_dxgi_formats(uint dxgi, TtpfFormat format, uint bytesPerElement)
    {
        Assert.Equal(format, TtpfFormats.FromDxgi(dxgi));
        Assert.Equal(bytesPerElement, format.BytesPerElem());
    }

    [Fact]
    public void Half_float_is_tone_mapped_to_srgb()
    {
        byte[] data = [0x00, 0x00, 0x00, 0x3C, 0x00, 0x38, 0x00, 0x00];
        var rgba = TtpfDecoder.ToRgba(TtpfFormat.R16F, data, 4, 1);
        Assert.Equal(0, rgba[0]);
        Assert.Equal(255, rgba[4]);
        Assert.Equal(188, rgba[8]);
        Assert.Equal(255, rgba[11]);
    }

    [Fact]
    public void Rgba16_keeps_high_bytes()
    {
        byte[] data = [0x11, 0xAA, 0x22, 0xBB, 0x33, 0xCC, 0x44, 0xDD];
        Assert.Equal(new byte[] { 0xAA, 0xBB, 0xCC, 0xDD }, TtpfDecoder.ToRgba(TtpfFormat.Rgba16, data, 1, 1));
    }

    [Theory]
    [InlineData(4u, 128u, 128u)]
    [InlineData(2u, 256u, 128u)]
    [InlineData(1u, 256u, 256u)]
    public void D64k_small_elements_fill_one_64k_block(uint bpe, uint blockW, uint blockH)
    {
        var layout = Gfx10Layout.Create(Swizzle.D64K, blockW, blockH, 1, bpe);
        Assert.NotNull(layout);
        Assert.Equal(65536ul, layout!.BlockBytes);
        Assert.Equal(blockW, layout.BlockWidth);
        Assert.Equal(blockH, layout.BlockHeight);
    }

    [Theory]
    [InlineData(4u, 32u, 32u)]
    [InlineData(2u, 64u, 32u)]
    [InlineData(1u, 64u, 64u)]
    public void Standard_4k_blocks_cover_small_elements(uint bpe, uint blockW, uint blockH)
    {
        var layout = Gfx10Layout.Create(Swizzle.S4K, blockW, blockH, 1, bpe);
        Assert.NotNull(layout);
        Assert.Equal(4096ul, layout!.BlockBytes);
        Assert.Equal(blockW, layout.BlockWidth);
        Assert.Equal(blockH, layout.BlockHeight);
    }
}
