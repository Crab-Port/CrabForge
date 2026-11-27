/* RAGEFORGE - RPF9 Header Tests */

using System.Buffers.Binary;
using RageForge.Core.Rpf9;

namespace RageForge.Core.Tests;

public class Rpf9HeaderTests
{
    private static byte[] Header(uint tocEnd = 704, uint tocFieldB = 672, uint namesSize = 96, ulong tocHash = 0x0123_4567_89ab_cdefUL,
        uint count = 5, uint keyId = 0x1234_5678, uint flags = 0x0102_0001)
    {
        var h = new byte[Rpf9Header.Size];
        Rpf9Header.Magic.CopyTo(h);
        BinaryPrimitives.WriteUInt32LittleEndian(h.AsSpan(0x04), tocEnd);
        BinaryPrimitives.WriteUInt32LittleEndian(h.AsSpan(0x08), tocFieldB);
        BinaryPrimitives.WriteUInt32LittleEndian(h.AsSpan(0x0C), namesSize);
        BinaryPrimitives.WriteUInt64BigEndian(h.AsSpan(0x10), tocHash);
        BinaryPrimitives.WriteUInt32LittleEndian(h.AsSpan(0x18), Rpf9Header.ExpectedConst18);
        BinaryPrimitives.WriteUInt32LittleEndian(h.AsSpan(0x1C), Rpf9Header.ExpectedConst1C);
        BinaryPrimitives.WriteUInt32LittleEndian(h.AsSpan(0x24), count);
        BinaryPrimitives.WriteUInt32LittleEndian(h.AsSpan(0x28), keyId);
        BinaryPrimitives.WriteUInt32LittleEndian(h.AsSpan(0x2C), flags);
        BinaryPrimitives.WriteUInt32LittleEndian(h.AsSpan(0x30), Rpf9Header.ExpectedConst30);
        return h;
    }

    [Fact]
    public void Parses_header_fields()
    {
        var h = Rpf9Header.Read(Header());

        Assert.Equal(704u, h.TocEnd);
        Assert.Equal(672u, h.TocFieldB);
        Assert.Equal(96u, h.NamesSize);
        Assert.Equal("0123456789abcdef", h.TocHashHex);
        Assert.Equal(5u, h.Count);
        Assert.Equal(0x12345678u, h.KeyId);
    }

    [Fact]
    public void Shape_is_the_low_flags_byte_and_tail_is_the_toc_difference()
    {
        var h = Rpf9Header.Read(Header(tocEnd: 608, tocFieldB: 576, flags: 0x0002));
        Assert.Equal(2, h.Shape);
        Assert.Equal(32u, h.TailSize);
    }

    [Fact]
    public void Invariant_constants_hold()
    {
        Assert.True(Rpf9Header.Read(Header()).ConstantsMatch);
    }

    [Fact]
    public void Changed_constant_is_detected()
    {
        var bytes = Header();
        BinaryPrimitives.WriteUInt32LittleEndian(bytes.AsSpan(0x30), 17);
        Assert.False(Rpf9Header.Read(bytes).ConstantsMatch);
    }

    [Fact]
    public void Rejects_non_rpf9_data()
    {
        var bad = new byte[Rpf9Header.Size];
        Assert.Throws<InvalidDataException>(() => Rpf9Header.Read(bad));
    }

    [Fact]
    public void Rejects_short_buffer()
    {
        Assert.Throws<ArgumentException>(() => Rpf9Header.Read(new byte[16]));
    }
}
