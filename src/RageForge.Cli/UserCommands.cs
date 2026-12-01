/* RAGEFORGE - User Commands */

using System.Numerics;
using System.Text;
using RageForge.Core.Audio;
using RageForge.Core.Carve;
using RageForge.Core.Imaging;
using RageForge.Core.Index;
using RageForge.Core.Model;
using RageForge.Core.Peds;
using RageForge.Core.Ttpf;
using RageForge.Core.Video;
using RageForge.Core.World;

static class UserCommands
{
    private const int MaxTextBytes = 64 * 1024;

    public static int? Run(string[] args)
    {
        Console.OutputEncoding = Encoding.UTF8;
        return Dispatch(args);
    }

    private static int? Dispatch(string[] args) => args switch
    {
        ["categories", var root] => Categories(root),
        ["archives", var root] => Archives(root),
        ["search", var root, var text, ..] => Search(root, text, args.Length >= 4 && int.TryParse(args[3], out var n) ? n : 50),
        ["show", var root, var name] => Show(root, name),
        ["peds", var root, ..] => Peds(root, args.Length >= 3 ? args[2] : null),
        ["export", var root, var name, var output] => Export(root, name, output),
        ["export-all", var root, var category, var output, ..] => ExportAll(root, category, output, args.Length >= 5 && int.TryParse(args[4], out var n) ? n : int.MaxValue),
        ["export-area", var root, var place, var radius, var output] when TryMetres(radius, out var metres) => ExportArea(root, place, metres, output),
        _ => null,
    };

    private static bool TryMetres(string text, out float metres) =>
        float.TryParse(text, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out metres) && metres > 0;

    public static void PrintUsage()
    {
        Console.WriteLine("CrabForge - RAGE engine archive toolkit (RPF9 / TTPF)");
        Console.WriteLine();
        Console.WriteLine("Browse (same views as the Explorer):");
        Console.WriteLine("  rageforge index <gameRoot>                       Index every archive (cached)");
        Console.WriteLine("  rageforge categories <gameRoot>                  Categories with item counts");
        Console.WriteLine("  rageforge archives <gameRoot>                    Archives with item counts");
        Console.WriteLine("  rageforge list <gameRoot> [category] [n]         List indexed files of a category");
        Console.WriteLine("  rageforge search <gameRoot> <text> [n]           Search every archive by name");
        Console.WriteLine("  rageforge show <gameRoot> <name>                 Preview: model, textures, audio, video, place, text or hex");
        Console.WriteLine("  rageforge peds <gameRoot> [filter]               Characters and animals (same list as Peds)");
        Console.WriteLine();
        Console.WriteLine("Export:");
        Console.WriteLine("  rageforge export <gameRoot> <name> <out>         Model .glb, texture dictionary .png, sound .wav, video .bk2,");
        Console.WriteLine("                                                   interior or map block .glb, text .xml/.txt, otherwise raw");
        Console.WriteLine("  rageforge export-all <gameRoot> <category> <out> [n]  Export every file of a category");
        Console.WriteLine("  rageforge export-area <gameRoot> <mapBlock> <radius> <out>  Every map block within radius as one .glb (World)");
        Console.WriteLine();
        Console.WriteLine("Formats:");
        Console.WriteLine("  rageforge info <archive.rpf>                     Show the RPF9 header of an archive");
        Console.WriteLine("  rageforge ttpf list <store.ttpf>                 List textures in a store");
        Console.WriteLine("  rageforge ttpf dump <store.ttpf> <out> [format]  Decode every texture to PNG");
        Console.WriteLine("  rageforge ttpf dump-all <gameRoot> <out>         Decode every store of the game");
        Console.WriteLine("  rageforge shaders <shaders.rpf> [n] [--hlsl]     Shader cache summary or one shader's disassembly");
        Console.WriteLine("  rageforge materials <gameRoot> <model>           Shader parameters and textures of a model");
        Console.WriteLine();
        Console.WriteLine($"Categories: {string.Join(", ", Enum.GetNames<AssetCategory>())}");
    }

    private static List<IndexEntry> Load(string root)
    {
        var all = GameIndexer.LoadCached(root, GameIndexer.DefaultIndexDir);
        if (all.Count == 0)
            Console.Error.WriteLine($"No index for '{root}'. Run 'rageforge index {root}' first.");
        return all;
    }

    private static IndexEntry? Find(List<IndexEntry> all, string name)
    {
        var hit = all.FirstOrDefault(e => e.Display.Equals(name, StringComparison.OrdinalIgnoreCase))
            ?? all.FirstOrDefault(e => e.Name.Equals(name, StringComparison.OrdinalIgnoreCase) && Categorizer.IsModel(e.Category))
            ?? all.FirstOrDefault(e => e.Name.Equals(name, StringComparison.OrdinalIgnoreCase));
        if (hit is null)
            Console.Error.WriteLine($"'{name}' is not in the index. Try 'rageforge search'.");
        return hit;
    }

    private static IReadOnlyDictionary<uint, ModelRef> Models(List<IndexEntry> all) => ModelLookup.Build(all).Models;

    private static string Size(ulong bytes) => bytes switch
    {
        >= 1UL << 30 => $"{bytes / (double)(1UL << 30):F1} GB",
        >= 1UL << 20 => $"{bytes / (double)(1UL << 20):F1} MB",
        >= 1UL << 10 => $"{bytes / 1024.0:F1} KB",
        _ => $"{bytes} B",
    };

    private static int Categories(string root)
    {
        var all = Load(root);
        foreach (var g in all.GroupBy(e => e.Category).OrderBy(g => Categorizer.Label(g.Key)))
            Console.WriteLine($"{Categorizer.Label(g.Key),-22} {g.Count(),10:N0}   ({g.Key})");
        return all.Count == 0 ? 1 : 0;
    }

    private static int Archives(string root)
    {
        var all = Load(root);
        foreach (var g in all.GroupBy(e => e.Archive).OrderBy(g => g.Key, StringComparer.OrdinalIgnoreCase))
            Console.WriteLine($"{g.Key,-40} {g.Count(),10:N0}");
        return all.Count == 0 ? 1 : 0;
    }

    private static int Search(string root, string text, int take)
    {
        var all = Load(root);
        var hits = all.Where(e => e.Name.Contains(text, StringComparison.OrdinalIgnoreCase)).ToList();
        foreach (var e in hits.Take(take))
            Console.WriteLine($"{e.Display,-50} {Categorizer.Label(e.Category),-18} {Size(e.Size),10} {e.Archive}");
        Console.WriteLine(hits.Count > take ? $"{hits.Count:N0} matches ({take} shown)" : $"{hits.Count:N0} matches");
        return 0;
    }

    private static int Show(string root, string name)
    {
        var all = Load(root);
        if (Find(all, name) is not { } e) return 1;
        var path = Path.Combine(root, e.Archive);
        Console.WriteLine($"{e.Display}    {Categorizer.Label(e.Category)}    {Size(e.Size)}    {e.Archive} @ 0x{e.Offset:x}");

        if (e.Tag is "it" or "mp" && MapPlacement.Parse(RageResource.Load(path, e.ToCarved(), withGfx: false)) is { } mp)
        {
            var models = Models(all);
            Console.WriteLine($"{(mp.IsInterior ? "Interior" : "Map block")}: {mp.Entities.Count:N0} objects, {mp.Entities.Select(x => x.Archetype).Distinct().Count():N0} models"
                + $" ({mp.Entities.Select(x => x.Archetype).Distinct().Count(models.ContainsKey):N0} found), {mp.Rooms.Count} rooms, {mp.PortalCount} portals, {mp.EntitySets.Count} entity sets");
            if (e.HasBounds) Console.WriteLine($"Centre ({e.Bounds.X:F1}, {e.Bounds.Y:F1}, {e.Bounds.Z:F1}), radius {e.Bounds.W:F0} m");
            foreach (var g in mp.Entities.GroupBy(x => x.Archetype).OrderByDescending(g => g.Count()).Take(15))
                Console.WriteLine($"  {g.Count(),5} x {(models.TryGetValue(g.Key, out var m) ? m.Name : $"0x{g.Key:x8}")}");
            return 0;
        }
        if (e.Tag == "td")
        {
            var textures = TextureDictionary.Read(RageResource.Load(path, e.ToCarved(), withGfx: true)).Values.OrderBy(t => t.Name, StringComparer.OrdinalIgnoreCase).ToList();
            Console.WriteLine($"Texture dictionary: {textures.Count} textures");
            foreach (var t in textures)
                Console.WriteLine($"  {t.Name,-40} {t.Width,5} x {t.Height,-5} {TtpfFormats.DxgiName(t.Dxgi)}");
            return 0;
        }
        if (Categorizer.IsModel(e.Category))
        {
            var meshes = Drawable.ExtractMeshes(RageResource.Load(path, e.ToCarved(), withGfx: true), TextureCatalog.Build(root));
            Console.WriteLine($"Model: {meshes.Count} meshes ({meshes.Count(m => m.Texture is not null)} textured), "
                + $"{meshes.Sum(m => (long)m.Positions.Count):N0} vertices, {meshes.Sum(m => (long)m.Indices.Count / 3):N0} triangles");
            foreach (var m in meshes)
            {
                var src = m.TextureName ?? (m.TextureHash is { } h ? $"{h:x16}" : "none");
                Console.WriteLine($"  {m.Pass,-7} {m.Positions.Count,8:N0} vertices   texture {src} {(m.Texture is { } t ? $"{t.Width}x{t.Height}" : "-")}");
            }
            return 0;
        }

        var data = RageResource.ReadAll(path, e.ToCarved());
        switch (e.Kind)
        {
            case ResourceKind.Audio:
                var tracks = AwcDecoder.Decode(data);
                Console.WriteLine($"Audio: {tracks.Count} track(s)");
                return 0;
            case ResourceKind.Video:
                Console.WriteLine(Bk2Info.Parse(data, (ulong)data.Length) is { } bk
                    ? $"Bink 2 video: {bk.Width} x {bk.Height}, {bk.Frames:N0} frames, {bk.Fps:0.##} fps, {bk.Seconds:F1} s"
                    : "Bink 2 video (header not recognised)");
                return 0;
            case ResourceKind.Xml or ResourceKind.Text:
                Console.WriteLine(Encoding.UTF8.GetString(data, 0, Math.Min(data.Length, MaxTextBytes)));
                return 0;
        }
        for (int o = 0; o < Math.Min(data.Length, 512); o += 16)
        {
            var row = data.AsSpan(o, Math.Min(16, data.Length - o));
            var ascii = new string([.. row.ToArray().Select(b => b is >= 32 and < 127 ? (char)b : '.')]);
            Console.WriteLine($"  {o:x8}  {Convert.ToHexString(row).ToLowerInvariant(),-32}  {ascii}");
        }
        return 0;
    }

    private static int Peds(string root, string? filter)
    {
        var all = Load(root);
        var peds = PedLibrary.Build(all).Where(c => filter is null || c.Name.Contains(filter, StringComparison.OrdinalIgnoreCase)).ToList();
        foreach (var c in peds)
            Console.WriteLine($"{c.Name,-44} {c.KindLabel,-10} {c.Body,-5} {c.Pieces.Count,3} pieces   {string.Join(", ", c.Pieces.Select(p => p.Name))}");
        Console.WriteLine($"{peds.Count:N0} characters");
        return all.Count == 0 ? 1 : 0;
    }

    private static int Export(string root, string name, string output)
    {
        var all = Load(root);
        if (Find(all, name) is not { } e) return 1;
        Directory.CreateDirectory(output);
        var written = ExportEntry(root, ModelLookup.Build(all), e, output, TextureCatalog.Build(root, maxDimension: 0));
        Console.WriteLine(written is { } w ? $"{e.Display} -> {w}" : $"{e.Display}: nothing to export");
        return written is null ? 1 : 0;
    }

    private static int ExportAll(string root, string category, string output, int take)
    {
        var all = Load(root);
        if (!Enum.TryParse<AssetCategory>(category, true, out var cat))
        {
            Console.Error.WriteLine($"Unknown category '{category}'. Use one of: {string.Join(", ", Enum.GetNames<AssetCategory>())}");
            return 1;
        }
        var rows = all.Where(e => e.Category == cat).Take(take).ToList();
        var dir = Path.Combine(output, cat.ToString());
        Directory.CreateDirectory(dir);
        var catalog = TextureCatalog.Build(root, maxDimension: 0);
        var lookup = ModelLookup.Build(all);
        int done = 0, failed = 0;
        foreach (var e in rows)
        {
            try
            {
                if (ExportEntry(root, lookup, e, dir, catalog) is null) failed++;
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or IndexOutOfRangeException)
            {
                failed++;
            }
            if (++done % 50 == 0 || done == rows.Count)
                Console.Write($"\r{done:N0}/{rows.Count:N0} exported, {failed:N0} failed");
        }
        Console.WriteLine();
        Console.WriteLine($"-> {dir}");
        return 0;
    }

    private static int ExportArea(string root, string placeName, float radius, string output)
    {
        var all = Load(root);
        var place = all.FirstOrDefault(e => e.Tag == "mp" && e.Name.Equals(placeName, StringComparison.OrdinalIgnoreCase));
        if (place is null || !place.HasBounds)
        {
            Console.Error.WriteLine($"'{placeName}' is not an indexed map block. Try 'rageforge list {root} MapPlacements'.");
            return 1;
        }
        var lookup = ModelLookup.Build(all);
        var center = new Vector2(place.Bounds.X, place.Bounds.Y);
        var entities = new List<MapEntity>();
        var blocks = all.Where(e => e.Tag == "mp" && e.HasBounds && e.Bounds.W <= 1500f
            && Vector2.Distance(new(e.Bounds.X, e.Bounds.Y), center) <= radius + e.Bounds.W).ToList();
        foreach (var b in blocks)
            if (MapPlacement.Parse(RageResource.Load(Path.Combine(root, b.Archive), b.ToCarved(), withGfx: false)) is { } mp)
                entities.AddRange(mp.Entities.Where(x => Vector2.Distance(new(x.Position.X, x.Position.Y), center) <= radius && !lookup.IsLodParent(x)));
        Console.WriteLine($"{blocks.Count} blocks, {entities.Count:N0} objects within {radius} m");
        var (scene, instances, missing) = SceneExport.Collect(entities, lookup.Models, root, TextureCatalog.Build(root, maxDimension: 512));
        Directory.CreateDirectory(output);
        var glb = Path.Combine(output, $"{place.Name}_{radius:F0}m.glb");
        GltfExport.WriteScene(scene, instances, glb);
        Console.WriteLine($"{scene.Count:N0} models, {instances.Count:N0} objects ({missing:N0} models missing) -> {glb}");
        return 0;
    }

    private static string Safe(string name) => string.Concat(name.Select(c => Path.GetInvalidFileNameChars().Contains(c) ? '_' : c));

    private static string? ExportEntry(string root, ModelLookup lookup, IndexEntry e, string output, TextureCatalog catalog)
    {
        var path = Path.Combine(root, e.Archive);
        var stem = Path.Combine(output, Safe(e.Name));

        if (e.Tag is "it" or "mp" && MapPlacement.Parse(RageResource.Load(path, e.ToCarved(), withGfx: false)) is { } mp)
        {
            var entities = mp.IsInterior ? mp.Entities : mp.Entities.Where(x => !lookup.IsLodParent(x)).ToList();
            var (scene, instances, _) = SceneExport.Collect(entities, lookup.Models, root, catalog);
            if (instances.Count == 0) return null;
            GltfExport.WriteScene(scene, instances, stem + ".glb");
            return stem + ".glb";
        }
        if (e.Tag == "td")
        {
            var textures = TextureDictionary.Read(RageResource.Load(path, e.ToCarved(), withGfx: true)).Values.ToList();
            Directory.CreateDirectory(stem);
            int written = 0;
            foreach (var t in textures)
                if (t.Decode() is { } d)
                {
                    Png.Write(Path.Combine(stem, Safe(t.Name) + ".png"), d.Rgba, d.Width, d.Height);
                    written++;
                }
            return written > 0 ? $"{stem}{Path.DirectorySeparatorChar} ({written} png)" : null;
        }
        if (Categorizer.IsModel(e.Category))
        {
            var meshes = Drawable.ExtractMeshes(RageResource.Load(path, e.ToCarved(), withGfx: true), catalog);
            if (meshes.Count > 0)
            {
                GltfExport.WriteGlb(meshes, stem + ".glb");
                return stem + ".glb";
            }
        }

        var data = RageResource.ReadAll(path, e.ToCarved());
        switch (e.Kind)
        {
            case ResourceKind.Audio:
                var tracks = AwcDecoder.Decode(data);
                for (int i = 0; i < tracks.Count; i++)
                {
                    using var fs = File.Create($"{stem}_{i:D2}.wav");
                    AwcDecoder.WriteWav(fs, tracks[i]);
                }
                return tracks.Count > 0 ? $"{stem}_*.wav ({tracks.Count} tracks)" : null;
            case ResourceKind.Video:
                File.WriteAllBytes(stem + ".bk2", data);
                return stem + ".bk2";
            case ResourceKind.Png:
                File.WriteAllBytes(stem + ".png", data);
                return stem + ".png";
            case ResourceKind.Xml:
                File.WriteAllBytes(stem + ".xml", data);
                return stem + ".xml";
            case ResourceKind.Text:
                File.WriteAllBytes(stem + ".txt", data);
                return stem + ".txt";
        }
        File.WriteAllBytes(stem + ".bin", data);
        return stem + ".bin";
    }
}
