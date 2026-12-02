/* RAGEFORGE - BCPack BC7 tests */

using RageForge.Core.Ttpf;

namespace RageForge.Core.Tests;

public class BcPackBc7Tests
{
    // Synthetic stream produced by the MIT/Apache-2.0 bcpack-rs test encoder
    // (no game data). Eight BC7 blocks.
    private const string SyntheticChunk =
        "151c1b1bdf93db1c050306080303030401011507018510bc2527b8f400799a09ba0c85e360c7e5b2538264170363c44c8ff4ffa5dd1cd2121e1d03030408dd50040301cd69a2030901040129604b0102736968cb14be2400d16795b469da9106bc3ee5880f1a1a176c0507272c2dd158ebc7b742a9e89bd707d24b2717e55e5712070a7e01b523a95eacfb56e5b0e9cb427d16cb94ad301faa1e190317180303033f070501300d9b09070587fa87da320fb4f398f2b605bee8ebe9fa665fde3a00aa1256691fd01ad0dc0703d58d03140319032b06010401061213540b050602010ace8bbf0f8138e25a2ebd9605fb9c36bdc5335b2cf877d7c0fd6890191c1e139e17036203031ca60801027b1111150d09a6e2080409b441892cdb020ab07a07502037e014ab0f61e8f81fa8d80423f4640305cb60e13a03013ed400bc6095060bd3a118421813151f8318fd14a003060306061bc715ea140106050505550e9e0220230124a0290335fabc0530f702e5e6d674d58d5c97c91691c8963916d42505d01f1f870f04034e8001791d00f6f8c01de80302210034beec593c1b138e0304884c20db011b0458d1132903540303039d01ea142702b82951402c149db26598f017b8a8e4890304446bab";

    private const string ExpectedBlocks =
        "d80b7fc15fedd7dbd95eb6d753009f8280657466b9b01e3430790080fe01feea142c402b7cf801070015803d6801a87980dc8b94105b15305972ced736ab6655b6dc47821fe8971f1bcd0e03c88e1a00f8037f3ee00ffef32d51f0532b48400114a7782bfcb0520510b6d3c2214600d25cf9692efc7a878a21136a48de071a03";

    [Fact]
    public void Decodes_a_synthetic_bc7_stream()
    {
        var chunk = Convert.FromHexString(SyntheticChunk);
        var expected = Convert.FromHexString(ExpectedBlocks);

        var blocks = BcPack.DecodeBc7(chunk, expected.Length);

        Assert.NotNull(blocks);
        Assert.Equal(expected, blocks);
    }

    [Fact]
    public void Rebuilds_a_flat_mode_six_block()
    {
        var lanes = new ushort[16][];
        for (int i = 0; i < lanes.Length; i++) lanes[i] = new ushort[2];
        lanes[15][0] = 20; // control code (E = 20, O = 0) selects mode 6

        var blocks = BcPackBc7.Assemble(lanes, 2);

        Assert.Equal(16, blocks.Length);
        Assert.Equal(0x40, blocks[0]);
        Assert.All(blocks.Skip(1), b => Assert.Equal(0, b));
    }

    [Fact]
    public void Loads_the_embedded_control_and_dictionary_tables()
    {
        Assert.Equal(285, BcPackBc7.ControlCount);
        Assert.Equal(255, BcPackBc7.DictionaryCount);
    }
}
