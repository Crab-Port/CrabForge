/* RAGEFORGE - Scene Batcher Tests */

using System.Numerics;
using RageForge.Core.Model;
using RageForge.Core.World;

namespace RageForge.Core.Tests;

public class SceneBatcherTests
{
    private static DecodedMesh Quad(float size) => new()
    {
        Positions = [new Vec3(0, 0, 0), new Vec3(size, 0, 0), new Vec3(size, size, 0), new Vec3(0, size, 0)],
        Indices = [0, 1, 2, 0, 2, 3],
    };

    private static Scene SceneOf(params (SceneModel Model, Vector3[] Positions)[] parts)
    {
        var models = parts.Select(p => p.Model).ToList();
        var instances = new List<SceneInstance>();
        for (int m = 0; m < parts.Length; m++)
            foreach (var pos in parts[m].Positions)
                instances.Add(new SceneInstance(m, instances.Count, Matrix4x4.CreateTranslation(pos)));
        return new Scene { Models = models, Instances = instances, MissingModels = 0 };
    }

    [Theory]
    [InlineData(1, 1_000_000L, false)]
    [InlineData(50, 200L, false)]
    [InlineData(2, 60_000L, true)]
    [InlineData(10, 10_000L, true)]
    public void Instances_only_costly_duplicates(int count, long vertices, bool expected) =>
        Assert.Equal(expected, SceneBatcher.IsInstanced(count, vertices));

    [Fact]
    public void Bakes_meshes_of_one_cell_and_material_into_one_batch()
    {
        var model = new SceneModel(1, "quad", [Quad(10), Quad(10)], new Vector3(5, 5, 0), 8f);
        var scene = SceneOf((model, [new Vector3(0, 0, 0), new Vector3(20, 0, 0)]));

        var batches = SceneBatcher.Build(scene);

        var batch = Assert.Single(batches);
        Assert.Equal(16 * SceneBatcher.Stride, batch.Vertices.Length);
        Assert.Equal(8, batch.Triangles);
        Assert.Equal(20f, batch.Vertices[8 * SceneBatcher.Stride]);
    }

    [Fact]
    public void Merges_parts_of_an_instanced_model_by_material()
    {
        var model = new SceneModel(1, "quad", [Quad(1), Quad(2), Quad(3)], Vector3.Zero, 2f);
        var scene = SceneOf((model, [Vector3.Zero]));

        var merged = SceneBatcher.MergeModels(scene, [(0, 0)]);

        var batch = Assert.Single(merged[(0, 0)]);
        Assert.Equal(6, batch.Triangles);
    }
}
