/* RAGEFORGE - Scene Export */

using System.Collections.Concurrent;
using System.Numerics;
using RageForge.Core.Carve;
using RageForge.Core.Index;
using RageForge.Core.Model;

namespace RageForge.Core.World;

public static class SceneExport
{
    public static (List<IReadOnlyList<DecodedMesh>> Models, List<(int Model, Matrix4x4 Transform)> Instances, int Missing) Collect(
        IReadOnlyList<MapEntity> entities,
        IReadOnlyDictionary<uint, ModelRef> models,
        string gameRoot,
        TextureCatalog? catalog,
        CancellationToken ct = default)
    {
        entities = entities.Where(Scene.IsFinite).ToList();
        var archetypes = entities.Select(e => e.Archetype).Distinct().ToArray();
        var loaded = new ConcurrentDictionary<uint, List<DecodedMesh>>();
        int missing = archetypes.Count(h => !models.ContainsKey(h));
        var bySource = archetypes.Where(models.ContainsKey).GroupBy(h => models[h].Entry, ReferenceEqualityComparer.Instance).ToArray();
        Parallel.ForEach(bySource, new ParallelOptions { CancellationToken = ct, MaxDegreeOfParallelism = Math.Max(2, Environment.ProcessorCount / 2) }, group =>
        {
            try
            {
                var entry = models[group.First()].Entry;
                var r = RageResource.Load(Path.Combine(gameRoot, entry.Archive), entry.ToCarved(), withGfx: true);
                foreach (var hash in group)
                {
                    var meshes = Drawable.ExtractMeshes(r, catalog, models[hash].Drawable);
                    if (meshes.Count > 0) loaded[hash] = meshes;
                    else Interlocked.Increment(ref missing);
                }
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException)
            {
                Interlocked.Add(ref missing, group.Count());
            }
        });

        var list = new List<IReadOnlyList<DecodedMesh>>();
        var indexOf = new Dictionary<uint, int>();
        foreach (var (hash, meshes) in loaded.OrderBy(kv => kv.Key))
        {
            indexOf[hash] = list.Count;
            list.Add(meshes);
        }
        var instances = new List<(int, Matrix4x4)>(entities.Count);
        foreach (var e in entities)
            if (indexOf.TryGetValue(e.Archetype, out int m))
                instances.Add((m, Scene.EntityTransform(e)));
        return (list, instances, missing);
    }
}
