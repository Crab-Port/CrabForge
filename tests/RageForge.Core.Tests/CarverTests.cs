/* RAGEFORGE - Carver Tests */

using System.Buffers.Binary;
using System.IO.Compression;
using RageForge.Core.Carve;
using RageForge.Core.Rpf9;

namespace RageForge.Core.Tests;

public class CarverTests
{
    private const int TocEnd = 0x200;

    private static byte[] Zlib(int seed)
    {
        var payload = new byte[4096];
        for (int i = 0; i < payload.Length; i++) payload[i] = (byte)(i * 7 + seed);
        using var ms = new MemoryStream();
        using (var z = new ZLibStream(ms, CompressionLevel.Optimal, leaveOpen: true))
            z.Write(payload);
        return ms.ToArray();
    }

    private static byte[] Archive(uint tocEnd, int tocStream, int dataStream, bool validMagic = true)
    {
        var file = new byte[0x2000];
        if (validMagic) Rpf9Header.Magic.CopyTo(file);
        BinaryPrimitives.WriteUInt32LittleEndian(file.AsSpan(0x04), tocEnd);
        Zlib(1).CopyTo(file, tocStream);
        Zlib(2).CopyTo(file, dataStream);
        return file;
    }

    private static string Write(byte[] data)
    {
        var path = Path.Combine(Path.GetTempPath(), $"rageforge_carver_{Guid.NewGuid():N}.rpf");
        File.WriteAllBytes(path, data);
        return path;
    }

    private static T WithFile<T>(byte[] data, Func<string, T> run)
    {
        var path = Write(data);
        try { return run(path); }
        finally { File.Delete(path); }
    }

    [Fact]
    public void Data_starts_after_the_table_of_contents()
    {
        var start = WithFile(Archive(TocEnd, 0x100, 0x400), Rpf9Carver.DataStart);
        Assert.Equal((ulong)(Rpf9Header.Size + TocEnd), start);
    }

    [Fact]
    public void Streams_inside_the_table_of_contents_are_never_scanned()
    {
        var entries = WithFile(Archive(TocEnd, 0x100, 0x400), p => Rpf9Carver.ScanArchive(p));
        var entry = Assert.Single(entries);
        Assert.Equal(0x400UL, entry.Offset);
    }

    [Fact]
    public void Invalid_header_scans_nothing()
    {
        var path = Write(Archive(TocEnd, 0x100, 0x400, validMagic: false));
        try
        {
            Assert.Null(Rpf9Carver.DataStart(path));
            Assert.Empty(Rpf9Carver.ScanArchive(path));
        }
        finally { File.Delete(path); }
    }

    [Fact]
    public void Table_of_contents_past_the_end_of_file_scans_nothing()
    {
        var path = Write(Archive(0x10_0000, 0x100, 0x400));
        try
        {
            Assert.Null(Rpf9Carver.DataStart(path));
            Assert.Empty(Rpf9Carver.ScanArchive(path));
        }
        finally { File.Delete(path); }
    }

    [Fact]
    public void Truncated_header_scans_nothing()
    {
        var data = new byte[40];
        Rpf9Header.Magic.CopyTo(data);
        WithFile(data, path =>
        {
            Assert.Null(Rpf9Carver.DataStart(path));
            Assert.Empty(Rpf9Carver.ScanArchive(path));
            return 0;
        });
    }

    [Fact]
    public void Stream_cut_by_the_end_of_file_is_not_indexed()
    {
        var full = Archive(TocEnd, 0x100, 0x400);
        int cut = 0x400 + Zlib(2).Length / 2;
        var entries = WithFile(full[..cut], path => Rpf9Carver.ScanArchive(path));
        Assert.Empty(entries);
    }

    [Fact]
    public void Archive_whose_data_is_entirely_encrypted_yields_no_entries()
    {
        var file = new byte[0x40000];
        ulong state = 0x9E3779B97F4A7C15;
        for (int i = 0; i < file.Length; i++)
        {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            file[i] = (byte)state;
        }
        Rpf9Header.Magic.CopyTo(file);
        BinaryPrimitives.WriteUInt32LittleEndian(file.AsSpan(0x04), TocEnd);
        var entries = WithFile(file, path => Rpf9Carver.ScanArchive(path));
        Assert.Empty(entries);
    }
}
