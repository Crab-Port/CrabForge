/* RAGEFORGE - Inline Audio Preview View Model */

using System.Collections.ObjectModel;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using RageForge.Core.Audio;
using RageForge.Core.Carve;
using RageForge.Gui.Audio;
using RageForge.Gui.Models;

namespace RageForge.Gui.ViewModels;

public sealed partial class AudioPreviewViewModel : ViewModelBase, IDisposable
{
    private static readonly string VolumePath =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RageForge", "volume.txt");

    private readonly Func<string> _gameRoot;
    private readonly FavoritesStore _favorites;
    private readonly Action<string> _status;
    private readonly AudioPlayer _player = new();
    private CancellationTokenSource? _loadCts;
    private bool _loadingVolume;
    private bool _disposed;

    public AudioPreviewViewModel(Func<string> gameRoot, FavoritesStore favorites, Action<string> status)
    {
        _gameRoot = gameRoot;
        _favorites = favorites;
        _status = status;
        LoadSavedVolume();
        _favorites.Changed += OnFavoritesChanged;
        _player.Stopped += () => Avalonia.Threading.Dispatcher.UIThread.Post(OnPlaybackFinished);
    }

    public ObservableCollection<AudioTrack> Tracks { get; } = [];

    [ObservableProperty] private bool _isOpen;
    [ObservableProperty] private bool _isLoading;
    [ObservableProperty] private string _title = string.Empty;
    [ObservableProperty] private string _info = string.Empty;
    [ObservableProperty] private AudioTrack? _selectedTrack;
    [ObservableProperty] private bool _isPlaying;
    [ObservableProperty] private bool _autoPlay;
    [ObservableProperty] private RowItem? _currentRow;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(FavoriteGlyph), nameof(FavoriteTip))]
    private bool _isFavorite;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(FavoriteTip))]
    private string _favoriteLabel = string.Empty;

    public string FavoriteGlyph => IsFavorite ? "\uE735" : "\uE734";
    public string FavoriteTip => IsFavorite
        ? $"Favorite: {FavoriteLabel} (click to edit)"
        : "Add to Favorites";

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(VolumeText), nameof(VolumeGlyph))]
    private double _volumePercent = 80;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(VolumeText), nameof(VolumeGlyph))]
    private bool _isMuted;

    public string VolumeText => IsMuted ? "Mute" : $"{Math.Round(VolumePercent):0}%";
    public string VolumeGlyph => IsMuted || VolumePercent < 0.5 ? "\uE74F" : "\uE767";

    [RelayCommand]
    public void ToggleMute() => IsMuted = !IsMuted;

    partial void OnVolumePercentChanged(double value)
    {
        var clamped = Math.Clamp(value, 0, 100);
        _player.Volume = (float)(clamped / 100.0);
        if (!_loadingVolume && IsMuted && clamped > 0.5)
            IsMuted = false;
        SaveVolume();
    }

    partial void OnIsMutedChanged(bool value)
    {
        _player.IsMuted = value;
        SaveVolume();
    }

    public void LoadRow(RowItem row)
    {
        if (row.Entry is not { Kind: ResourceKind.Audio } e) return;
        CurrentRow = row;
        IsOpen = true;
        LoadSavedVolume();
        UpdateFavoriteState();
        _ = LoadAudioAsync(row, e);
    }

    private async Task LoadAudioAsync(RowItem row, RageForge.Core.Index.IndexEntry e)
    {
        _loadCts?.Cancel();
        _loadCts?.Dispose();
        var cts = _loadCts = new CancellationTokenSource();
        var ct = cts.Token;

        _player.Stop();
        IsPlaying = false;
        IsLoading = true;
        Tracks.Clear();
        SelectedTrack = null;
        Info = "Decoding audio...";

        try
        {
            await Task.Delay(100, ct);
            var path = Path.Combine(_gameRoot(), e.Archive);
            var tracks = await Task.Run(() =>
            {
                var data = RageResource.ReadAll(path, e.ToCarved());
                ct.ThrowIfCancellationRequested();
                return AwcDecoder.Decode(data);
            }, ct);
            if (ct.IsCancellationRequested || _disposed || !ReferenceEquals(CurrentRow, row)) return;

            for (int i = 0; i < tracks.Count; i++)
                Tracks.Add(new AudioTrack(i, tracks[i]));
            SelectedTrack = Tracks.FirstOrDefault();
            Info = $"{tracks.Count} track(s)    {RowItem.FormatSize(e.Size)}";
        }
        catch (OperationCanceledException)
        {
        }
        catch (Exception ex)
        {
            if (!ct.IsCancellationRequested)
                Info = $"Failed: {ex.Message}";
        }
        finally
        {
            if (!ct.IsCancellationRequested)
                IsLoading = false;
        }
    }

    [RelayCommand]
    public void Play()
    {
        if (SelectedTrack is not { } t) return;
        try
        {
            _player.Play(t.Audio);
            IsPlaying = true;
        }
        catch (Exception ex)
        {
            _status($"Playback failed: {ex.Message}");
        }
    }

    [RelayCommand]
    public void Stop()
    {
        _player.Stop();
        IsPlaying = false;
    }

    public void TogglePlayStop()
    {
        if (IsPlaying) Stop();
        else Play();
    }

    private void OnPlaybackFinished()
    {
        IsPlaying = false;
        if (_disposed || !IsOpen || !AutoPlay || Tracks.Count == 0) return;
        int cur = SelectedTrack is null ? -1 : Tracks.IndexOf(SelectedTrack);
        int next = cur + 1;
        if (next >= 0 && next < Tracks.Count)
        {
            SelectedTrack = Tracks[next];
            Play();
        }
    }

    public bool StepTrack(int delta)
    {
        if (Tracks.Count <= 1) return false;
        int cur = SelectedTrack is null ? 0 : Tracks.IndexOf(SelectedTrack);
        int next = Math.Clamp(cur + delta, 0, Tracks.Count - 1);
        if (next == cur) return true;
        bool shouldPlay = IsPlaying;
        SelectedTrack = Tracks[next];
        if (shouldPlay) Play();
        return true;
    }

    [RelayCommand]
    public void Close()
    {
        _loadCts?.Cancel();
        Stop();
        IsOpen = false;
    }

    public string SuggestedWavName()
    {
        var stem = CurrentRow?.Entry?.Name ?? CurrentRow?.Name ?? "audio";
        if (SelectedTrack is { } t)
            stem = $"{stem}_{t.Index:D2}";
        foreach (var c in Path.GetInvalidFileNameChars()) stem = stem.Replace(c, '_');
        return $"{stem}.wav";
    }

    public async Task ExportSelectedWavAsync(string path)
    {
        if (SelectedTrack is not { } t) return;
        try
        {
            await Task.Run(() =>
            {
                using var fs = File.Create(path);
                AwcDecoder.WriteWav(fs, t.Audio);
            });
            _status($"Exported to {path}");
        }
        catch (Exception ex)
        {
            _status($"Export failed: {ex.Message}");
        }
    }

    private void OnFavoritesChanged() =>
        Avalonia.Threading.Dispatcher.UIThread.Post(UpdateFavoriteState);

    private void UpdateFavoriteState()
    {
        if (CurrentRow is not { } row) return;
        var key = FavoritesStore.KeyOf(row, _gameRoot());
        if (_favorites.TryGet(key) is { } fav)
        {
            IsFavorite = true;
            FavoriteLabel = fav.Label;
            Title = fav.Label != row.Name ? $"{fav.Label}  [{row.Name}]" : row.Name;
        }
        else
        {
            IsFavorite = false;
            FavoriteLabel = string.Empty;
            Title = row.Name;
        }
    }

    private void LoadSavedVolume()
    {
        _loadingVolume = true;
        try
        {
            if (File.Exists(VolumePath))
            {
                var parts = File.ReadAllText(VolumePath).Trim().Split(':');
                if (parts.Length >= 1 && double.TryParse(parts[0], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var v))
                    VolumePercent = Math.Clamp(v, 0, 100);
                if (parts.Length >= 2 && bool.TryParse(parts[1], out var m))
                    IsMuted = m;
            }
        }
        catch { }
        finally
        {
            _player.Volume = (float)(Math.Clamp(VolumePercent, 0, 100) / 100.0);
            _player.IsMuted = IsMuted;
            _loadingVolume = false;
        }
    }

    private void SaveVolume()
    {
        if (_loadingVolume) return;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(VolumePath)!);
            File.WriteAllText(VolumePath, $"{VolumePercent.ToString("0.#", System.Globalization.CultureInfo.InvariantCulture)}:{IsMuted}");
        }
        catch { }
    }

    public void Dispose()
    {
        _disposed = true;
        _favorites.Changed -= OnFavoritesChanged;
        _loadCts?.Cancel();
        _loadCts?.Dispose();
        _player.Dispose();
    }
}
