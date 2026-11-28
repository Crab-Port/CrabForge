/* RAGEFORGE - Lazy Gallery Thumbnail Loader */

using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Avalonia.Media.Imaging;
using Avalonia.Threading;
using RageForge.Core.Carve;
using RageForge.Core.Index;
using RageForge.Core.Model;
using RageForge.Core.Ttpf;
using RageForge.Gui.Models;

namespace RageForge.Gui.Imaging;

public sealed class ThumbnailService : IDisposable
{
    private const int MaxCache = 400;
    private const int ThumbDim = 192;
    private const long MaxDiskCacheBytes = 256L << 20;

    private static readonly string DiskCacheDir =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RageForge", "thumbs");
    private static int _trimScheduled;

    private readonly SemaphoreSlim _gate = new(4);
    private readonly Lock _cacheLock = new();
    private readonly Dictionary<string, Bitmap> _cache = new(StringComparer.Ordinal);
    private readonly Queue<string> _order = new();
    private CancellationTokenSource _genCts = new();
    private bool _disposed;

    public void ResetGeneration()
    {
        var old = Interlocked.Exchange(ref _genCts, new CancellationTokenSource());
        try { old.Cancel(); } catch { }
        old.Dispose();
    }

    public void RequestThumbnail(RowItem row, Func<string> gameRoot)
    {
        if (_disposed || row.Thumbnail is not null || row.ThumbnailRequested) return;
        bool isTex = row.Texture is { Decodable: true } && row.Store is not null;
        bool isPng = row.Entry is { Kind: ResourceKind.Png };
        bool isTd = row.Entry is { Tag: "td" };
        if (!isTex && !isPng && !isTd) return;

        row.ThumbnailRequested = true;
        var key = row.FavoriteKey ?? (row.Texture is { } t ? $"{row.Store!.Path}#{t.HashHex}" : $"{row.Entry!.Archive}@{row.Entry.Offset:x}");

        lock (_cacheLock)
        {
            if (_cache.TryGetValue(key, out var cached))
            {
                row.Thumbnail = cached;
                return;
            }
        }

        var ct = _genCts.Token;
        _ = LoadAsync(row, key, gameRoot, ct);
    }

    private async Task LoadAsync(RowItem row, string cacheKey, Func<string> gameRoot, CancellationToken ct)
    {
        bool acquired = false;
        try
        {
            await _gate.WaitAsync(ct);
            acquired = true;
            if (ct.IsCancellationRequested || _disposed) return;

            var diskPath = DiskPathOf(cacheKey);
            Bitmap? bmp = await Task.Run(() =>
            {
                ct.ThrowIfCancellationRequested();
                if (TryLoadFromDisk(diskPath) is { } cached)
                    return cached;

                var decoded = DecodeThumbnail(row, gameRoot, ct);
                if (decoded is not null)
                {
                    TrySaveToDisk(decoded, diskPath);
                    ScheduleTrimOnce();
                }
                return decoded;
            }, ct);
            if (bmp is null || ct.IsCancellationRequested || _disposed) return;

            lock (_cacheLock)
            {
                if (!_cache.ContainsKey(cacheKey))
                {
                    _cache[cacheKey] = bmp;
                    _order.Enqueue(cacheKey);
                    while (_cache.Count > MaxCache && _order.TryDequeue(out var victim))
                        _cache.Remove(victim);
                }
            }

            Dispatcher.UIThread.Post(() =>
            {
                if (!ct.IsCancellationRequested && !_disposed)
                    row.Thumbnail = bmp;
            });
        }
        catch (OperationCanceledException)
        {
        }
        catch
        {
        }
        finally
        {
            if (acquired)
            {
                try { _gate.Release(); } catch { }
            }
        }
    }

    private static Bitmap? DecodeThumbnail(RowItem row, Func<string> gameRoot, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        if (row.Texture is { Decodable: true } tex && row.Store is { } store)
        {
            var decoded = TtpfDecoder.Decode(store, tex, maxDim: ThumbDim);
            ct.ThrowIfCancellationRequested();
            if (decoded.Width == 0 || decoded.Height == 0) return null;
            return BitmapFactory.FromRgba(decoded.Rgba, (int)decoded.Width, (int)decoded.Height);
        }
        if (row.Entry is { Kind: ResourceKind.Png } e)
        {
            var data = RageResource.ReadAll(Path.Combine(gameRoot(), e.Archive), e.ToCarved());
            ct.ThrowIfCancellationRequested();
            using var ms = new MemoryStream(data);
            return Bitmap.DecodeToWidth(ms, ThumbDim);
        }
        if (row.Entry is { Tag: "td" } tdEntry)
        {
            var r = RageResource.Load(Path.Combine(gameRoot(), tdEntry.Archive), tdEntry.ToCarved(), withGfx: true);
            ct.ThrowIfCancellationRequested();
            foreach (var dt in TextureDictionary.Read(r).Values)
            {
                ct.ThrowIfCancellationRequested();
                if (dt.Decode(maxDim: ThumbDim) is { Width: > 0, Height: > 0 } d)
                    return BitmapFactory.FromRgba(d.Rgba, (int)d.Width, (int)d.Height);
            }
            return null;
        }
        return null;
    }

    public int ClearDiskCache()
    {
        lock (_cacheLock)
        {
            _cache.Clear();
            _order.Clear();
        }

        int deleted = 0;
        try
        {
            if (!Directory.Exists(DiskCacheDir)) return 0;
            foreach (var file in Directory.EnumerateFiles(DiskCacheDir))
            {
                try
                {
                    File.Delete(file);
                    deleted++;
                }
                catch
                {
                }
            }
        }
        catch
        {
        }
        return deleted;
    }

    private static string DiskPathOf(string cacheKey)
    {
        var hash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(cacheKey)))[..24];
        return Path.Combine(DiskCacheDir, hash + ".png");
    }

    private static Bitmap? TryLoadFromDisk(string path)
    {
        try
        {
            if (!File.Exists(path)) return null;
            using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
            return new Bitmap(fs);
        }
        catch
        {
            try { File.Delete(path); } catch { }
            return null;
        }
    }

    private static void TrySaveToDisk(Bitmap bmp, string finalPath)
    {
        string? tmpPath = null;
        try
        {
            Directory.CreateDirectory(DiskCacheDir);
            tmpPath = Path.Combine(DiskCacheDir, ".tmp_" + Guid.NewGuid().ToString("N")[..8] + ".png");
            bmp.Save(tmpPath, new PngBitmapEncoderOptions());
            File.Move(tmpPath, finalPath, overwrite: true);
            tmpPath = null;
        }
        catch
        {
            if (tmpPath is not null)
            {
                try { File.Delete(tmpPath); } catch { }
            }
        }
    }

    private static void ScheduleTrimOnce()
    {
        if (Interlocked.CompareExchange(ref _trimScheduled, 1, 0) != 0) return;
        _ = Task.Run(TrimDiskCache);
    }

    private static void TrimDiskCache()
    {
        try
        {
            if (!Directory.Exists(DiskCacheDir)) return;
            var dir = new DirectoryInfo(DiskCacheDir);
            var files = dir.EnumerateFiles("*.png")
                .Select(f => (File: f, Length: f.Length, Time: f.LastWriteTimeUtc))
                .ToList();
            long total = 0;
            foreach (var f in files) total += f.Length;
            if (total <= MaxDiskCacheBytes) return;

            foreach (var f in files.OrderBy(x => x.Time))
            {
                if (total <= MaxDiskCacheBytes) break;
                try
                {
                    f.File.Delete();
                    total -= f.Length;
                }
                catch
                {
                }
            }
        }
        catch
        {
        }
    }

    public void Dispose()
    {
        _disposed = true;
        ResetGeneration();
        lock (_cacheLock)
        {
            _cache.Clear();
            _order.Clear();
        }
        _gate.Dispose();
    }
}
