/* RAGEFORGE - 3D Model Preview View Model */

using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Threading;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using RageForge.Core.Index;
using RageForge.Core.Model;
using RageForge.Gui.Models;

namespace RageForge.Gui.ViewModels;

public sealed partial class ModelPreviewViewModel : ObservableObject, IDisposable
{
    private readonly Func<string> _gameRoot;
    private readonly Func<Task<TextureCatalog>> _catalog;
    private readonly Func<ModelLookup> _modelEntries;
    private readonly FavoritesStore _favorites;
    private CancellationTokenSource? _loadCts;
    private int _generation;
    private bool _suppressGeometry;
    private bool _disposed;

    public ModelPreviewViewModel(
        Func<string> gameRoot,
        Func<Task<TextureCatalog>> catalog,
        Func<ModelLookup> modelEntries,
        FavoritesStore favorites)
    {
        _gameRoot = gameRoot;
        _catalog = catalog;
        _modelEntries = modelEntries;
        _favorites = favorites;
        GeometryOptions.Add("All");
    }

    [ObservableProperty] private bool _isOpen;
    [ObservableProperty] private bool _isLoading;
    [ObservableProperty] private string _title = "No model selected";
    [ObservableProperty] private string _meshStats = "No model loaded";
    [ObservableProperty] private string _textureStats = string.Empty;
    [ObservableProperty] private string _archiveInfo = string.Empty;
    [ObservableProperty] private bool _autoRotate;
    [ObservableProperty] private bool _wireframe;
    [ObservableProperty] private bool _texturesEnabled = true;
    [ObservableProperty] private bool _lockCamera;
    [ObservableProperty] private bool _isSceneMode;
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(TimeOfDayText))]
    private double _timeOfDay = 13.0;
    [ObservableProperty] private bool _showWater = true;
    [ObservableProperty] private string _selectedGeometry = "All";
    [ObservableProperty] private PreviewViewModel? _preview;
    [ObservableProperty] private RowItem? _currentRow;

    public string TimeOfDayText
    {
        get
        {
            double t = ((TimeOfDay % 24.0) + 24.0) % 24.0;
            int h = (int)t;
            int m = (int)((t - h) * 60);
            return $"{h:00}:{m:00}";
        }
    }

    public static bool IsPreviewable3D(AssetCategory category) =>
        ModelsViewModel.IsModelCategory(category)
        || category is AssetCategory.World or AssetCategory.MapPlacements or AssetCategory.Interiors;

    public ObservableCollection<string> GeometryOptions { get; } = [];
    public bool HasGeometrySelector => GeometryOptions.Count > 1;
    public bool HasTextureStats => !string.IsNullOrEmpty(TextureStats);
    public bool HasArchiveInfo => !string.IsNullOrEmpty(ArchiveInfo);
    public bool CanFavorite => Preview is { CanFavorite: true };
    public bool IsFavorite => Preview?.IsFavorite == true;
    public string FavoriteGlyph => Preview?.FavoriteGlyph ?? "\uE734";
    public string FavoriteTip => Preview?.FavoriteTip ?? "Add to Favorites";

    partial void OnTextureStatsChanged(string value) => OnPropertyChanged(nameof(HasTextureStats));
    partial void OnArchiveInfoChanged(string value) => OnPropertyChanged(nameof(HasArchiveInfo));

    public void Load(RowItem row)
    {
        if (row.Entry is not { } entry || !IsPreviewable3D(entry.Category))
            return;
        _ = LoadAsync(row);
    }

    private async Task LoadAsync(RowItem row)
    {
        if (_disposed) return;

        _loadCts?.Cancel();
        _loadCts?.Dispose();
        var cts = _loadCts = new CancellationTokenSource();
        int generation = ++_generation;

        IsOpen = true;
        IsLoading = true;
        IsSceneMode = row.Entry?.Category is AssetCategory.MapPlacements or AssetCategory.Interiors;
        CurrentRow = row;
        Title = row.DisplayName;
        MeshStats = IsSceneMode ? "Loading world block..." : "Loading model...";
        TextureStats = string.Empty;
        ArchiveInfo = row.Entry is { } e
            ? $"{e.Archive} · {RowItem.FormatSize(e.Size)}"
            : string.Empty;
        GeometryOptions.Clear();
        GeometryOptions.Add("All");
        _suppressGeometry = true;
        SelectedGeometry = "All";
        _suppressGeometry = false;
        OnPropertyChanged(nameof(HasGeometrySelector));

        var old = Preview;
        var preview = new PreviewViewModel(
            row,
            _gameRoot(),
            _catalog,
            _modelEntries,
            [row],
            0,
            _favorites);
        Preview = preview;
        old?.Dispose();

        try
        {
            await preview.LoadAsync();
        }
        catch (OperationCanceledException)
        {
        }
        catch (Exception ex)
        {
            MeshStats = $"Model preview failed: {ex.Message}";
        }

        if (cts.IsCancellationRequested || generation != _generation || _disposed || !ReferenceEquals(Preview, preview))
        {
            preview.Dispose();
            return;
        }

        IsLoading = false;
        UpdateStats(preview);
        if (preview.Scene is not null)
        {
            MeshStats = string.IsNullOrWhiteSpace(preview.Info) ? "World scene loaded" : preview.Info;
        }
        else if (preview.Meshes is not { Count: > 0 })
        {
            if (preview.Info.StartsWith("Failed:", StringComparison.Ordinal))
                MeshStats = preview.Info;
            return;
        }

        foreach (var layer in preview.MeshLayers)
            GeometryOptions.Add(layer.Label);
        OnPropertyChanged(nameof(HasGeometrySelector));
    }

    private void UpdateStats(PreviewViewModel? preview)
    {
        if (preview?.Meshes is not { Count: > 0 } meshes)
        {
            MeshStats = "No displayable meshes";
            TextureStats = string.Empty;
            return;
        }

        long verts = meshes.Sum(m => (long)m.Positions.Count);
        long tris = meshes.Sum(m => (long)m.Indices.Count / 3);
        int textured = meshes.Count(m => m.Texture is not null);
        int materials = meshes.Select(m => m.Shader).Distinct().Count();
        MeshStats = $"{meshes.Count:N0} meshes · {verts:N0} verts · {tris:N0} tris";
        TextureStats = $"{textured:N0} textured · {materials:N0} materials";
    }

    partial void OnSelectedGeometryChanged(string value)
    {
        if (_suppressGeometry || Preview is not { } preview)
            return;

        int index = GeometryOptions.IndexOf(value);
        if (index < 0) return;
        preview.ShowMeshLayer(index - 1);
    }

    [RelayCommand]
    public void Close()
    {
        _generation++;
        _loadCts?.Cancel();
        _loadCts?.Dispose();
        _loadCts = null;
        var preview = Preview;
        Preview = null;
        preview?.Dispose();
        IsOpen = false;
        IsLoading = false;
        Title = "No model selected";
        MeshStats = "No model loaded";
        TextureStats = string.Empty;
        ArchiveInfo = string.Empty;
        GeometryOptions.Clear();
        GeometryOptions.Add("All");
        _suppressGeometry = true;
        SelectedGeometry = "All";
        _suppressGeometry = false;
        OnPropertyChanged(nameof(HasGeometrySelector));
    }

    public void ToggleFavorite()
    {
        if (Preview is not { CanFavorite: true } preview)
            return;
        if (preview.IsFavorite)
            preview.RemoveFavorite();
        else
            preview.SetFavorite(preview.CurrentOriginalName);
    }

    partial void OnPreviewChanged(PreviewViewModel? oldValue, PreviewViewModel? newValue)
    {
        if (oldValue is not null)
            oldValue.PropertyChanged -= OnPreviewPropertyChanged;
        if (newValue is not null)
            newValue.PropertyChanged += OnPreviewPropertyChanged;
        RaiseFavoriteProperties();
    }

    private void OnPreviewPropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(PreviewViewModel.Meshes))
        {
            UpdateStats(sender as PreviewViewModel);
            return;
        }

        if (e.PropertyName is nameof(PreviewViewModel.IsFavorite)
            or nameof(PreviewViewModel.FavoriteGlyph)
            or nameof(PreviewViewModel.FavoriteTip)
            or nameof(PreviewViewModel.CanFavorite))
            RaiseFavoriteProperties();
    }

    private void RaiseFavoriteProperties()
    {
        OnPropertyChanged(nameof(CanFavorite));
        OnPropertyChanged(nameof(IsFavorite));
        OnPropertyChanged(nameof(FavoriteGlyph));
        OnPropertyChanged(nameof(FavoriteTip));
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        _loadCts?.Cancel();
        _loadCts?.Dispose();
        _loadCts = null;
        var preview = Preview;
        Preview = null;
        preview?.Dispose();
    }
}
