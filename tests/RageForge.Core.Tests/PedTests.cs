/* RAGEFORGE - Ped Tests */

using System.Buffers.Binary;
using RageForge.Core.Carve;
using RageForge.Core.Index;
using RageForge.Core.Peds;

namespace RageForge.Core.Tests;

public class PedTests
{
    private const ulong Sys = 0x5000_0000UL;
    private static readonly uint TestHead = Hashing.Joaat.Hash("cs_testman_head_mr1_lat_000_m_full");
    private const ulong TestAlbedo = 0x1111_2222_3333_4444;
    private const ulong TestNormal = 0x5555_6666_7777_8888;

    private static readonly uint[] DirectoryOrder =
        [0x105, 0x2bd0_ee02, 0x106, FacePresets.PresetTable, 0xa9d5_7751, 0x67e5_4cb2, FacePresets.HashPool, 0x37e5_2277, 0x8dcb_4cf5, 0x3d78_0b74, 0x14, 0x100, FacePresets.TagTable];

    private static void Put32(byte[] b, int o, uint v) => BinaryPrimitives.WriteUInt32LittleEndian(b.AsSpan(o), v);
    private static void Put64(byte[] b, int o, ulong v) => BinaryPrimitives.WriteUInt64LittleEndian(b.AsSpan(o), v);
    private static ulong Ref(int wordIndex, int type) => ((ulong)wordIndex << 22) | (uint)type;

    private static byte[] PresetResource()
    {
        var sys = new byte[0x800];
        const int records = 0x60, pool = 0x200, tags = 0x300, dir = 0x400, presets = 0x500;
        var layout = new Dictionary<uint, (int Off, int Len)>
        {
            [0x37e5_2277] = (records, 2 * 0xb8),
            [FacePresets.HashPool] = (pool, 0x10),
            [FacePresets.TagTable] = (tags, 3 * 0x18),
            [FacePresets.PresetTable] = (presets, 0x58),
        };
        Put64(sys, 0x38, Sys | dir);
        for (int k = 0; k < DirectoryOrder.Length; k++)
        {
            var (off, len) = layout.TryGetValue(DirectoryOrder[k], out var l) ? l : (0x700, 0);
            Put32(sys, dir + 16 * k, DirectoryOrder[k]);
            Put32(sys, dir + 16 * k + 4, (uint)len);
            Put64(sys, dir + 16 * k + 8, Sys | (uint)off);
        }

        Put32(sys, records + 0xb8, 0x0bad_f00d);
        Put64(sys, records + 0xb8 + 0x10, TestAlbedo);
        Put64(sys, records + 0xb8 + 0x18, TestNormal);

        Put32(sys, pool, 0x0a0b_0c0d);
        Put32(sys, pool + 4, TestHead);

        Put32(sys, tags, 0x0102_0304);
        Put64(sys, tags + 8, 0x1_0000_0001);
        Put64(sys, tags + 16, Ref(0, 7));
        Put32(sys, tags + 0x18, FacePresets.DrawableTag);
        Put64(sys, tags + 0x18 + 8, 0x1_0000_0001);
        Put64(sys, tags + 0x18 + 16, Ref(1, 7));
        Put32(sys, tags + 0x30, 0x0506_0708);
        Put64(sys, tags + 0x30 + 16, Ref(0, 7));

        Put64(sys, presets, 0x0123_4567_89ab_cdef);
        Put64(sys, presets + 8, 0x1_0000_0001);
        Put64(sys, presets + 0x10, Ref(0xb8 / 4, 8));
        Put64(sys, presets + 0x18, 0x0909_0909);
        Put64(sys, presets + 0x20, 0xff_ffff);
        Put64(sys, presets + 0x28, 1);
        Put64(sys, presets + 0x30, Ref(0, 13));
        Put32(sys, presets + 0x38, 0x0003_0003);
        return sys;
    }

    [Fact]
    public void Face_preset_links_head_drawable_to_albedo_and_normal()
    {
        var links = FacePresets.Parse(PresetResource());
        var (drawable, textures) = Assert.Single(links);
        Assert.Equal(TestHead, drawable);
        Assert.Equal(TestHead, Hashing.Joaat.Hash("cs_testman_head_mr1_lat_000_m_full"));
        Assert.Equal(TestAlbedo, textures.Albedo);
        Assert.Equal(TestNormal, textures.Normal);
    }

    [Fact]
    public void Face_preset_ignores_resources_without_directory() =>
        Assert.Empty(FacePresets.Parse(new byte[0x100]));

    [Theory]
    [InlineData("cs_testman_head_mr1_lat_000_m_full", "cs_testman", "head", "mr1")]
    [InlineData("cs_test_woman_head_fr1_cau_000_m_full", "cs_test_woman", "head", "fr1")]
    [InlineData("player_sample000_00_jacketdenim_fr1_000_loose_o_hl_mid_full", "player_sample000_00", "jacketdenim", "fr1")]
    [InlineData("u_f_o_testfem_tanktopcasual_fr1_000_slim_ft_full", "u_f_o_testfem", "tanktopcasual", "fr1")]
    public void Splits_piece_names(string name, string owner, string type, string body)
    {
        var s = PedLibrary.Split(name);
        Assert.NotNull(s);
        Assert.Equal((owner, type, body), (s!.Value.Owner, s.Value.Type, s.Value.Body));
    }

    [Theory]
    [InlineData("cs_testman_head_mr1_lat_000_m_full", "mr1", "lat")]
    [InlineData("head_fr1_afr_015_o_full", "fr1", "afr")]
    [InlineData("hc_cs_testguy_head_mr1_cau_000_m", "mr1", "cau")]
    public void Reads_head_body_and_ethnicity(string name, string body, string ethnicity) =>
        Assert.Equal((body, ethnicity), FacePresets.HeadKey(name));

    private static IndexEntry Dr(string name, ulong size) => new()
    {
        Archive = "packs.rpf",
        Offset = (ulong)name.GetHashCode() & 0xffff_fff0,
        Size = size,
        Kind = ResourceKind.RageObj,
        Sub = string.Empty,
        Name = name,
        Tag = "dr",
        Category = AssetCategory.Characters,
        Streams = [],
    };

    [Fact]
    public void Assembles_cutscene_character_from_largest_pieces_and_base_skin()
    {
        IndexEntry[] index =
        [
            Dr("cs_testman_head_mr1_lat_000_m_full", 52_000),
            Dr("cs_testman_head_mr1_lat_000_m_full", 1_050_000),
            Dr("cs_testman_head_mr1_lat_000_m_eyes_full", 40_000),
            Dr("cs_testman_pantsjeans_mr1_000_slim_mw_long_full", 547_000),
            Dr("cs_testman_shirtcasual_mr1_000_regular_h_oc_tu_short_full", 468_000),
            Dr("cs_testman_hairpompadour_mr1_000_straight_l04_f03_sb_p_full", 1_950),
            Dr("hand_mr1_000_nude_cull", 856_000),
            Dr("feet_mr1_000_nude_cull", 397_000),
            Dr("hc_testhc_head_mr1_afr_000_m", 855_000),
            Dr("legacypedworld_mr1_001_fullbody_ws00_full", 200_000),
            Dr("crm_critter_sample_m_00_body_00", 547_000),
            Dr("crm_critter_sample_m_00_body_03_corpse_roadkill", 520_000),
            Dr("crm_critter_sample_m_00_eye_00", 8_000),
        ];
        var peds = PedLibrary.Build(index);
        Assert.Equal(["cs_testman", "legacypedworld_mr1_001", "crm_critter_sample_m_00"], peds.Select(p => p.Name));

        var testman = peds[0];
        Assert.Equal("mr1", testman.Body);
        Assert.Equal(1_050_000UL, testman.Head!.Entry.Size);
        Assert.DoesNotContain(testman.Pieces, p => p.Name.Contains("hair"));
        Assert.Equal(PedSlot.Eyes, testman.Pieces.Single(p => p.Name.EndsWith("_eyes_full")).Slot);
        Assert.Equal(PedSlot.Skin, testman.Pieces.Single(p => p.Name == "hand_mr1_000_nude_cull").Slot);
        Assert.Equal(PedSlot.Skin, testman.Pieces.Single(p => p.Name == "feet_mr1_000_nude_cull").Slot);
        Assert.Equal(6, testman.Pieces.Count);

        Assert.Equal(["crm_critter_sample_m_00_body_00", "crm_critter_sample_m_00_eye_00"], peds[2].Pieces.Select(p => p.Name));
    }
}
