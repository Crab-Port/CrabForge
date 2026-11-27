/* RAGEFORGE - 3D Viewer Camera Persistence */

using System.IO;
using System.Text.Json;

namespace RageForge.Gui.Models;

public sealed record SavedCamera(
    float Yaw,
    float Pitch,
    float ZoomFactor,
    float PanX,
    float PanY,
    float PanZ);

public static class CameraStore
{
    private static readonly string FilePath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "RageForge",
        "camera.json");

    private static readonly JsonSerializerOptions JsonOpts = new() { WriteIndented = true };

    private static bool _loaded;
    private static SavedCamera? _cached;

    public static SavedCamera? Load()
    {
        if (_loaded) return _cached;
        _loaded = true;
        try
        {
            if (!File.Exists(FilePath)) return null;
            var cam = JsonSerializer.Deserialize<SavedCamera>(File.ReadAllText(FilePath));
            if (cam is not null
                && float.IsFinite(cam.Yaw)
                && float.IsFinite(cam.Pitch)
                && float.IsFinite(cam.ZoomFactor) && cam.ZoomFactor > 0.01f
                && float.IsFinite(cam.PanX) && float.IsFinite(cam.PanY) && float.IsFinite(cam.PanZ))
            {
                _cached = cam;
            }
        }
        catch
        {
            _cached = null;
        }
        return _cached;
    }

    public static void Save(SavedCamera camera)
    {
        _loaded = true;
        _cached = camera;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
            File.WriteAllText(FilePath, JsonSerializer.Serialize(camera, JsonOpts));
        }
        catch
        {
        }
    }

    public static void Clear()
    {
        _loaded = true;
        _cached = null;
        try
        {
            if (File.Exists(FilePath))
                File.Delete(FilePath);
        }
        catch
        {
        }
    }
}
