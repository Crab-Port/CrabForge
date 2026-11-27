/* RAGEFORGE - RDNA2 Disassembler Tests */

using System.Buffers.Binary;
using RageForge.Core.Audio;
using RageForge.Core.Index;
using RageForge.Core.Carve;
using RageForge.Core.Shaders;

namespace RageForge.Core.Tests;

public class Rdna2DisassemblerTests
{
    private static byte[] Words(params uint[] w)
    {
        var b = new byte[w.Length * 4];
        for (int i = 0; i < w.Length; i++) BinaryPrimitives.WriteUInt32LittleEndian(b.AsSpan(i * 4), w[i]);
        return b;
    }

    [Theory]
    [InlineData(new uint[] { 0xbe8b0309 }, "s_mov_b32", "s11, s9")]
    [InlineData(new uint[] { 0xf4100604, 0xfa000f80 }, "s_load_dwordx16", "s[24:39], s[8:9], 0xf80")]
    [InlineData(new uint[] { 0xbf8cc07f }, "s_waitcnt", "lgkmcnt(0)")]
    [InlineData(new uint[] { 0xf0001f08, 0x400e0c01 }, "image_load", "v[12:15], v1, s[56:63] dmask:0xf dim:2D")]
    [InlineData(new uint[] { 0x8060c160 }, "s_add_u32", "s96, s96, -1")]
    [InlineData(new uint[] { 0x26100460 }, "v_min_u32", "v8, s96, v2")]
    [InlineData(new uint[] { 0xd5480002, 0x02410101 }, "v_bfe_u32", "v2, v1, 0, 16")]
    [InlineData(new uint[] { 0xd7000028, 0x00006880 }, "v_lshrrev_b64", "v40, 0, s52")]
    [InlineData(new uint[] { 0xf8001811, 0x80808007 }, "exp", "mrt1 v7, off, off, off done vm")]
    public void Decodes_real_encodings(uint[] words, string mnemonic, string operands)
    {
        var insn = Assert.Single(Rdna2Disassembler.Decode(Words(words)));
        Assert.Equal(mnemonic, insn.Mnemonic);
        Assert.Equal(operands, insn.Operands);
        Assert.Equal(words.Length, insn.Words.Length);
    }

    [Fact]
    public void Literal_extends_instruction_length()
    {
        var code = Words(0x7e0002ff, 0x3f800000, 0xbf810000);
        var insns = Rdna2Disassembler.Decode(code);
        Assert.Equal(2, insns.Count);
        Assert.Equal("v_mov_b32", insns[0].Mnemonic);
        Assert.Equal("v0, 0x3f800000", insns[0].Operands);
        Assert.Equal("s_endpgm", insns[1].Mnemonic);
    }

    [Fact]
    public void Classifies_pixel_shader_from_mrt_export()
    {
        var (stage, count) = Rdna2Disassembler.Classify(Words(0xf8001811, 0x80808007, 0xbf810000));
        Assert.Equal(ShaderStage.Pixel, stage);
        Assert.Equal(2, count);
    }

    [Fact]
    public void Shader_cache_magic_is_classified()
    {
        Assert.Equal(ResourceKind.Shader, Classify.Of("PS\0\t0000000000000000"u8).Kind);
        Assert.Equal(AssetCategory.Shaders, Categorizer.Of(ResourceKind.Shader, null, null, null));
    }
}
