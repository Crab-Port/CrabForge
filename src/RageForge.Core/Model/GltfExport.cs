/* RAGEFORGE - glTF Export */

using System.Buffers.Binary;
using System.Numerics;
using System.Text;
using System.Text.Json;

namespace RageForge.Core.Model;

public static class GltfExport
{
    public static void WriteGlb(IReadOnlyList<DecodedMesh> meshes, string path) =>
        WriteScene([meshes], [(0, Matrix4x4.Identity)], path);

    public static void WriteScene(IReadOnlyList<IReadOnlyList<DecodedMesh>> models, IReadOnlyList<(int Model, Matrix4x4 Transform)> instances, string path)
    {
        var bin = new MemoryStream();
        var gltfMeshes = new List<object>();
        var meshOfModel = new int?[models.Count];
        var bufferViews = new List<object>();
        var accessors = new List<object>();
        var images = new List<object>();
        var textures = new List<object>();
        var materials = new List<object>();
        var materialByHash = new Dictionary<ulong, int>();

        int AddView(byte[] data, int? target)
        {
            while (bin.Length % 4 != 0) bin.WriteByte(0);
            int offset = (int)bin.Length;
            bin.Write(data, 0, data.Length);
            var view = new Dictionary<string, object> { ["buffer"] = 0, ["byteOffset"] = offset, ["byteLength"] = data.Length };
            if (target is { } t) view["target"] = t;
            bufferViews.Add(view);
            return bufferViews.Count - 1;
        }

        for (int mi = 0; mi < models.Count; mi++)
        {
            var primitives = new List<object>();
            foreach (var mesh in models[mi])
            {
                int n = mesh.Positions.Count;
                if (n == 0 || mesh.Indices.Count == 0) continue;

                var pos = new byte[n * 12];
                float[] min = [float.MaxValue, float.MaxValue, float.MaxValue];
                float[] max = [float.MinValue, float.MinValue, float.MinValue];
                for (int i = 0; i < n; i++)
                {
                    var p = mesh.Positions[i];
                    float x = p.X, y = p.Z, z = -p.Y;
                    WriteF(pos, i * 12, x); WriteF(pos, i * 12 + 4, y); WriteF(pos, i * 12 + 8, z);
                    min[0] = MathF.Min(min[0], x); min[1] = MathF.Min(min[1], y); min[2] = MathF.Min(min[2], z);
                    max[0] = MathF.Max(max[0], x); max[1] = MathF.Max(max[1], y); max[2] = MathF.Max(max[2], z);
                }
                int posView = AddView(pos, 34962);
                int posAcc = accessors.Count;
                accessors.Add(new Dictionary<string, object>
                {
                    ["bufferView"] = posView, ["componentType"] = 5126, ["count"] = n, ["type"] = "VEC3",
                    ["min"] = new[] { min[0], min[1], min[2] }, ["max"] = new[] { max[0], max[1], max[2] },
                });

                var attributes = new Dictionary<string, object> { ["POSITION"] = posAcc };

                if (mesh.Normals is { } normals && normals.Count == n)
                {
                    var nb = new byte[n * 12];
                    for (int i = 0; i < n; i++)
                    {
                        var nv = normals[i];
                        WriteF(nb, i * 12, nv.X); WriteF(nb, i * 12 + 4, nv.Z); WriteF(nb, i * 12 + 8, -nv.Y);
                    }
                    int nView = AddView(nb, 34962);
                    attributes["NORMAL"] = accessors.Count;
                    accessors.Add(new Dictionary<string, object> { ["bufferView"] = nView, ["componentType"] = 5126, ["count"] = n, ["type"] = "VEC3" });
                }

                if (mesh.Uvs.Count > 0 && mesh.Uvs[0].Uv.Count == n)
                {
                    var uv = mesh.Uvs[0].Uv;
                    var ub = new byte[n * 8];
                    for (int i = 0; i < n; i++) { WriteF(ub, i * 8, uv[i].U); WriteF(ub, i * 8 + 4, uv[i].V); }
                    int uView = AddView(ub, 34962);
                    attributes["TEXCOORD_0"] = accessors.Count;
                    accessors.Add(new Dictionary<string, object> { ["bufferView"] = uView, ["componentType"] = 5126, ["count"] = n, ["type"] = "VEC2" });
                }

                var ib = new byte[mesh.Indices.Count * 4];
                for (int i = 0; i < mesh.Indices.Count; i++)
                    BinaryPrimitives.WriteUInt32LittleEndian(ib.AsSpan(i * 4), mesh.Indices[i]);
                int iView = AddView(ib, 34963);
                int iAcc = accessors.Count;
                accessors.Add(new Dictionary<string, object> { ["bufferView"] = iView, ["componentType"] = 5125, ["count"] = mesh.Indices.Count, ["type"] = "SCALAR" });

                var prim = new Dictionary<string, object> { ["attributes"] = attributes, ["indices"] = iAcc, ["mode"] = 4 };
                if (mesh.Texture is { } tex && mesh.TextureHash is { } th && attributes.ContainsKey("TEXCOORD_0"))
                {
                    if (!materialByHash.TryGetValue(th, out int matIdx))
                    {
                        using var png = new MemoryStream();
                        RageForge.Core.Imaging.Png.Write(png, tex.Rgba, tex.Width, tex.Height);
                        int imgView = AddView(png.ToArray(), null);
                        images.Add(new Dictionary<string, object> { ["bufferView"] = imgView, ["mimeType"] = "image/png" });
                        textures.Add(new Dictionary<string, object> { ["source"] = images.Count - 1, ["sampler"] = 0 });
                        var material = new Dictionary<string, object>
                        {
                            ["name"] = th.ToString("x16"),
                            ["doubleSided"] = true,
                            ["pbrMetallicRoughness"] = new Dictionary<string, object>
                            {
                                ["baseColorTexture"] = new Dictionary<string, object> { ["index"] = textures.Count - 1 },
                                ["metallicFactor"] = 0,
                                ["roughnessFactor"] = 1,
                            },
                        };
                        if (mesh.TextureCutout)
                        {
                            material["alphaMode"] = "MASK";
                            material["alphaCutoff"] = 0.5;
                        }
                        materials.Add(material);
                        matIdx = materials.Count - 1;
                        materialByHash[th] = matIdx;
                    }
                    prim["material"] = matIdx;
                }
                primitives.Add(prim);
            }
            if (primitives.Count == 0) continue;
            meshOfModel[mi] = gltfMeshes.Count;
            gltfMeshes.Add(new Dictionary<string, object> { ["primitives"] = primitives });
        }

        var toYUp = new Matrix4x4(1, 0, 0, 0, 0, 0, -1, 0, 0, 1, 0, 0, 0, 0, 0, 1);
        var fromYUp = Matrix4x4.Transpose(toYUp);
        var nodes = new List<object>();
        foreach (var (model, transform) in instances)
        {
            if (model < 0 || model >= models.Count || meshOfModel[model] is not { } meshIndex) continue;
            var node = new Dictionary<string, object> { ["mesh"] = meshIndex };
            if (!transform.IsIdentity)
            {
                var m = fromYUp * transform * toYUp;
                node["matrix"] = new[] { m.M11, m.M12, m.M13, m.M14, m.M21, m.M22, m.M23, m.M24, m.M31, m.M32, m.M33, m.M34, m.M41, m.M42, m.M43, m.M44 };
            }
            nodes.Add(node);
        }

        var gltf = new Dictionary<string, object>
        {
            ["asset"] = new Dictionary<string, object> { ["version"] = "2.0", ["generator"] = "RageForge" },
            ["scene"] = 0,
            ["scenes"] = new[] { new Dictionary<string, object> { ["nodes"] = Enumerable.Range(0, nodes.Count).ToArray() } },
            ["nodes"] = nodes,
            ["meshes"] = gltfMeshes,
            ["accessors"] = accessors,
            ["bufferViews"] = bufferViews,
            ["buffers"] = new[] { new Dictionary<string, object> { ["byteLength"] = (int)bin.Length } },
        };
        if (materials.Count > 0)
        {
            gltf["images"] = images;
            gltf["textures"] = textures;
            gltf["materials"] = materials;
            gltf["samplers"] = new[] { new Dictionary<string, object> { ["wrapS"] = 10497, ["wrapT"] = 10497 } };
        }

        if (nodes.Count == 0 || gltfMeshes.Count == 0)
            throw new InvalidDataException("Nothing to export: no mesh has geometry.");
        if (bin.Length > int.MaxValue)
            throw new InvalidDataException("Scene is larger than the 2 GB glTF binary limit; export a smaller area.");
        var json = JsonSerializer.SerializeToUtf8Bytes(gltf);
        WriteGlbContainer(path, json, bin.ToArray());
    }

    private static void WriteF(byte[] b, int o, float v) =>
        BinaryPrimitives.WriteUInt32LittleEndian(b.AsSpan(o), BitConverter.SingleToUInt32Bits(v));

    private static void WriteGlbContainer(string path, byte[] json, byte[] bin)
    {
        int jsonPad = (4 - json.Length % 4) % 4;
        int binPad = (4 - bin.Length % 4) % 4;
        int total = 12 + 8 + json.Length + jsonPad + 8 + bin.Length + binPad;

        using var fs = File.Create(path);
        Span<byte> h = stackalloc byte[12];
        BinaryPrimitives.WriteUInt32LittleEndian(h, 0x46546C67);
        BinaryPrimitives.WriteUInt32LittleEndian(h[4..], 2);
        BinaryPrimitives.WriteUInt32LittleEndian(h[8..], (uint)total);
        fs.Write(h);

        Span<byte> c = stackalloc byte[8];
        BinaryPrimitives.WriteUInt32LittleEndian(c, (uint)(json.Length + jsonPad));
        BinaryPrimitives.WriteUInt32LittleEndian(c[4..], 0x4E4F534A);
        fs.Write(c);
        fs.Write(json);
        for (int i = 0; i < jsonPad; i++) fs.WriteByte(0x20);

        BinaryPrimitives.WriteUInt32LittleEndian(c, (uint)(bin.Length + binPad));
        BinaryPrimitives.WriteUInt32LittleEndian(c[4..], 0x004E4942);
        fs.Write(c);
        fs.Write(bin);
        for (int i = 0; i < binPad; i++) fs.WriteByte(0);
    }
}
