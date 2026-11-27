/* RAGEFORGE - RPF9 Archive Tests */

using RageForge.Core.Rpf9;

namespace RageForge.Core.Tests;

public class Rpf9ArchiveTests
{
    private static byte[] BuildArchive(uint tocEnd)
    {
        var buffer = new byte[Rpf9Header.Size + tocEnd];
        Rpf9Header.Magic.CopyTo(buffer);
        BitConverter.GetBytes(tocEnd).CopyTo(buffer, 0x04);
        BitConverter.GetBytes(Rpf9Header.ExpectedConst18).CopyTo(buffer, 0x18);
        BitConverter.GetBytes(Rpf9Header.ExpectedConst1C).CopyTo(buffer, 0x1C);
        BitConverter.GetBytes(Rpf9Header.ExpectedConst30).CopyTo(buffer, 0x30);
        for (int i = 0; i < tocEnd; i++) buffer[Rpf9Header.Size + i] = (byte)(i * 31 + 7);
        return buffer;
    }

    [Fact]
    public void Read_extracts_raw_toc_of_declared_size()
    {
        var archive = Rpf9Archive.Read(BuildArchive(608));
        Assert.Equal(608, archive.RawToc.Length);
        Assert.Equal((byte)7, archive.RawToc[0]);
        Assert.Equal(unchecked((byte)(607 * 31 + 7)), archive.RawToc[^1]);
    }

    [Fact]
    public void Read_rejects_truncated_toc()
    {
        var buffer = BuildArchive(608);
        Assert.Throws<InvalidDataException>(() => Rpf9Archive.Read(buffer.AsSpan(0, Rpf9Header.Size + 100)));
    }
}
