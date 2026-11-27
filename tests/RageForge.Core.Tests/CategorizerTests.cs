/* RAGEFORGE - Categorizer Tests */

using RageForge.Core.Index;

namespace RageForge.Core.Tests;

public class CategorizerTests
{
    [Theory]
    [InlineData("van9_hi", AssetCategory.Vehicles)]
    [InlineData("coach4_mid", AssetCategory.Vehicles)]
    [InlineData("testcar1_spoiler_mu_07_mid", AssetCategory.Vehicles)]
    [InlineData("w_ar_sample_01", AssetCategory.Weapons)]
    [InlineData("a_m_y_tester_01", AssetCategory.Characters)]
    [InlineData("prop_sample_01", AssetCategory.Props)]
    [InlineData("test_ship_m_deck_int_01_detail_01a", AssetCategory.World)]
    [InlineData("test_ship_m_upper_deck_01", AssetCategory.AirSea)]
    [InlineData("test_int_floor_01_roof_01", AssetCategory.World)]
    [InlineData("xy_42c_plot1_building_01_roof_c", AssetCategory.World)]
    [InlineData("zz_07_building_01_roofhelipad", AssetCategory.World)]
    [InlineData("qa01_gas_1_test_01", AssetCategory.World)]
    [InlineData("test_door_double_closed", AssetCategory.Props)]
    [InlineData("testvar_am_door_test_01a", AssetCategory.Props)]
    [InlineData("b_test_2_slod_children_a_test_3_rooftop_access_01_lod_cln", AssetCategory.OtherModels)]
    [InlineData("testcar2_exhaust_rr_mu_04_hi", AssetCategory.Vehicles)]
    public void Classifies_model_names(string name, AssetCategory expected) =>
        Assert.Equal(expected, Categorizer.Model(name));
}
