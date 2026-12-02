/* RAGEFORGE - BCPack BC7 */
/* Portions derived from bcpack-rs, SPDX-License-Identifier: MIT OR Apache-2.0 */

using System.Buffers.Binary;
using System.Text.Json;

namespace RageForge.Core.Ttpf;

/// <summary>
/// Block rebuild for BCPack BC7. The entropy layer is shared with <see cref="BcPack"/>;
/// this type turns its 16 lane streams into 16-byte BC7 blocks.
/// Ported from the MIT/Apache-2.0 clean-room decoder by Ahmet Dedeler
/// (https://github.com/Ahmet-Dedeler/bcpack-rs). The constant control and
/// dictionary tables live in the embedded Bc7.json resource.
/// </summary>
internal static class BcPackBc7
{
    public static ReadOnlySpan<byte> AlphabetBits => [3, 3, 7, 7, 7, 7, 7, 6, 6, 4, 5, 7, 7, 7, 7, 4];

    private static readonly byte[] Subsets = [3, 2, 3, 2, 1, 1, 1, 2];

    private static readonly byte[][] ChannelBits =
    [
        [4, 4, 4, 0],
        [6, 6, 6, 0],
        [5, 5, 5, 0],
        [7, 7, 7, 0],
        [5, 5, 5, 6],
        [7, 7, 7, 8],
        [7, 7, 7, 7],
        [5, 5, 5, 5],
    ];

    private static readonly byte[][] IndexBits =
    [
        [3, 0],
        [3, 0],
        [2, 0],
        [2, 0],
        [3, 2],
        [2, 2],
        [4, 0],
        [2, 0],
    ];

    private static readonly byte[] PartitionBits = [4, 6, 6, 6, 0, 0, 0, 6];

    private static readonly byte[] Anchor2 =
    [
        15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15,
        15, 2, 8, 2, 2, 8, 8, 15, 2, 8, 2, 2, 8, 8, 2, 2,
        15, 15, 6, 8, 2, 8, 15, 15, 2, 8, 2, 2, 2, 15, 15, 6,
        6, 2, 6, 8, 15, 15, 2, 2, 15, 15, 15, 15, 15, 2, 2, 15,
    ];

    private static readonly byte[] Anchor3A =
    [
        3, 3, 15, 15, 8, 3, 15, 15, 8, 8, 6, 6, 6, 5, 3, 3,
        3, 3, 8, 15, 3, 3, 6, 10, 5, 8, 8, 6, 8, 5, 15, 15,
        8, 15, 3, 5, 6, 10, 8, 15, 15, 3, 15, 5, 15, 15, 15, 15,
        3, 15, 5, 5, 5, 8, 5, 10, 5, 10, 8, 13, 15, 12, 3, 3,
    ];

    private static readonly byte[] Anchor3B =
    [
        15, 8, 8, 3, 15, 15, 3, 8, 15, 15, 15, 15, 15, 15, 15, 8,
        15, 8, 15, 3, 15, 8, 15, 8, 3, 15, 6, 10, 15, 15, 10, 8,
        15, 3, 15, 10, 10, 8, 9, 10, 6, 15, 8, 15, 3, 6, 6, 8,
        15, 3, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 3, 15, 15, 8,
    ];

    private static readonly int[][] IndexLanes = [[11, 12, 13, 14], [6, 7, 8, 10]];

    private static readonly Lazy<Tables> Table = new(Load);

    internal static int ControlCount => Table.Value.Controls.Count(c => c is not null);

    internal static int DictionaryCount => Table.Value.HasDictionary.Count(x => x);

    private readonly record struct Control(byte Mode, byte Partition, byte Rotation, byte IndexSelection)
    {
        public int SubsetCount => Subsets[Mode];

        public bool HasPbits => Mode is 0 or 1 or 3 or 6 or 7;

        public uint Precision()
        {
            uint p = ChannelBits[Mode][0]
                | (uint)ChannelBits[Mode][1] << 8
                | (uint)ChannelBits[Mode][2] << 16
                | (uint)ChannelBits[Mode][3] << 24;
            if (Rotation != 0)
            {
                int a = (int)(p >> 24) & 0xFF;
                int b = (int)(p >> (8 * (Rotation - 1))) & 0xFF;
                p = (p & ~(0xFFu << 24) & ~(0xFFu << (8 * (Rotation - 1))))
                    | (uint)b << 24 | (uint)a << (8 * (Rotation - 1));
            }
            else if (HasPbits)
            {
                p += 1;
            }
            return p;
        }

        public int IndexBitCount(int set) => IndexBits[Mode][set];

        public ushort Anchors()
        {
            int part = Partition & 63;
            return SubsetCount switch
            {
                2 => (ushort)(1 | 1 << Anchor2[part]),
                3 => (ushort)(1 | 1 << Anchor3A[part] | 1 << Anchor3B[part]),
                _ => 1,
            };
        }
    }

    private readonly struct State
    {
        public readonly byte Subsets;
        public readonly byte[] Ep;
        public readonly byte[] Ix;

        public State(byte subsets, byte[] ep, byte[] ix)
        {
            Subsets = subsets;
            Ep = ep;
            Ix = ix;
        }

        public static State Empty { get; } = new(0, new byte[24], new byte[32]);
    }

    private readonly record struct Source(byte Kind, int Index)
    {
        public const byte Zero = 0;
        public const byte Block = 1;
        public const byte Dictionary = 2;
    }

    private sealed class Tables
    {
        public required Control?[] Controls { get; init; }
        public required State[] Dictionary { get; init; }
        public required bool[] HasDictionary { get; init; }
    }

    public static byte[] Assemble(ushort[][] lanes, int target)
    {
        int blocks = target / 2;
        var output = new byte[blocks * 16];
        var history = new State[256];
        Array.Fill(history, State.Empty);
        var tables = Table.Value;
        var controls = tables.Controls;
        var dictionary = tables.Dictionary;
        var hasDictionary = tables.HasDictionary;
        var lane0 = lanes[0];
        var lane1 = lanes[1];
        var lane15 = lanes[15];

        for (int i = 0; i < blocks; i++)
        {
            byte d = Interleave(lane0[2 * i], lane0[2 * i + 1]);
            byte x = Interleave(lane1[2 * i], lane1[2 * i + 1]);
            var (endpointRef, indexRef) = References(d, x);
            int code = ((lane15[2 * i + 1] & 15) << 5) | (lane15[2 * i] & 31);
            if (code >= 512 || controls[code] is not { } control)
            {
                history[i & 255] = State.Empty;
                continue;
            }

            var endpointSource = SourceOf(i, endpointRef);
            var indexSource = SourceOf(i, indexRef);
            var endpointState = Resolve(endpointSource, history, dictionary, hasDictionary);
            var indexState = Resolve(indexSource, history, dictionary, hasDictionary);
            var state = Apply(control, lanes, i, endpointState, indexState);
            Pack(control, state, output.AsSpan(i * 16, 16));
            history[i & 255] = state;
        }
        return output;
    }

    private static State Resolve(Source source, State[] history, State[] dictionary, bool[] hasDictionary) =>
        source.Kind switch
        {
            Source.Block => history[source.Index & 255],
            Source.Dictionary => hasDictionary[source.Index] ? dictionary[source.Index] : State.Empty,
            _ => State.Empty,
        };

    private static Source SourceOf(int block, int reference) =>
        reference == 0 ? new Source(Source.Zero, 0)
        : reference <= block ? new Source(Source.Block, block - reference)
        : new Source(Source.Dictionary, reference - block - 1);

    private static State Apply(Control control, ushort[][] lanes, int block, State endpointReference, State indexReference)
    {
        int subsets = control.SubsetCount;
        uint precision = control.Precision();
        var state = new State((byte)subsets, new byte[24], new byte[32]);

        for (int channel = 0; channel < 4; channel++)
        {
            int p = (int)(precision >> (8 * channel)) & 0xFF;
            if (p == 0) continue;
            for (int row = 0; row < subsets; row++)
            {
                int from = row < endpointReference.Subsets ? row : 0;
                int? lane = EndpointLane(subsets, row, channel);
                for (int e = 0; e < 2; e++)
                {
                    int column = 2 * channel + e;
                    int residual = lane is { } l ? Residual(lanes[l][2 * block + e], p) : 0;
                    int basis = endpointReference.Ep[from * 8 + column] >> (8 - p);
                    int mask = 0xFF >> (8 - p);
                    state.Ep[row * 8 + column] = (byte)(((basis + residual) & mask) << (8 - p));
                }
            }
        }

        ApplyIndexSet(ref state, 0, control.IndexBitCount(0), lanes, block, indexReference);
        ApplyIndexSet(ref state, 1, control.IndexBitCount(1), lanes, block, indexReference);
        return state;
    }

    private static void ApplyIndexSet(ref State state, int set, int bits, ushort[][] lanes, int block, State reference)
    {
        if (bits == 0) return;
        var rows = IndexLanes[set];
        for (int row = 0; row < 4; row++)
        {
            for (int half = 0; half < 2; half++)
            {
                var (left, right) = IndexPair(lanes[rows[row]][2 * block + half], row);
                for (int h = 0; h < 2; h++)
                {
                    int code = h == 0 ? left : right;
                    int p = 4 * row + 2 * half + h;
                    int residual = Residual(code, bits);
                    int basis = reference.Ix[set * 16 + p] >> (4 - bits);
                    int mask = 0xF >> (4 - bits);
                    state.Ix[set * 16 + p] = (byte)(((basis + residual) & mask) << (4 - bits));
                }
            }
        }
    }

    private static void Pack(Control control, State state, Span<byte> output)
    {
        int mode = control.Mode;
        int subsets = control.SubsetCount;
        uint precision = control.Precision();
        var writer = new BitWriter();

        writer.Put(1u << mode, mode + 1);
        writer.Put(control.Partition, PartitionBits[mode]);
        if (mode is 4 or 5) writer.Put(control.Rotation, 2);
        if (mode == 4) writer.Put(control.IndexSelection, 1);

        for (int channel = 0; channel < 4; channel++)
        {
            int order = ChannelOrder(control.Rotation, channel);
            int p = (int)(precision >> (8 * order)) & 0xFF;
            if (p == 0) continue;
            int drop = order == 0 && control.HasPbits ? 1 : 0;
            for (int e = 0; e < 2 * subsets; e++)
                writer.Put((uint)(Field(state, e / 2, 2 * order + e % 2, p) >> drop), p - drop);
        }

        if (mode == 1)
        {
            for (int row = 0; row < subsets; row++)
                writer.Put((uint)(Field(state, row, 0, (int)(precision & 0xFF)) & 1), 1);
        }
        else if (control.HasPbits)
        {
            for (int e = 0; e < 2 * subsets; e++)
                writer.Put((uint)(Field(state, e / 2, e % 2, (int)(precision & 0xFF)) & 1), 1);
        }

        ushort anchors = control.Anchors();
        int first = control.IndexBitCount(0), second = control.IndexBitCount(1);
        if (mode == 4)
        {
            WriteIndices(ref writer, state, 1, second, anchors);
            WriteIndices(ref writer, state, 0, first, anchors);
        }
        else if (mode == 5)
        {
            WriteIndices(ref writer, state, 0, first, anchors);
            WriteIndices(ref writer, state, 1, second, anchors);
        }
        else
        {
            WriteIndices(ref writer, state, 0, first, anchors);
        }

        BinaryPrimitives.WriteUInt128LittleEndian(output, writer.Value);
    }

    private static void WriteIndices(ref BitWriter writer, State state, int set, int bits, ushort anchors)
    {
        if (bits == 0) return;
        for (int p = 0; p < 16; p++)
        {
            int n = bits - (anchors >> p & 1);
            writer.Put((uint)(state.Ix[set * 16 + p] >> (4 - bits)), n);
        }
    }

    private static int ChannelOrder(byte rotation, int channel)
    {
        if (rotation == 0) return channel;
        if (channel == 3) return rotation - 1;
        if (channel == rotation - 1) return 3;
        return channel;
    }

    private static int Field(State state, int row, int column, int bits) =>
        state.Ep[row * 8 + column] >> (8 - bits);

    private static int? EndpointLane(int subsets, int row, int channel) =>
        (row, channel) switch
        {
            (0, 3) or (1, 3) when subsets == 3 => null,
            (0, _) => 2 + channel,
            (1, _) => 6 + channel,
            (2, 0) => 10,
            (2, 1) when subsets == 3 => 5,
            (2, 2) when subsets == 3 => 9,
            _ => null,
        };

    private static (int Left, int Right) IndexPair(ushort symbol, int row)
    {
        var (even, odd) = Deinterleave((byte)(symbol & 0xFF));
        return row < 3 ? (odd, even) : (even, odd);
    }

    private static byte Interleave(int even, int odd)
    {
        int result = 0;
        for (int k = 0; k < 4; k++)
        {
            result |= (even >> k & 1) << (2 * k);
            result |= (odd >> k & 1) << (2 * k + 1);
        }
        return (byte)result;
    }

    private static (int Even, int Odd) Deinterleave(byte value)
    {
        int even = 0, odd = 0;
        for (int k = 0; k < 4; k++)
        {
            even |= (value >> (2 * k) & 1) << k;
            odd |= (value >> (2 * k + 1) & 1) << k;
        }
        return (even, odd);
    }

    private static (int Endpoint, int Index) References(byte delta, byte index)
    {
        int signed = (delta & 1) != 0 ? -((delta + 1) >> 1) : delta >> 1;
        return ((index + signed) & 0xFF, index);
    }

    private static int Residual(int value, int bits)
    {
        int signed = (value & 1) != 0 ? -((value + 1) >> 1) : value >> 1;
        return signed & ((1 << bits) - 1);
    }

    private static Tables Load()
    {
        using var stream = typeof(BcPackBc7).Assembly.GetManifestResourceStream("RageForge.Core.Ttpf.Bc7.json")
            ?? throw new InvalidDataException("Embedded BC7 tables are missing.");
        using var document = JsonDocument.Parse(stream);
        var root = document.RootElement;

        var controls = new Control?[512];
        foreach (var entry in root.GetProperty("control").EnumerateArray())
        {
            int e = entry[0].GetInt32();
            int o = entry[1].GetInt32();
            var control = new Control(
                (byte)entry[2].GetInt32(),
                (byte)entry[3].GetInt32(),
                (byte)entry[4].GetInt32(),
                (byte)entry[5].GetInt32());
            controls[(o << 5) | e] = control;
        }

        var dictionary = new State[255];
        var hasDictionary = new bool[255];
        Array.Fill(dictionary, State.Empty);
        int index = 0;
        foreach (var entry in root.GetProperty("dictionary").EnumerateArray())
        {
            if (entry.ValueKind != JsonValueKind.Null)
            {
                var ep = new byte[24];
                var ix = new byte[32];
                int j = 0;
                foreach (var value in entry.GetProperty("ep").EnumerateArray()) ep[j++] = (byte)value.GetInt32();
                j = 0;
                foreach (var value in entry.GetProperty("ix").EnumerateArray()) ix[j++] = (byte)value.GetInt32();
                dictionary[index] = new State((byte)entry.GetProperty("subsets").GetInt32(), ep, ix);
                hasDictionary[index] = true;
            }
            index++;
        }
        return new Tables { Controls = controls, Dictionary = dictionary, HasDictionary = hasDictionary };
    }

    private struct BitWriter
    {
        public UInt128 Value;
        public int At;

        public void Put(uint value, int bits)
        {
            if (bits > 0 && At < 128)
                Value |= (UInt128)(value & ((1u << bits) - 1)) << At;
            At += bits;
        }
    }
}
