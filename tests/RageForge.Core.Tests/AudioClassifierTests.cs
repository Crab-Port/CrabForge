/* RAGEFORGE - AWC Header Inspection & Classifier Tests */

using System.Buffers.Binary;
using RageForge.Core.Audio;

namespace RageForge.Core.Tests;

public class AudioClassifierTests
{
    private static byte[] BuildBankAwc(ushort flags, int streamCount, uint samplesPerStream, int sampleRate, params byte[] extraTags)
    {
        // Header: 16 bytes + sc*4 stream hashes + sc*(2 + extraTags.Length)*8 chunks
        int chunksPerStream = 2 + extraTags.Length; // Format(0x76) + Data(0x55) + extras
        int totalChunks = streamCount * chunksPerStream;
        int doff = 16 + streamCount * 4 + totalChunks * 8;
        int formatSize = 10;
        int totalLen = doff + streamCount * formatSize;
        var buf = new byte[totalLen];

        "ADAT"u8.CopyTo(buf);
        BinaryPrimitives.WriteUInt16LittleEndian(buf.AsSpan(6), flags);
        BinaryPrimitives.WriteInt32LittleEndian(buf.AsSpan(8), streamCount);
        BinaryPrimitives.WriteInt32LittleEndian(buf.AsSpan(12), doff);

        int hashPos = 16;
        for (int s = 0; s < streamCount; s++)
        {
            uint entry = ((uint)chunksPerStream << 29) | (uint)(s + 1);
            BinaryPrimitives.WriteUInt32LittleEndian(buf.AsSpan(hashPos), entry);
            hashPos += 4;
        }

        int chunkPos = 16 + streamCount * 4;
        int payloadPos = doff;
        for (int s = 0; s < streamCount; s++)
        {
            ulong fmtChunk = ((ulong)AwcFile.TagFormat << 56) | ((ulong)(uint)formatSize << 28) | (uint)payloadPos;
            BinaryPrimitives.WriteUInt64LittleEndian(buf.AsSpan(chunkPos), fmtChunk);
            chunkPos += 8;

            BinaryPrimitives.WriteUInt32LittleEndian(buf.AsSpan(payloadPos), samplesPerStream);
            BinaryPrimitives.WriteUInt16LittleEndian(buf.AsSpan(payloadPos + 8), (ushort)sampleRate);
            payloadPos += formatSize;

            // Data chunk points past header prefix (simulates truncated 64KB header probe)
            ulong dataChunk = ((ulong)AwcFile.TagData << 56) | (100_000UL << 28) | (uint)(totalLen + s * 4096);
            BinaryPrimitives.WriteUInt64LittleEndian(buf.AsSpan(chunkPos), dataChunk);
            chunkPos += 8;

            foreach (var extra in extraTags)
            {
                ulong extraChunk = ((ulong)extra << 56) | (16UL << 28) | (uint)doff;
                BinaryPrimitives.WriteUInt64LittleEndian(buf.AsSpan(chunkPos), extraChunk);
                chunkPos += 8;
            }
        }

        return buf;
    }

    private static byte[] BuildMultichannelAwc(int channels, uint samplesPerChannel, int sampleRate)
    {
        int chunks = 2; // StreamFormat(0x48) + Data(0x55)
        int doff = 16 + 4 + chunks * 8;
        int sfSize = 12 + channels * 16;
        var buf = new byte[doff + sfSize];

        "ADAT"u8.CopyTo(buf);
        BinaryPrimitives.WriteUInt16LittleEndian(buf.AsSpan(6), 0xFF25); // 0x04 multichannel bit set
        BinaryPrimitives.WriteInt32LittleEndian(buf.AsSpan(8), 1);
        BinaryPrimitives.WriteInt32LittleEndian(buf.AsSpan(12), doff);
        BinaryPrimitives.WriteUInt32LittleEndian(buf.AsSpan(16), (uint)chunks << 29);

        ulong sfChunk = ((ulong)AwcFile.TagStreamFormat << 56) | ((ulong)(uint)sfSize << 28) | (uint)doff;
        BinaryPrimitives.WriteUInt64LittleEndian(buf.AsSpan(20), sfChunk);
        ulong dataChunk = ((ulong)AwcFile.TagData << 56) | (500_000UL << 28) | (uint)(doff + sfSize);
        BinaryPrimitives.WriteUInt64LittleEndian(buf.AsSpan(28), dataChunk);

        BinaryPrimitives.WriteInt32LittleEndian(buf.AsSpan(doff), 1);
        BinaryPrimitives.WriteInt32LittleEndian(buf.AsSpan(doff + 4), 0x8000);
        BinaryPrimitives.WriteInt32LittleEndian(buf.AsSpan(doff + 8), channels);
        for (int c = 0; c < channels; c++)
        {
            BinaryPrimitives.WriteUInt32LittleEndian(buf.AsSpan(doff + 12 + c * 16 + 4), samplesPerChannel);
            BinaryPrimitives.WriteUInt16LittleEndian(buf.AsSpan(doff + 12 + c * 16 + 10), (ushort)sampleRate);
        }

        return buf;
    }

    [Fact]
    public void Inspects_and_classifies_music_stream()
    {
        var hdr = BuildMultichannelAwc(channels: 2, samplesPerChannel: 48_000 * 180, sampleRate: 48_000);
        var meta = AwcFile.InspectHeader(hdr, 6_000_000UL);

        Assert.NotNull(meta);
        Assert.Equal(2, meta.Value.StreamCount);
        Assert.Equal(48_000, meta.Value.SampleRate);
        Assert.True(meta.Value.Features.HasFlag(AwcFeatures.Multichannel));
        Assert.InRange(meta.Value.MaxTrackSeconds, 179f, 181f);
        Assert.Equal(AudioGroup.MusicAndStreams, AudioClassifier.Classify(meta.Value, 6_000_000UL));
    }

    [Fact]
    public void Inspects_and_classifies_multichannel_stems()
    {
        var hdr = BuildMultichannelAwc(channels: 4, samplesPerChannel: 48_000 * 120, sampleRate: 48_000);
        var meta = AwcFile.InspectHeader(hdr, 9_000_000UL);

        Assert.NotNull(meta);
        Assert.Equal(4, meta.Value.StreamCount);
        Assert.Equal(AudioGroup.MultichannelStems, AudioClassifier.Classify(meta.Value, 9_000_000UL));
    }

    [Fact]
    public void Inspects_and_classifies_granular_engine_bank()
    {
        var hdr = BuildBankAwc(0xFF21, streamCount: 18, samplesPerStream: 48_000 * 2, sampleRate: 48_000, 0x5A, 0xD9);
        var meta = AwcFile.InspectHeader(hdr, 600_000UL);

        Assert.NotNull(meta);
        Assert.True(meta.Value.Features.HasFlag(AwcFeatures.Granular));
        Assert.Equal(AudioGroup.EnginesAndGranular, AudioClassifier.Classify(meta.Value, 600_000UL));
    }

    [Fact]
    public void Inspects_and_classifies_low_rate_dialogue()
    {
        var hdr = BuildBankAwc(0xFF02, streamCount: 12, samplesPerStream: 32_000 * 3, sampleRate: 32_000, 0x5C, 0xB2);
        var meta = AwcFile.InspectHeader(hdr, 300_000UL);

        Assert.NotNull(meta);
        Assert.Equal(32_000, meta.Value.SampleRate);
        Assert.True(meta.Value.Features.HasFlag(AwcFeatures.LowSampleRate));
        Assert.True(meta.Value.Features.HasFlag(AwcFeatures.SpeechChunks));
        Assert.Equal(AudioGroup.DialogueAndVoice, AudioClassifier.Classify(meta.Value, 300_000UL));
    }

    [Theory]
    [InlineData(25, AudioGroup.LargeSfxBanks)]
    [InlineData(5, AudioGroup.SmallSfxBanks)]
    [InlineData(1, AudioGroup.SingleShortSounds)]
    public void Inspects_and_classifies_sfx_banks_by_stream_count(int streams, AudioGroup expected)
    {
        var hdr = BuildBankAwc(0xFF02, streamCount: streams, samplesPerStream: 48_000 * 1, sampleRate: 48_000);
        var meta = AwcFile.InspectHeader(hdr, 120_000UL);

        Assert.NotNull(meta);
        Assert.Equal(expected, AudioClassifier.Classify(meta.Value, 120_000UL));
    }
}
