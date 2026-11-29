/* RAGEFORGE - Main View Model */

using System.Collections.ObjectModel;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using RageForge.Core.Audio;
using RageForge.Core.Carve;
using RageForge.Core.Imaging;
using RageForge.Core.Index;
using RageForge.Core.Model;
using RageForge.Core.Ttpf;
using RageForge.Gui.Imaging;
using RageForge.Gui.Models;

namespace RageForge.Gui.ViewModels;

public sealed partial class MainViewModel : ViewModelBase, IDisposable
{
    private const int MaxRows = 50000;

    private static readonly string SettingsPath =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RageForge", "lastfolder.txt");

    private static readonly string ThemePath =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "RageForge", "theme.txt");

    private readonly Stack<TreeNode> _back = new();
    private readonly Stack<TreeNode> _forward = new();
    private readonly TreeNode _favoritesRoot = new() { Kind = NodeKind.FavoritesRoot, Name = "Favorites" };
    private readonly TreeNode _categoriesRoot = new() { Kind = NodeKind.CategoriesRoot, Name = "Categories" };
    private readonly TreeNode _archivesRoot = new() { Kind = NodeKind.ArchivesRoot, Name = "Files" };

    private Dictionary<AssetCategory, List<IndexEntry>> _byCategory = [];
    private Dictionary<(string, AssetCategory), List<IndexEntry>> _byArchive = [];
    private List<IndexEntry> _all = [];
    private readonly List<TreeNode> _archiveNodes = [];
    private Dictionary<string, TreeNode> _folderDirs = new(StringComparer.OrdinalIgnoreCase);
    private List<TtpfStore> _stores = [];
    private Task<TextureCatalog>? _catalogTask;
    private string? _catalogRoot;
    private CancellationTokenSource? _rowsCts;
    private CancellationTokenSource? _indexCts;
    private bool _navigating;
    private bool _silentSearch;
    private uint _pendingSongStreamId;
    private RadioQueueItem? _pendingRadioItem;
    private RadioStationTrack? _pendingStationTrack;
    private bool _radioAutoPlaySaved;
    private bool _radioSavedAutoPlay;

    public MainViewModel()
    {
        Roots = [_categoriesRoot, _archivesRoot];
        World = new WorldViewModel(() => FolderPath, () => _all, ModelEntries, GetCatalogAsync, s => Status = s);
        Peds = new PedsViewModel(() => FolderPath, () => _all, GetCatalogAsync, s => Status = s);
        AudioLibrary = new AudioLibraryViewModel(FavoritesStore, () => FolderPath, () => _all, s => Status = s);
        Radio = new RadioViewModel(FavoritesStore, () => FolderPath, () => _all, s => Status = s, RadioCatalogStore.Get());
        Favorites = new FavoritesViewModel(FavoritesStore, () => FolderPath, () => _all, () => _stores);
        AudioPreview = new AudioPreviewViewModel(() => FolderPath, FavoritesStore, s => Status = s);
        AudioPreview.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(AudioPreviewViewModel.IsOpen))
            {
                OnPropertyChanged(nameof(ShowAudioPreviewPane));
                if (!AudioPreview.IsOpen && Radio.IsRadioPlaying)
                    Radio.StopRadio();
            }
            else if (e.PropertyName == nameof(AudioPreviewViewModel.IsLoading)
                && !AudioPreview.IsLoading)
            {
                if (TryStartPendingRadioItem())
                    return;
                if (_pendingStationTrack is { } pendingStation)
                {
                    SelectPreviewStationTrack(pendingStation);
                    _pendingStationTrack = null;
                    return;
                }
                if (IsRadioMode && _pendingSongStreamId != 0)
                {
                    SelectPreviewSongTrack(_pendingSongStreamId);
                    _pendingSongStreamId = 0;
                }
            }
        };
        AudioLibrary.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(AudioLibraryViewModel.SelectedItem)
                && IsAudioMode
                && AudioLibrary.SelectedItem is { } item)
            {
                AudioPreview.LoadRow(item.Row);
            }
        };
        Radio.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(RadioViewModel.SelectedBank)
                && IsRadioMode
                && Radio.SelectedBank is { } bank)
            {
                if (Radio.IsRadioPlaying)
                    Radio.StopRadio();
                _pendingSongStreamId = 0;
                AudioPreview.LoadRow(bank.Row);
            }
            else if (e.PropertyName == nameof(RadioViewModel.SelectedSong)
                && IsRadioMode
                && Radio.SelectedSong is { } song
                && song.BankRow is { } row)
            {
                if (Radio.IsRadioPlaying)
                    Radio.StopRadio();
                _pendingSongStreamId = song.StreamId;
                AudioPreview.LoadRow(row);
            }
            else if (e.PropertyName == nameof(RadioViewModel.SelectedStationTrack)
                && IsRadioMode
                && Radio.SelectedStationTrack is { BankRow: { } stationRow } stationTrack)
            {
                if (Radio.IsRadioPlaying)
                    Radio.StopRadio();
                _pendingStationTrack = stationTrack;
                AudioPreview.LoadRow(stationRow);
            }
        };
        Radio.PlaybackRequested += PlayRadioQueueItem;
        Radio.StopPlaybackRequested += StopRadioPlayback;
        Radio.SongsLoaded += AudioPreview.RefreshTrackLabels;
        AudioPreview.TrackEnded += Radio.NotifyTrackEnded;
        AudioPreview.UserStopped += () =>
        {
            if (Radio.IsRadioPlaying)
                Radio.StopRadio();
        };
        AudioPreview.TrackLabeler = streamId =>
            Radio.FindSongByStreamId(streamId) is { } song
                ? new AudioTrackLabel(song.DisplayName, song.Artist)
                : null;
        _favoritesRoot.Count = FavoritesStore.Count;
        FavoritesStore.Changed += OnFavoritesChanged;
        TagVisibility.Changed += OnTagVisibilityChanged;
        try
        {
            if (File.Exists(SettingsPath))
                _folderPath = File.ReadAllText(SettingsPath).Trim();
            _isDark = File.Exists(ThemePath) && File.ReadAllText(ThemePath).Trim() == "dark";
        }
        catch (IOException)
        {
        }
        var cols = ColumnLayoutStore.Load();
        _showTypeColumn = cols.ShowType;
        _showSizeColumn = cols.ShowSize;
        _showLocationColumn = cols.ShowLocation;
        _typeColumnWidth = cols.TypeWidth;
        _sizeColumnWidth = cols.SizeWidth;
        _locationColumnWidth = cols.LocationWidth;
        ApplyTheme(_isDark);
    }

    public FavoritesStore FavoritesStore { get; } = new();

    public TagVisibilitySettings TagVisibility { get; } = TagVisibilitySettings.Shared;

    public ObservableCollection<TreeNode> Roots { get; }

    public WorldViewModel World { get; }

    public PedsViewModel Peds { get; }

    public AudioLibraryViewModel AudioLibrary { get; }

    public RadioViewModel Radio { get; }

    public FavoritesViewModel Favorites { get; }

    public AudioPreviewViewModel AudioPreview { get; }

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(IsExplorerMode), nameof(ShowAudioPreviewPane))]
    private bool _isWorldMode;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(IsExplorerMode), nameof(ShowAudioPreviewPane))]
    private bool _isPedsMode;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(IsExplorerMode), nameof(ShowAudioPreviewPane))]
    private bool _isAudioMode;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(IsExplorerMode), nameof(ShowAudioPreviewPane))]
    private bool _isRadioMode;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(IsExplorerMode), nameof(ShowAudioPreviewPane))]
    private bool _isFavoritesMode;

    public bool ShowAudioPreviewPane => AudioPreview.IsOpen && (IsExplorerMode || IsAudioMode || IsRadioMode);

    public bool IsExplorerMode
    {
        get => !IsWorldMode && !IsPedsMode && !IsAudioMode && !IsRadioMode && !IsFavoritesMode;
        set
        {
            if (!value)
            {
                OnPropertyChanged(nameof(IsExplorerMode));
                return;
            }
            IsWorldMode = false;
            IsPedsMode = false;
            IsAudioMode = false;
            IsRadioMode = false;
            IsFavoritesMode = false;
        }
    }

    partial void OnIsWorldModeChanged(bool value)
    {
        if (!value) return;
        IsPedsMode = false;
        IsAudioMode = false;
        IsRadioMode = false;
        IsFavoritesMode = false;
    }

    partial void OnIsPedsModeChanged(bool value)
    {
        if (!value) return;
        IsWorldMode = false;
        IsAudioMode = false;
        IsRadioMode = false;
        IsFavoritesMode = false;
        Peds.Activate();
    }

    partial void OnIsAudioModeChanged(bool value)
    {
        if (!value) return;
        IsWorldMode = false;
        IsPedsMode = false;
        IsRadioMode = false;
        IsFavoritesMode = false;
        AudioLibrary.Activate();
        if (AudioLibrary.SelectedItem is { } item)
            AudioPreview.LoadRow(item.Row);
    }

    partial void OnIsRadioModeChanged(bool value)
    {
        if (!value)
        {
            if (Radio.IsRadioPlaying)
                Radio.StopRadio();
            return;
        }
        IsWorldMode = false;
        IsPedsMode = false;
        IsAudioMode = false;
        IsFavoritesMode = false;
        Radio.Activate();
        if (Radio.SelectedBank is { } bank)
            AudioPreview.LoadRow(bank.Row);
    }

    partial void OnIsFavoritesModeChanged(bool value)
    {
        if (!value) return;
        IsWorldMode = false;
        IsPedsMode = false;
        IsAudioMode = false;
        IsRadioMode = false;
        Favorites.Refresh();
    }

    private void SelectPreviewSongTrack(uint streamId)
    {
        var track = AudioPreview.Tracks.FirstOrDefault(t => t.Audio.StreamId == streamId);
        if (track is null
            && Radio.SelectedSong is { StreamIndex: >= 0 } song
            && song.StreamIndex < AudioPreview.Tracks.Count)
        {
            track = AudioPreview.Tracks[song.StreamIndex];
        }
        if (track is not null)
            AudioPreview.SelectedTrack = track;
    }

    private void SelectPreviewStationTrack(RadioStationTrack stationTrack)
    {
        var track = stationTrack.StreamId == 0
            ? null
            : AudioPreview.Tracks.FirstOrDefault(t => t.Audio.StreamId == stationTrack.StreamId);
        if (track is null
            && stationTrack.StreamIndex >= 0
            && stationTrack.StreamIndex < AudioPreview.Tracks.Count)
        {
            track = AudioPreview.Tracks[stationTrack.StreamIndex];
        }
        if (track is null && AudioPreview.Tracks.Count > 0)
            track = AudioPreview.Tracks[0];
        if (track is not null)
            AudioPreview.SelectedTrack = track;
    }

    private void PlayRadioQueueItem(RadioQueueItem item)
    {
        if (!_radioAutoPlaySaved)
        {
            _radioSavedAutoPlay = AudioPreview.AutoPlay;
            _radioAutoPlaySaved = true;
        }
        AudioPreview.AutoPlay = false;
        _pendingRadioItem = item;
        AudioPreview.LoadRow(item.Row);
        if (!AudioPreview.IsLoading)
            TryStartPendingRadioItem();
    }

    private bool TryStartPendingRadioItem()
    {
        if (_pendingRadioItem is not { } item)
            return false;
        _pendingRadioItem = null;

        var track = item.StreamId == 0
            ? null
            : AudioPreview.Tracks.FirstOrDefault(t => t.Audio.StreamId == item.StreamId);
        if (track is null && item.StreamIndex >= 0 && item.StreamIndex < AudioPreview.Tracks.Count)
            track = AudioPreview.Tracks[item.StreamIndex];
        if (track is null && item.StreamId == 0 && AudioPreview.Tracks.Count > 0)
            track = AudioPreview.Tracks[0];
        if (track is null)
        {
            Radio.NotifyPlaybackUnavailable();
            return true;
        }

        AudioPreview.SelectedTrack = track;
        AudioPreview.Play();
        return true;
    }

    private void StopRadioPlayback()
    {
        _pendingRadioItem = null;
        _pendingStationTrack = null;
        _pendingSongStreamId = 0;
        AudioPreview.Stop();
        if (_radioAutoPlaySaved)
        {
            AudioPreview.AutoPlay = _radioSavedAutoPlay;
            _radioAutoPlaySaved = false;
        }
    }

    private bool _suppressFavoritesRefresh;

    private void OnFavoritesChanged()
    {
        if (_suppressFavoritesRefresh) return;
        Avalonia.Threading.Dispatcher.UIThread.Post(() =>
        {
            _favoritesRoot.Count = FavoritesStore.Count;
            ApplyNotesToTree();
            Favorites.Refresh();
            AudioLibrary.RefreshTagsInPlace();
            Radio.RefreshTagsInPlace();
            if (IsExplorerMode)
                Refresh();
        });
    }

    private void OnTagVisibilityChanged()
    {
        Avalonia.Threading.Dispatcher.UIThread.Post(() =>
        {
            ApplyNotesToTree();
            Favorites.Refresh();
            AudioLibrary.RefreshTagsInPlace();
            Radio.RefreshTagsInPlace();
            if (IsExplorerMode)
                Refresh();
        });
    }

    public void ApplyNotesToTree()
    {
        bool showNotes = TagVisibility.ShowCustomNames && TagVisibility.IsCategoryEnabled(TagVisibilitySettings.FoldersCategoryKey);
        foreach (var root in Roots)
            ApplyNotesRecursive(root, showNotes);
    }

    private void ApplyNotesRecursive(TreeNode node, bool showNotes)
    {
        node.Note = showNotes ? FavoritesStore.GetNote(node.Path) : null;
        foreach (var child in node.Children)
            ApplyNotesRecursive(child, showNotes);
    }

    public void SetNodeNote(TreeNode node, string? note)
    {
        FavoritesStore.SetNote(node.Path, note);
        node.Note = FavoritesStore.GetNote(node.Path);
        Status = string.IsNullOrWhiteSpace(note) ? $"Cleared note for {node.Name}" : $"Saved note for {node.Name}";
    }

    public void OpenWorldByName(string name)
    {
        if (name == "*")
        {
            IsWorldMode = true;
            World.LoadWorldCommand.Execute(null);
            return;
        }
        var hit = _all.FirstOrDefault(e => e.Tag is "it" or "mp" && e.Name.Equals(name, StringComparison.OrdinalIgnoreCase));
        if (hit is null)
        {
            Status = $"'{name}' is not an indexed place.";
            return;
        }
        IsWorldMode = true;
        _ = World.LoadAsync(hit);
    }

    public void OpenInWorld(RowItem? row)
    {
        if (row?.Entry is not { Tag: "it" or "mp" } e)
        {
            Status = "Open in World works on interiors and map placements.";
            return;
        }
        IsWorldMode = true;
        _ = World.LoadAsync(e);
    }

    public event Action<PreviewViewModel>? ViewerRequested;
    public event Action? FirstLaunchPromptRequested;
    public event Action<int>? IndexScanPromptRequested;

    [ObservableProperty] private string _folderPath = string.Empty;
    [ObservableProperty] private string _status = "Ready.";
    [ObservableProperty] private string _itemsText = string.Empty;
    [ObservableProperty] private bool _isBusy;
    [ObservableProperty] private TreeNode? _currentNode;
    [ObservableProperty] private TreeNode? _selectedTreeNode;
    [ObservableProperty] private ObservableCollection<RowItem> _rows = [];
    [ObservableProperty] private ObservableCollection<GalleryRow> _galleryRows = [];
    [ObservableProperty] private int _galleryColumns = 6;
    [ObservableProperty] private RowItem? _selectedRow;

    private const string AllExtensionsKey = "";
    private List<RowItem> _unfilteredRows = [];
    private int _unfilteredTotal;
    private string _selectedExtensionFilter = AllExtensionsKey;

    [ObservableProperty] private ObservableCollection<ExtensionFilterChip> _extensionFilters = [];
    [ObservableProperty] private bool _hasExtensionFilters;

    partial void OnRowsChanged(ObservableCollection<RowItem> value) => RebuildGalleryRows();
    partial void OnGalleryColumnsChanged(int value) => RebuildGalleryRows();

    partial void OnSelectedRowChanged(RowItem? oldValue, RowItem? newValue)
    {
        if (oldValue is not null) oldValue.IsSelected = false;
        if (newValue is not null) newValue.IsSelected = true;
        if (newValue?.Entry?.Kind is ResourceKind.Audio or ResourceKind.Video)
            AudioPreview.LoadRow(newValue);
    }
    [ObservableProperty] private string _searchText = string.Empty;
    [ObservableProperty] private string _sortColumn = "Name";
    [ObservableProperty] private bool _sortDescending;
    [ObservableProperty] private bool _isDark;

    [ObservableProperty] private bool _showTypeColumn = true;
    [ObservableProperty] private bool _showSizeColumn = true;
    [ObservableProperty] private bool _showLocationColumn = true;
    [ObservableProperty] private double _typeColumnWidth = 160;
    [ObservableProperty] private double _sizeColumnWidth = 90;
    [ObservableProperty] private double _locationColumnWidth = 180;

    [ObservableProperty] private string _treeFilter = string.Empty;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(IsListView))]
    private bool _isGalleryView;

    public bool IsListView
    {
        get => !IsGalleryView;
        set => IsGalleryView = !value;
    }

    [ObservableProperty] private double _galleryTileSize = 148;
    [ObservableProperty] private bool _showAlphaGrid = true;

    partial void OnIsGalleryViewChanged(bool value) => RebuildGalleryRows();

    private void RebuildGalleryRows()
    {
        if (!IsGalleryView || Rows.Count == 0)
        {
            if (GalleryRows.Count > 0)
                GalleryRows = [];
            return;
        }
        int cols = Math.Max(1, GalleryColumns);
        var list = new List<GalleryRow>((Rows.Count + cols - 1) / cols);
        for (int i = 0; i < Rows.Count; i += cols)
        {
            int count = Math.Min(cols, Rows.Count - i);
            var chunk = new RowItem[count];
            for (int j = 0; j < count; j++)
                chunk[j] = Rows[i + j];
            list.Add(new GalleryRow(chunk));
        }
        GalleryRows = new ObservableCollection<GalleryRow>(list);
    }

    [RelayCommand]
    private void SelectExtensionFilter(string? key)
    {
        var next = key ?? AllExtensionsKey;
        if (_selectedExtensionFilter == next) return;
        _selectedExtensionFilter = next;
        foreach (var chip in ExtensionFilters)
            chip.IsSelected = chip.Key == _selectedExtensionFilter;
        ApplyExtensionFilter();
    }

    private static string? ExtensionKeyOf(RowItem r)
    {
        if (r.IsFolder) return null;
        if (r.Texture is not null) return ".ttpf";
        if (r.Entry is { } e)
        {
            if (e.Tag is { Length: > 0 } tag)
                return "#" + tag.ToLowerInvariant();
            var ext = Path.GetExtension(r.Name);
            if (!string.IsNullOrEmpty(ext) && ext.Length <= 12)
                return ext.ToLowerInvariant();
            return e.Kind switch
            {
                ResourceKind.Audio => ".awc",
                ResourceKind.Video => ".bk2",
                ResourceKind.Png => ".png",
                ResourceKind.Dds => ".dds",
                ResourceKind.Xml => ".xml",
                ResourceKind.Text => ".txt",
                ResourceKind.Pso => ".pso",
                ResourceKind.Rbf => ".rbf",
                ResourceKind.Gfx => ".gfx",
                ResourceKind.Shader => ".psocache",
                ResourceKind.RageObj => ".rage",
                _ => ".bin",
            };
        }
        var fallback = Path.GetExtension(r.Name);
        return string.IsNullOrEmpty(fallback) ? null : fallback.ToLowerInvariant();
    }

    private void UpdateExtensionFilters()
    {
        var counts = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        bool hasFolders = false;
        foreach (var r in _unfilteredRows)
        {
            if (r.IsFolder)
            {
                hasFolders = true;
                continue;
            }
            if (ExtensionKeyOf(r) is { } key)
                counts[key] = counts.GetValueOrDefault(key) + 1;
        }

        if (counts.Count < 2 && !(counts.Count >= 1 && hasFolders))
        {
            _selectedExtensionFilter = AllExtensionsKey;
            if (ExtensionFilters.Count > 0)
                ExtensionFilters = [];
            HasExtensionFilters = false;
            return;
        }

        var top = counts
            .OrderByDescending(kv => kv.Value)
            .ThenBy(kv => kv.Key, StringComparer.OrdinalIgnoreCase)
            .Take(12)
            .ToList();

        if (_selectedExtensionFilter != AllExtensionsKey && !top.Any(kv => kv.Key == _selectedExtensionFilter))
            _selectedExtensionFilter = AllExtensionsKey;

        var chips = new List<ExtensionFilterChip>(top.Count + 1)
        {
            new()
            {
                Key = AllExtensionsKey,
                Label = "All",
                Count = _unfilteredRows.Count,
                IsSelected = _selectedExtensionFilter == AllExtensionsKey,
            },
        };
        foreach (var (ext, count) in top)
        {
            chips.Add(new ExtensionFilterChip
            {
                Key = ext,
                Label = ext,
                Count = count,
                IsSelected = _selectedExtensionFilter == ext,
            });
        }
        ExtensionFilters = new ObservableCollection<ExtensionFilterChip>(chips);
        HasExtensionFilters = true;
    }

    private void ApplyExtensionFilter()
    {
        List<RowItem> filtered;
        int displayTotal;
        if (_selectedExtensionFilter == AllExtensionsKey)
        {
            filtered = _unfilteredRows;
            displayTotal = _unfilteredTotal;
        }
        else
        {
            filtered = _unfilteredRows.Where(r => ExtensionKeyOf(r) == _selectedExtensionFilter).ToList();
            displayTotal = filtered.Count;
        }

        int num = 0;
        foreach (var r in filtered)
            if (!r.IsFolder) r.RowNumber = ++num;

        Thumbnails.ResetGeneration();
        Rows = new ObservableCollection<RowItem>(filtered);
        ItemsText = displayTotal > filtered.Count
            ? $"{displayTotal:N0} items ({filtered.Count:N0} shown, refine with search)"
            : $"{displayTotal:N0} items";
    }

    public ThumbnailService Thumbnails { get; } = new();

    [RelayCommand]
    private void SetGalleryView() => IsGalleryView = true;

    [RelayCommand]
    private void SetListView() => IsGalleryView = false;

    [RelayCommand]
    private void ExpandAllTree()
    {
        foreach (var root in Roots)
            SetExpandedRecursive(root, true);
    }

    [RelayCommand]
    private void CollapseAllTree()
    {
        foreach (var root in Roots)
            SetExpandedRecursive(root, false);
    }

    private static void SetExpandedRecursive(TreeNode node, bool expanded)
    {
        if (node.Children.Count > 0)
            node.IsExpanded = expanded;
        foreach (var child in node.Children)
            SetExpandedRecursive(child, expanded);
    }

    partial void OnTreeFilterChanged(string value)
    {
        var query = value.Trim();
        foreach (var root in Roots)
            ApplyTreeFilterRecursive(root, query, isRoot: true);
    }

    private static bool ApplyTreeFilterRecursive(TreeNode node, string query, bool isRoot)
    {
        if (query.Length == 0)
        {
            node.IsVisible = true;
            foreach (var child in node.Children)
                ApplyTreeFilterRecursive(child, query, isRoot: false);
            return true;
        }

        bool selfMatch = node.Name.Contains(query, StringComparison.OrdinalIgnoreCase)
            || (!string.IsNullOrEmpty(node.Note) && node.Note.Contains(query, StringComparison.OrdinalIgnoreCase));
        bool childMatch = false;
        foreach (var child in node.Children)
        {
            if (ApplyTreeFilterRecursive(child, query, isRoot: false))
                childMatch = true;
        }
        node.IsVisible = isRoot || selfMatch || childMatch;
        if (childMatch && node.Children.Count > 0)
            node.IsExpanded = true;
        return selfMatch || childMatch;
    }

    partial void OnShowTypeColumnChanged(bool value) => SaveColumnLayout();
    partial void OnShowSizeColumnChanged(bool value) => SaveColumnLayout();
    partial void OnShowLocationColumnChanged(bool value) => SaveColumnLayout();
    partial void OnTypeColumnWidthChanged(double value) => SaveColumnLayout();
    partial void OnSizeColumnWidthChanged(double value) => SaveColumnLayout();
    partial void OnLocationColumnWidthChanged(double value) => SaveColumnLayout();

    [RelayCommand]
    private void ResetColumns()
    {
        ShowTypeColumn = true;
        ShowSizeColumn = true;
        ShowLocationColumn = true;
        TypeColumnWidth = 160;
        SizeColumnWidth = 90;
        LocationColumnWidth = 180;
    }

    private void SaveColumnLayout() => ColumnLayoutStore.Save(new ColumnLayout
    {
        ShowType = ShowTypeColumn,
        ShowSize = ShowSizeColumn,
        ShowLocation = ShowLocationColumn,
        TypeWidth = TypeColumnWidth,
        SizeWidth = SizeColumnWidth,
        LocationWidth = LocationColumnWidth,
    });

    [ObservableProperty]
    [NotifyCanExecuteChangedFor(nameof(BackCommand))]
    private bool _canGoBack;

    [ObservableProperty]
    [NotifyCanExecuteChangedFor(nameof(ForwardCommand))]
    private bool _canGoForward;

    public string LocationText => CurrentNode?.Path ?? string.Empty;

    public string NameHeader => Header("Name");
    public string TypeHeader => Header("Type");
    public string SizeHeader => Header("Size");
    public string LocationHeader => Header("Location");

    private string Header(string column) =>
        SortColumn == column ? $"{column}  {(SortDescending ? "▾" : "▴")}" : column;

    partial void OnSortColumnChanged(string value) => NotifyHeaders();

    partial void OnSortDescendingChanged(bool value) => NotifyHeaders();

    private void NotifyHeaders()
    {
        OnPropertyChanged(nameof(NameHeader));
        OnPropertyChanged(nameof(TypeHeader));
        OnPropertyChanged(nameof(SizeHeader));
        OnPropertyChanged(nameof(LocationHeader));
    }

    public bool HasIndex => _all.Count > 0;

    partial void OnCurrentNodeChanged(TreeNode? value) => OnPropertyChanged(nameof(LocationText));

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(HasUpdate), nameof(UpdateTip), nameof(UpdateBadgeText), nameof(UpdateMenuText))]
    private Update.UpdateInfo? _update;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(HasUpdate), nameof(HasStagedUpdate), nameof(UpdateTip), nameof(UpdateBadgeText), nameof(UpdateMenuText))]
    private Update.StagedUpdate? _stagedUpdate;

    public bool HasUpdate => Update is not null || StagedUpdate is not null;

    public bool HasStagedUpdate => StagedUpdate is not null;

    public string UpdateBadgeText => StagedUpdate is not null
        ? "Apply & Restart"
        : Update is { } u ? $"Update {u.Tag}" : string.Empty;

    public string UpdateMenuText => StagedUpdate is not null
        ? "Apply Update & Restart"
        : "_Download / Prepare Update";

    public string UpdateTip => StagedUpdate is { } s
        ? $"RageForge {s.Info.Tag} is downloaded and ready. Click to apply the update and restart."
        : Update is { } u
            ? $"RageForge {u.Tag} is available (you have v{RageForge.Gui.Update.Updater.CurrentVersion}). Click to download and stage the update."
            : string.Empty;

    public async Task CheckForUpdateAsync()
    {
        try
        {
            Update = await RageForge.Gui.Update.Updater.CheckAsync();
        }
        catch (Exception)
        {
            Update = null;
        }
    }

    private const int UpdateCheckCooldownTotalSeconds = 15;
    private CancellationTokenSource? _updateCooldownCts;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(CheckForUpdateMenuText))]
    [NotifyCanExecuteChangedFor(nameof(CheckForUpdateManualCommand))]
    private bool _isCheckingForUpdates;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(CheckForUpdateMenuText))]
    [NotifyCanExecuteChangedFor(nameof(CheckForUpdateManualCommand))]
    private int _updateCheckCooldownSeconds;

    public string CheckForUpdateMenuText => IsCheckingForUpdates
        ? "Checking for Updates..."
        : UpdateCheckCooldownSeconds > 0
            ? $"Check for _Updates ({UpdateCheckCooldownSeconds}s)"
            : "Check for _Updates";

    private bool CanCheckForUpdateManual() => !IsCheckingForUpdates && UpdateCheckCooldownSeconds <= 0;

    [RelayCommand(CanExecute = nameof(CanCheckForUpdateManual))]
    private async Task CheckForUpdateManualAsync()
    {
        if (!CanCheckForUpdateManual()) return;

        IsCheckingForUpdates = true;
        StartUpdateCheckCooldown();
        Status = "Checking for updates...";
        try
        {
            Update = await RageForge.Gui.Update.Updater.CheckAsync();
            Status = StagedUpdate is { } s
                ? $"Update {s.Info.Tag} is ready. Click 'Apply & Restart' when ready."
                : Update is { } u
                    ? $"Update available: {u.Tag} (click 'Update {u.Tag}' in toolbar to download)"
                    : $"Up to date (v{RageForge.Gui.Update.Updater.CurrentVersion}).";
        }
        catch (Exception ex)
        {
            Status = $"Update check failed: {ex.Message}";
        }
        finally
        {
            IsCheckingForUpdates = false;
        }
    }

    private void StartUpdateCheckCooldown()
    {
        _updateCooldownCts?.Cancel();
        _updateCooldownCts?.Dispose();
        var cts = new CancellationTokenSource();
        _updateCooldownCts = cts;
        UpdateCheckCooldownSeconds = UpdateCheckCooldownTotalSeconds;
        _ = RunUpdateCheckCooldownAsync(cts.Token);
    }

    private async Task RunUpdateCheckCooldownAsync(CancellationToken ct)
    {
        try
        {
            while (UpdateCheckCooldownSeconds > 0 && !ct.IsCancellationRequested)
            {
                await Task.Delay(1000, ct);
                UpdateCheckCooldownSeconds = Math.Max(0, UpdateCheckCooldownSeconds - 1);
            }
        }
        catch (OperationCanceledException)
        {
        }
    }

    [RelayCommand]
    private async Task InstallUpdateAsync()
    {
        if (StagedUpdate is { } ready)
        {
            RageForge.Gui.Update.Updater.LaunchStaged(ready);
            if (Avalonia.Application.Current?.ApplicationLifetime is Avalonia.Controls.ApplicationLifetimes.IClassicDesktopStyleApplicationLifetime desktop)
                desktop.Shutdown();
            return;
        }

        if (IsBusy) return;
        IsBusy = true;
        try
        {
            var u = Update ?? await RageForge.Gui.Update.Updater.CheckAsync();
            if (u is null)
            {
                if (RageForge.Gui.Update.Updater.FindGitRepoRoot() is { } gitRoot)
                {
                    u = new Update.UpdateInfo(RageForge.Gui.Update.Updater.CurrentVersion, "git-main", "", null, gitRoot);
                }
                else
                {
                    Status = $"Already up to date (v{RageForge.Gui.Update.Updater.CurrentVersion}).";
                    return;
                }
            }

            Update = u;
            var staged = await RageForge.Gui.Update.Updater.PrepareAsync(u, new Progress<string>(s => Status = s));
            if (staged is not null)
            {
                StagedUpdate = staged;
                Status = $"Update {u.Tag} prepared. Click 'Apply & Restart' when you want to install and restart.";
            }
        }
        catch (Exception ex)
        {
            Status = $"Update failed: {ex.Message}";
        }
        finally
        {
            IsBusy = false;
        }
    }

    [RelayCommand]
    private void OpenUpdatePage()
    {
        if (Update is not { } u) return;
        try
        {
            RageForge.Gui.Update.Updater.OpenReleasePage(u);
        }
        catch (Exception ex) when (ex is System.ComponentModel.Win32Exception or InvalidOperationException)
        {
            Status = $"Cannot open the release page: {ex.Message}";
        }
    }

    public string ThemeGlyph => IsDark ? "" : "";

    public string ThemeTip => IsDark ? "Switch to light theme" : "Switch to dark theme";

    [RelayCommand]
    private void ToggleTheme() => IsDark = !IsDark;

    partial void OnIsDarkChanged(bool value)
    {
        ApplyTheme(value);
        OnPropertyChanged(nameof(ThemeGlyph));
        OnPropertyChanged(nameof(ThemeTip));
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(ThemePath)!);
            File.WriteAllText(ThemePath, value ? "dark" : "light");
        }
        catch (IOException)
        {
        }
    }

    private static void ApplyTheme(bool dark)
    {
        if (Avalonia.Application.Current is { } app)
            app.RequestedThemeVariant = dark ? Avalonia.Styling.ThemeVariant.Dark : Avalonia.Styling.ThemeVariant.Light;
    }

    public Task<TextureCatalog> GetCatalogAsync()
    {
        var root = FolderPath;
        if (_catalogTask is null || _catalogRoot != root)
        {
            _catalogRoot = root;
            _catalogTask = Task.Run(() =>
            {
                try
                {
                    return Directory.Exists(root) ? TextureCatalog.Build(root) : new TextureCatalog();
                }
                catch (Exception)
                {
                    return new TextureCatalog();
                }
            });
        }
        return _catalogTask;
    }

    public async Task OpenGameFolderAsync(string folder)
    {
        FolderPath = folder;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(SettingsPath)!);
            await File.WriteAllTextAsync(SettingsPath, folder);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            CrashLog.Write("save settings", ex);
        }
        await InitializeAsync();
    }

    public async Task InitializeAsync()
    {
        try
        {
            await InitializeCoreAsync();
        }
        catch (Exception ex)
        {
            CrashLog.Write("open game folder", ex);
            Status = $"Cannot open the game folder: {ex.Message} (details in {CrashLog.PathName})";
        }
    }

    private async Task InitializeCoreAsync()
    {
        _back.Clear();
        _forward.Clear();
        UpdateHistory();
        _all = [];
        _byCategory = [];
        _byArchive = [];
        _catalogTask = null;
        foreach (var r in Roots)
        {
            r.Children.Clear();
            r.Count = -1;
        }

        if (!Directory.Exists(FolderPath))
        {
            Status = "Use File > Open game folder to start.";
            Navigate(_archivesRoot);
            FirstLaunchPromptRequested?.Invoke();
            return;
        }

        _archiveNodes.Clear();
        _folderDirs = new Dictionary<string, TreeNode>(StringComparer.OrdinalIgnoreCase);
        foreach (var file in RageForge.Core.Index.GameIndexer.FindFiles(FolderPath, "*.rpf")
                     .OrderBy(f => f, StringComparer.OrdinalIgnoreCase))
        {
            var rel = Path.GetRelativePath(FolderPath, file).Replace('\\', '/');
            int slash = rel.LastIndexOf('/');
            var parent = DirectoryNode(_folderDirs, slash < 0 ? string.Empty : rel[..slash]);
            ulong size = 0;
            try { size = (ulong)new FileInfo(file).Length; } catch { }
            var node = new TreeNode { Kind = NodeKind.Archive, Name = rel[(slash + 1)..], Archive = rel, Parent = parent, FileSize = size };
            parent.Children.Add(node);
            _archiveNodes.Add(node);
        }
        _archivesRoot.Count = _archiveNodes.Count;
        _archivesRoot.IsExpanded = true;
        Navigate(_archivesRoot);

        await LoadIndexAsync();
        _ = LoadTextureStoresAsync();
        if (_archiveNodes.Count > 0 && !HasIndex)
            IndexScanPromptRequested?.Invoke(_archiveNodes.Count);
    }

    private TreeNode DirectoryNode(Dictionary<string, TreeNode> dirs, string rel)
    {
        if (rel.Length == 0) return _archivesRoot;
        if (dirs.TryGetValue(rel, out var existing)) return existing;
        int slash = rel.LastIndexOf('/');
        var parent = DirectoryNode(dirs, slash < 0 ? string.Empty : rel[..slash]);
        var node = new TreeNode { Kind = NodeKind.Directory, Name = rel[(slash + 1)..], Parent = parent };
        int at = parent.Children.TakeWhile(c => c.Kind == NodeKind.Directory && string.Compare(c.Name, node.Name, StringComparison.OrdinalIgnoreCase) < 0).Count();
        parent.Children.Insert(at, node);
        dirs[rel] = node;
        return node;
    }

    private async Task LoadTextureStoresAsync()
    {
        var task = GetCatalogAsync();
        TextureCatalog catalog;
        try
        {
            catalog = await task;
        }
        catch (Exception ex)
        {
            CrashLog.Write("texture stores", ex);
            Status = $"Cannot read the texture stores: {ex.Message} (details in {CrashLog.PathName})";
            return;
        }
        if (task != _catalogTask) return;
        _stores = [.. catalog.Stores];
        foreach (var s in catalog.Stores.OrderBy(s => s.Path, StringComparer.OrdinalIgnoreCase))
        {
            var rel = Path.GetRelativePath(FolderPath, s.Path).Replace('\\', '/');
            int slash = rel.LastIndexOf('/');
            var parent = DirectoryNode(_folderDirs, slash < 0 ? string.Empty : rel[..slash]);
            ulong size = 0;
            try { size = (ulong)new FileInfo(s.Path).Length; } catch { }
            var node = new TreeNode
            {
                Kind = NodeKind.TextureStore,
                Name = rel[(slash + 1)..],
                Store = s,
                Parent = parent,
                Count = s.Textures.Count,
                FileSize = size,
            };
            parent.Children.Add(node);
        }
        if (!string.IsNullOrWhiteSpace(TreeFilter))
            OnTreeFilterChanged(TreeFilter);
        ApplyNotesToTree();
        Favorites.Refresh();
        if (CurrentNode == _archivesRoot || CurrentNode?.Kind == NodeKind.Directory)
            Refresh();
    }

    [RelayCommand]
    private async Task LoadIndexAsync()
    {
        var root = FolderPath;
        if (!Directory.Exists(root)) return;
        IsBusy = true;
        Status = "Loading index...";
        try
        {
            var all = await Task.Run(() => GameIndexer.LoadCached(root, GameIndexer.DefaultIndexDir));
            if (root != FolderPath) return;
            await SetIndexAsync(all);
            Status = all.Count == 0
                ? "No index for this folder yet. Use Index > Build index (one-time scan, cached per archive)."
                : $"Index loaded: {all.Count:N0} entries found by scanning (tables of contents are encrypted and not decrypted; names come from resource data or are generated).";
        }
        catch (Exception ex)
        {
            Status = $"Cannot load the index: {ex.Message}";
        }
        finally
        {
            IsBusy = false;
        }
    }

    [RelayCommand]
    private async Task BuildIndexAsync()
    {
        var root = FolderPath;
        if (!Directory.Exists(root))
        {
            Status = "Open the game folder first.";
            return;
        }
        IsBusy = true;
        using var cts = _indexCts = new CancellationTokenSource();
        try
        {
            var progress = new Progress<string>(s => Status = s);
            var all = await Task.Run(() => GameIndexer.IndexGame(root, GameIndexer.DefaultIndexDir, progress, cts.Token), cts.Token);
            if (root != FolderPath) return;
            await SetIndexAsync(all);
            Status = $"Index ready: {all.Count:N0} entries found by scanning (tables of contents are encrypted and not decrypted; names come from resource data or are generated).";
        }
        catch (OperationCanceledException)
        {
            Status = "Indexing cancelled. Finished archives stay cached.";
        }
        catch (Exception ex)
        {
            Status = $"Indexing failed: {ex.Message}";
        }
        finally
        {
            _indexCts = null;
            IsBusy = false;
        }
    }

    [RelayCommand]
    private void CancelIndex() => _indexCts?.Cancel();

    private async Task SetIndexAsync(List<IndexEntry> all)
    {
        var (byCat, byArc) = await Task.Run(() =>
        {
            var c = all.GroupBy(e => e.Category).ToDictionary(g => g.Key, g => g.ToList());
            var a = all.GroupBy(e => (e.Archive, e.Category)).ToDictionary(g => g.Key, g => g.ToList());
            return (c, a);
        });
        _all = all;
        _byCategory = byCat;
        _byArchive = byArc;
        OnPropertyChanged(nameof(HasIndex));
        World.Refresh();

        _categoriesRoot.Children.Clear();
        foreach (var (cat, list) in byCat.OrderBy(k => k.Key))
            _categoriesRoot.Children.Add(new TreeNode { Kind = NodeKind.Category, Name = Categorizer.Label(cat), Category = cat, Parent = _categoriesRoot, Count = list.Count });
        _categoriesRoot.Count = all.Count > 0 ? all.Count : -1;
        _categoriesRoot.IsExpanded = all.Count > 0;

        var perArchive = byArc.GroupBy(k => k.Key.Item1).ToDictionary(g => g.Key, g => g.OrderBy(k => k.Key.Item2).ToList());
        foreach (var arc in _archiveNodes)
        {
            arc.Children.Clear();
            if (arc.Archive is null || !perArchive.TryGetValue(arc.Archive, out var groups))
            {
                arc.Count = -1;
                continue;
            }
            foreach (var g in groups)
                arc.Children.Add(new TreeNode { Kind = NodeKind.ArchiveCategory, Name = Categorizer.Label(g.Key.Item2), Category = g.Key.Item2, Archive = arc.Archive, Parent = arc, Count = g.Value.Count });
            arc.Count = groups.Sum(g => g.Value.Count);
        }

        if (all.Count > 0 && CurrentNode == _archivesRoot)
            Navigate(_categoriesRoot, record: false);
        else
            Refresh();
        ApplyNotesToTree();
        Favorites.Refresh();
    }

    public const string EncryptedTocNotice =
        "The archive's table of contents is encrypted and RageForge does not decrypt it. Entries were located by scanning for compressed data: archive paths and file names from the table of contents are not available. Displayed names come from data inside each resource, or are generated.";

    partial void OnSelectedTreeNodeChanged(TreeNode? value)
    {
        if (!_navigating && value is not null && value != CurrentNode)
            Navigate(value);
        if (value is { Kind: NodeKind.Archive })
            Status = $"{value.Name}: {EncryptedTocNotice}";
    }

    public void Navigate(TreeNode node, bool record = true)
    {
        Navigate(node, record, autoRefresh: true);
    }

    public void Navigate(TreeNode node, bool record, bool autoRefresh)
    {
        if (record && CurrentNode is { } cur && cur != node)
        {
            _back.Push(cur);
            _forward.Clear();
        }
        _navigating = true;
        try
        {
            CurrentNode = node;
            for (var p = node.Parent; p is not null; p = p.Parent)
                p.IsExpanded = true;
            SelectedTreeNode = node.Kind == NodeKind.Search ? null : node;
        }
        finally
        {
            _navigating = false;
        }
        UpdateHistory();
        _selectedExtensionFilter = AllExtensionsKey;
        _silentSearch = true;
        if (node.Kind != NodeKind.Search)
            SearchText = string.Empty;
        _silentSearch = false;
        if (node.Kind == NodeKind.TextureStore || node.Category == AssetCategory.TextureDicts)
            IsGalleryView = true;
        else if (node.Category is AssetCategory.Audio or AssetCategory.Video or AssetCategory.Configs or AssetCategory.UiText or AssetCategory.Shaders)
            IsGalleryView = false;
        if (autoRefresh)
            Refresh();
    }

    public async Task<RowItem?> RevealInArchiveAsync(RowItem? row)
    {
        if (row is null || (row.Entry is null && row.Store is null))
            return null;

        TreeNode? FindNode(TreeNode root, Func<TreeNode, bool> predicate)
        {
            if (predicate(root)) return root;
            foreach (var c in root.Children)
                if (FindNode(c, predicate) is { } match)
                    return match;
            return null;
        }

        TreeNode? target = null;
        if (row.Entry is { } entry)
        {
            var arcNode = FindNode(_archivesRoot, n => n.Kind == NodeKind.Archive && string.Equals(n.Archive, entry.Archive, StringComparison.OrdinalIgnoreCase));
            if (arcNode is not null)
            {
                target = arcNode.Children.FirstOrDefault(c => c.Kind == NodeKind.ArchiveCategory && c.Category == entry.Category)
                    ?? arcNode;
            }
        }
        else if (row.Store is { } store)
        {
            target = FindNode(_archivesRoot, n => n.Kind == NodeKind.TextureStore && string.Equals(n.Store?.Path, store.Path, StringComparison.OrdinalIgnoreCase));
        }

        if (target is null)
        {
            Status = "Could not locate this item in the archive tree.";
            return null;
        }

        IsExplorerMode = true;
        Navigate(target, record: true, autoRefresh: false);
        await RefreshRowsAsync(debounce: false);

        var targetKey = row.FavoriteKey ?? FavoritesStore.KeyOf(row, FolderPath);
        var match = Rows.FirstOrDefault(r => string.Equals(r.FavoriteKey, targetKey, StringComparison.Ordinal))
            ?? (row.Entry is { } e ? Rows.FirstOrDefault(r => r.Entry == e) : null);
        if (match is not null)
        {
            SelectedRow = match;
            Status = $"Revealed in {target.Archive ?? target.Name} (showing all {Rows.Count:N0} items).";
        }
        return match;
    }

    private void UpdateHistory()
    {
        CanGoBack = _back.Count > 0;
        CanGoForward = _forward.Count > 0;
    }

    [RelayCommand(CanExecute = nameof(CanGoBack))]
    private void Back()
    {
        if (_back.Count == 0 || CurrentNode is null) return;
        _forward.Push(CurrentNode);
        Navigate(_back.Pop(), record: false);
    }

    [RelayCommand(CanExecute = nameof(CanGoForward))]
    private void Forward()
    {
        if (_forward.Count == 0 || CurrentNode is null) return;
        _back.Push(CurrentNode);
        Navigate(_forward.Pop(), record: false);
    }

    [RelayCommand]
    private void Up()
    {
        if (CurrentNode?.Parent is { } p)
            Navigate(p);
    }

    [RelayCommand]
    private void GlobalSearch()
    {
        var q = SearchText.Trim();
        if (q.Length == 0) return;
        if (!HasIndex)
        {
            Status = "Global search needs the index (Index > Load or Build).";
            return;
        }
        Navigate(new TreeNode { Kind = NodeKind.Search, Name = $"Search \"{q}\"", Query = q });
    }

    [RelayCommand]
    private void SortBy(string column)
    {
        if (SortColumn == column)
            SortDescending = !SortDescending;
        else
        {
            SortColumn = column;
            SortDescending = false;
        }
        Refresh();
    }

    partial void OnSearchTextChanged(string value)
    {
        if (!_silentSearch && CurrentNode?.Kind != NodeKind.Search)
            _ = RefreshRowsAsync(debounce: true);
    }

    [RelayCommand]
    private void Refresh() => _ = RefreshRowsAsync(debounce: false);

    private async Task RefreshRowsAsync(bool debounce)
    {
        _rowsCts?.Cancel();
        _rowsCts?.Dispose();
        var cts = _rowsCts = new CancellationTokenSource();
        var node = CurrentNode;
        if (node is null) return;
        var filter = node.Kind == NodeKind.Search ? string.Empty : SearchText.Trim();
        var column = SortColumn;
        bool desc = SortDescending;
        var folders = node.Children.ToList();

        List<RowItem> rows;
        int total;
        try
        {
            if (debounce)
                await Task.Delay(180, cts.Token);
            (rows, total) = await Task.Run(() => BuildRows(node, folders, filter, column, desc, cts.Token), cts.Token);
        }
        catch (OperationCanceledException)
        {
            return;
        }
        if (cts.IsCancellationRequested || node != CurrentNode) return;

        _unfilteredRows = rows;
        _unfilteredTotal = total;
        UpdateExtensionFilters();
        ApplyExtensionFilter();
        if (node.Kind == NodeKind.Archive && node.Children.Count == 0)
            Status = "Build the index (Index > Build index) to browse this archive.";
    }

    private List<IndexEntry> EntriesOf(TreeNode node) => node.Kind switch
    {
        NodeKind.Category when node.Category is { } c => _byCategory.GetValueOrDefault(c) ?? [],
        NodeKind.ArchiveCategory when node.Category is { } c && node.Archive is { } a => _byArchive.GetValueOrDefault((a, c)) ?? [],
        _ => [],
    };

    private (List<RowItem>, int) BuildRows(TreeNode node, List<TreeNode> folders, string filter, string column, bool desc, CancellationToken ct)
    {
        bool Match(string name) => filter.Length == 0 || name.Contains(filter, StringComparison.OrdinalIgnoreCase);

        var folderRows = folders.Where(f => Match(f.Name)).Select(f => AnnotateFavorite(RowItem.ForFolder(f))).ToList();
        Comparison<RowItem> rowCmp = column switch
        {
            "Type" => (a, b) => string.Compare(a.Type, b.Type, StringComparison.OrdinalIgnoreCase),
            "Size" => (a, b) => a.Size.CompareTo(b.Size),
            "Location" => (a, b) => string.Compare(a.Location, b.Location, StringComparison.OrdinalIgnoreCase),
            _ => (a, b) => string.Compare(a.Name, b.Name, StringComparison.OrdinalIgnoreCase),
        };
        Comparison<RowItem> rowOrder = desc ? (a, b) => rowCmp(b, a) : rowCmp;
        folderRows.Sort(rowOrder);
        int room = Math.Max(0, MaxRows - folderRows.Count);

        if (node.Kind == NodeKind.FavoritesRoot)
        {
            var favRows = Favorites.BuildRows(filter, "All", column, desc);
            return (favRows.Take(MaxRows).ToList(), favRows.Count);
        }

        if (node.Kind == NodeKind.TextureStore && node.Store is { } store)
        {
            var textures = store.Textures
                .Where(t => Match(t.HashHex) || Match(t.FormatName) || Match(HashNamesStore.TryGet(t.HashHex) ?? string.Empty))
                .Select(t => AnnotateFavorite(RowItem.ForTexture(store, t, FolderPath)))
                .ToList();
            ct.ThrowIfCancellationRequested();
            textures.Sort(rowOrder);
            int totalTex = folderRows.Count + textures.Count;
            folderRows.AddRange(textures.Take(room));
            return (folderRows, totalTex);
        }

        var source = node.Kind == NodeKind.Search ? _all : EntriesOf(node);
        var needle = node.Kind == NodeKind.Search ? node.Query ?? string.Empty : filter;
        var matched = new List<IndexEntry>();
        for (int i = 0; i < source.Count; i++)
        {
            if ((i & 0xFFFF) == 0) ct.ThrowIfCancellationRequested();
            var e = source[i];
            if (needle.Length == 0 || e.Name.Contains(needle, StringComparison.OrdinalIgnoreCase)
                || (FavoritesStore.TryGet(FavoritesStore.KeyOf(e))?.Label.Contains(needle, StringComparison.OrdinalIgnoreCase) ?? false)
                || (FavoritesStore.GetLabel(FavoritesStore.KeyOf(e))?.Contains(needle, StringComparison.OrdinalIgnoreCase) ?? false))
                matched.Add(e);
        }
        int total = folderRows.Count + matched.Count;

        IEnumerable<IndexEntry> ordered;
        if (column == "Type")
        {
            var keys = new string[matched.Count];
            for (int i = 0; i < keys.Length; i++) keys[i] = RowItem.TypeOf(matched[i]);
            var arr = matched.ToArray();
            Array.Sort(keys, arr, StringComparer.OrdinalIgnoreCase);
            ordered = desc ? arr.Reverse() : arr;
        }
        else
        {
            Comparison<IndexEntry> cmp = column switch
            {
                "Size" => (a, b) => a.Size.CompareTo(b.Size),
                "Location" => (a, b) => string.Compare(a.Archive, b.Archive, StringComparison.OrdinalIgnoreCase) is var c and not 0 ? c : a.Offset.CompareTo(b.Offset),
                _ => (a, b) => string.Compare(a.Name, b.Name, StringComparison.OrdinalIgnoreCase) is var c and not 0 ? c : string.CompareOrdinal(a.Tag, b.Tag),
            };
            matched.Sort(desc ? (a, b) => cmp(b, a) : cmp);
            ordered = matched;
        }
        ct.ThrowIfCancellationRequested();

        folderRows.AddRange(ordered.Take(room).Select(e => AnnotateFavorite(RowItem.ForEntry(e))));
        return (folderRows, total);
    }

    public static string? CategoryKeyOf(RowItem row) =>
        row.Entry is { } e ? e.Category.ToString()
        : row.Texture is not null ? TagVisibilitySettings.TexturesCategoryKey
        : row.IsFolder ? TagVisibilitySettings.FoldersCategoryKey
        : null;

    public HashSet<string>? GetKeysForCategory(string? categoryKey)
    {
        if (string.IsNullOrEmpty(categoryKey))
            return null;

        var keys = new HashSet<string>(StringComparer.Ordinal);
        if (categoryKey.Equals(TagVisibilitySettings.TexturesCategoryKey, StringComparison.OrdinalIgnoreCase))
        {
            foreach (var store in _stores)
                foreach (var t in store.Textures)
                    keys.Add(FavoritesStore.KeyOf(store, t, FolderPath));
            return keys;
        }

        if (categoryKey.Equals(TagVisibilitySettings.FoldersCategoryKey, StringComparison.OrdinalIgnoreCase))
        {
            void CollectFolders(TreeNode n)
            {
                keys.Add(n.Path);
                foreach (var c in n.Children)
                    CollectFolders(c);
            }
            foreach (var root in Roots)
                CollectFolders(root);
            return keys;
        }

        if (Enum.TryParse<AssetCategory>(categoryKey, ignoreCase: true, out var cat))
        {
            foreach (var e in _all)
                if (e.Category == cat)
                    keys.Add(FavoritesStore.KeyOf(e));
        }
        return keys;
    }

    private RowItem AnnotateFavorite(RowItem row)
    {
        var catKey = CategoryKeyOf(row);
        bool catEnabled = catKey is null || TagVisibility.IsCategoryEnabled(catKey);
        bool showNames = TagVisibility.ShowCustomNames && catEnabled;
        bool showColors = TagVisibility.ShowColorTags && catEnabled;

        var annotated = row;
        if (FavoritesStore.TryGet(row.FavoriteKey) is { } fav)
            annotated = row.WithFavorite(showNames ? fav : fav with { Label = row.Name });
        else if (showNames && FavoritesStore.GetLabel(row.FavoriteKey) is { } lbl)
            annotated = row.WithCustomLabel(lbl);

        return showColors && FavoritesStore.GetColor(annotated.FavoriteKey) is { } col
            ? annotated.WithTagColor(col)
            : annotated;
    }

    public void Open(RowItem? row, IReadOnlyList<RowItem>? siblingSource = null)
    {
        if (row is null) return;
        if (row.Folder is { } f)
        {
            Navigate(f);
            return;
        }
        if (row.Entry is null && row.Texture is null)
        {
            Status = "Load the index or open the matching game folder to preview this favorite.";
            return;
        }
        if (row.Entry?.Kind == ResourceKind.Audio)
            AudioPreview.Stop();
        var source = siblingSource ?? Rows;
        var siblings = source.Where(r => !r.IsFolder && (r.Entry is not null || r.Texture is not null)).ToList();
        int index = siblings.IndexOf(row);
        var vm = new PreviewViewModel(row, FolderPath, GetCatalogAsync, ModelEntries, siblings, index, FavoritesStore);
        ViewerRequested?.Invoke(vm);
        _ = vm.LoadAsync();
    }

    public void SetCustomLabel(RowItem row, string? label)
    {
        var key = FavoritesStore.KeyOf(row, FolderPath);
        if (string.IsNullOrEmpty(key)) return;
        var clean = string.IsNullOrWhiteSpace(label) || label.Trim().Equals(row.Name, StringComparison.Ordinal) ? null : label.Trim();
        if (clean is not null)
        {
            int next = FavoritesStore.NextNumberForBase(clean, new HashSet<string>(StringComparer.Ordinal) { key });
            if (next > 1)
                clean = $"{clean} ({next})";
        }
        ApplyLabelsAndColorsCore([row], [(key, clean)], null, touchedFolders: false);
        Status = clean is null ? $"Cleared custom name for {row.Name}" : $"Renamed {row.Name} -> {clean}";
    }

    public void BatchSetCustomLabels(IReadOnlyList<RowItem> rows, string? baseName)
    {
        if (rows.Count == 0) return;
        _suppressFavoritesRefresh = true;
        try
        {
            var (pairs, count, start, cleanBase, touchedFolders) = BuildRenameUpdates(rows, baseName, forceNumberSingle: false);
            if (count == 0) return;
            ApplyLabelsAndColorsCore(rows, pairs, null, touchedFolders);
            Status = cleanBase is null
                ? $"Cleared custom names for {count:N0} items."
                : count == 1 && start == 1
                    ? $"Renamed -> {cleanBase}"
                    : $"Renamed {count:N0} items as '{cleanBase} ({start}..{start + count - 1})'.";
        }
        finally
        {
            _suppressFavoritesRefresh = false;
        }
    }

    public void BatchSetColor(IReadOnlyList<RowItem> rows, string? hexColor)
    {
        if (rows.Count == 0) return;
        var clean = string.IsNullOrWhiteSpace(hexColor) ? null : hexColor.Trim();
        var (pairs, touchedFolders) = BuildColorUpdates(rows, clean);
        if (pairs.Count == 0) return;
        ApplyLabelsAndColorsCore(rows, null, pairs, touchedFolders);
        Status = clean is null
            ? $"Cleared color on {pairs.Count:N0} item(s)."
            : $"Applied color to {pairs.Count:N0} item(s).";
    }

    public void ApplyPreset(IReadOnlyList<RowItem> rows, TagPreset preset)
    {
        if (rows.Count == 0) return;
        _suppressFavoritesRefresh = true;
        try
        {
            List<(string Key, string? Label)>? labelPairs = null;
            List<(string Key, string? HexColor)>? colorPairs = null;
            bool touchedFolders = false;

            if (!string.IsNullOrWhiteSpace(preset.RenamePattern))
            {
                var (pairs, _, _, _, folders) = BuildRenameUpdates(rows, preset.RenamePattern, forceNumberSingle: false);
                labelPairs = pairs;
                touchedFolders |= folders;
            }
            if (preset.ColorHex == PresetStore.ClearColorToken)
            {
                var (pairs, folders) = BuildColorUpdates(rows, null);
                colorPairs = pairs;
                touchedFolders |= folders;
            }
            else if (!string.IsNullOrEmpty(preset.ColorHex))
            {
                var (pairs, folders) = BuildColorUpdates(rows, preset.ColorHex);
                colorPairs = pairs;
                touchedFolders |= folders;
            }

            ApplyLabelsAndColorsCore(rows, labelPairs, colorPairs, touchedFolders);
            Status = $"Applied preset '{preset.Name}' to {rows.Count} item(s).";
        }
        finally
        {
            _suppressFavoritesRefresh = false;
        }
    }

    private (List<(string Key, string? Label)> Pairs, int Count, int Start, string? CleanBase, bool TouchedFolders)
        BuildRenameUpdates(IReadOnlyList<RowItem> rows, string? baseName, bool forceNumberSingle)
    {
        var ordered = rows.OrderBy(r => Rows.IndexOf(r)).ToList();
        var cleanBase = string.IsNullOrWhiteSpace(baseName) ? null : baseName.Trim();

        var excludeKeys = new HashSet<string>(StringComparer.Ordinal);
        foreach (var row in ordered)
        {
            var key = row.Folder is { } folder ? folder.Path : FavoritesStore.KeyOf(row, FolderPath);
            if (!string.IsNullOrEmpty(key))
                excludeKeys.Add(key);
        }

        int start = cleanBase is null ? 1 : FavoritesStore.NextNumberForBase(cleanBase, excludeKeys);
        var pairs = new List<(string Key, string? Label)>(ordered.Count);
        int count = 0;
        bool touchedFolders = false;

        foreach (var row in ordered)
        {
            int num = start + count;
            string? targetLabel = cleanBase is null
                ? null
                : (ordered.Count == 1 && !forceNumberSingle && num == 1 ? cleanBase : $"{cleanBase} ({num})");

            if (row.Folder is { } folder)
            {
                count++;
                touchedFolders = true;
                FavoritesStore.SetNote(folder.Path, targetLabel);
                folder.Note = TagVisibility.ShowCustomNames && TagVisibility.IsCategoryEnabled(TagVisibilitySettings.FoldersCategoryKey)
                    ? FavoritesStore.GetNote(folder.Path)
                    : null;
                continue;
            }
            var key = FavoritesStore.KeyOf(row, FolderPath);
            if (string.IsNullOrEmpty(key)) continue;
            count++;
            pairs.Add((key, targetLabel));
        }

        return (pairs, count, start, cleanBase, touchedFolders);
    }

    private (List<(string Key, string? HexColor)> Pairs, bool TouchedFolders) BuildColorUpdates(IReadOnlyList<RowItem> rows, string? cleanHex)
    {
        var pairs = new List<(string Key, string? HexColor)>(rows.Count);
        bool touchedFolders = false;
        foreach (var row in rows)
        {
            var key = row.Folder is { } folder ? folder.Path : FavoritesStore.KeyOf(row, FolderPath);
            if (row.Folder is not null) touchedFolders = true;
            if (!string.IsNullOrEmpty(key))
                pairs.Add((key, cleanHex));
        }
        return (pairs, touchedFolders);
    }

    private void ApplyLabelsAndColorsCore(
        IReadOnlyList<RowItem> targetRows,
        IReadOnlyList<(string Key, string? Label)>? labelPairs,
        IReadOnlyList<(string Key, string? HexColor)>? colorPairs,
        bool touchedFolders)
    {
        var affectedKeys = new HashSet<string>(StringComparer.Ordinal);
        foreach (var row in targetRows)
        {
            var key = row.Folder is { } folder ? folder.Path : FavoritesStore.KeyOf(row, FolderPath);
            if (!string.IsNullOrEmpty(key))
                affectedKeys.Add(key);
        }

        _suppressFavoritesRefresh = true;
        try
        {
            FavoritesStore.SetLabelsAndColorsBatch(labelPairs, colorPairs);
        }
        finally
        {
            _suppressFavoritesRefresh = false;
        }

        _favoritesRoot.Count = FavoritesStore.Count;
        RefreshRowTagsInPlace(affectedKeys, touchedFolders);
    }

    private void RefreshRowTagsInPlace(IReadOnlySet<string> affectedKeys, bool touchedFolders)
    {
        if (affectedKeys.Count == 0) return;

        void UpdateRow(RowItem row)
        {
            var key = row.Folder is { } f ? f.Path : row.FavoriteKey;
            if (string.IsNullOrEmpty(key) || !affectedKeys.Contains(key))
                return;

            var catKey = CategoryKeyOf(row);
            bool catEnabled = catKey is null || TagVisibility.IsCategoryEnabled(catKey);
            bool showNames = TagVisibility.ShowCustomNames && catEnabled;
            bool showColors = TagVisibility.ShowColorTags && catEnabled;

            if (row.Folder is { } folder)
            {
                row.FavoriteLabel = showNames ? FavoritesStore.GetNote(folder.Path) : null;
            }
            else if (FavoritesStore.TryGet(key) is { } fav)
            {
                row.IsFavorite = true;
                row.FavoriteLabel = showNames ? fav.Label : null;
            }
            else
            {
                row.FavoriteLabel = showNames ? FavoritesStore.GetLabel(key) : null;
            }

            row.TagColor = showColors ? FavoritesStore.GetColor(key) : null;
        }

        foreach (var r in Rows)
            UpdateRow(r);
        foreach (var r in _unfilteredRows)
            UpdateRow(r);
        AudioLibrary.RefreshTagsInPlace();
        Radio.RefreshTagsInPlace();
        if (touchedFolders)
            ApplyNotesToTree();
        if (IsFavoritesMode)
            Favorites.Refresh();
    }

    public void SetFavorite(RowItem row, string label)
    {
        var key = FavoritesStore.KeyOf(row, FolderPath);
        if (string.IsNullOrEmpty(key)) return;
        var finalLabel = string.IsNullOrWhiteSpace(label) ? row.Name : label.Trim();
        FavoritesStore.Set(new FavoriteEntry(key, finalLabel, row.Name, row.Type, row.Size, row.Location));
        Status = $"Saved favorite: {finalLabel}";
    }

    public void RemoveFavorite(RowItem row)
    {
        var key = FavoritesStore.KeyOf(row, FolderPath);
        if (FavoritesStore.Remove(key))
            Status = $"Removed favorite: {row.FavoriteLabel ?? row.Name}";
    }

    private ModelLookup? _modelEntries;
    private List<IndexEntry>? _modelEntriesSource;
    private readonly Lock _modelEntriesGate = new();

    public ModelLookup ModelEntries()
    {
        lock (_modelEntriesGate)
        {
            var source = _all;
            if (_modelEntries is { } cached && ReferenceEquals(_modelEntriesSource, source))
                return cached;
            var map = ModelLookup.Build(source);
            _modelEntries = map;
            _modelEntriesSource = source;
            return map;
        }
    }

    public void OpenByName(string name)
    {
        var hit = _all.FirstOrDefault(e => e.Name.Equals(name, StringComparison.OrdinalIgnoreCase) && Categorizer.IsModel(e.Category))
            ?? _all.FirstOrDefault(e => e.Name.Equals(name, StringComparison.OrdinalIgnoreCase));
        if (hit is null)
        {
            Status = $"'{name}' is not in the index.";
            return;
        }
        Open(RowItem.ForEntry(hit));
    }

    public void ShowProperties(RowItem? row)
    {
        if (row?.Folder is not { Kind: NodeKind.Archive, Archive: { } rel }) return;
        try
        {
            var a = ArchiveEntry.FromFile(Path.Combine(FolderPath, rel), FolderPath);
            int indexed = row.Folder.Count;
            var text =
                $"Archive        {a.RelativePath}\n" +
                $"Size           {RowItem.FormatSize((ulong)new FileInfo(a.FullPath).Length)}\n" +
                $"Entries (TOC)  {a.Count:N0}\n" +
                $"Indexed        {(indexed >= 0 ? indexed.ToString("N0") : "not indexed")}\n" +
                $"Shape          {a.ShapeText}\n" +
                $"Key id         {a.KeyIdHex}\n" +
                $"TOC hash       {a.TocHashHex}\n" +
                $"TOC end        0x{a.TocEnd:x}\n" +
                $"Names size     {a.NamesSize:N0}\n" +
                $"Layout ok      {a.LayoutOk}\n" +
                $"TOC            encrypted";
            var vm = new PreviewViewModel(row, FolderPath, GetCatalogAsync);
            vm.ShowText("Archive properties", text);
            ViewerRequested?.Invoke(vm);
        }
        catch (Exception ex)
        {
            Status = $"Cannot read archive header: {ex.Message}";
        }
    }

    public void LoadHashNames(string filePath)
    {
        try
        {
            var (added, total) = HashNamesStore.ImportFile(filePath);
            Refresh();
            Favorites.Refresh();
            Status = $"Loaded {added:N0} hash name(s) from {Path.GetFileName(filePath)} ({total:N0} total).";
        }
        catch (Exception ex)
        {
            Status = $"Failed to load hash names: {ex.Message}";
        }
    }

    public async Task BatchExportConvertedAsync(List<RowItem> rows, string outDir)
    {
        var files = rows.Where(r => !r.IsFolder).ToList();
        if (files.Count == 0)
        {
            Status = "Select one or more files to export.";
            return;
        }
        IsBusy = true;
        int ok = 0, failed = 0;
        var root = FolderPath;
        bool needsCatalog = files.Any(r => r.Entry is { } e && Categorizer.IsModel(e.Category));
        TextureCatalog? catalog = needsCatalog ? await GetCatalogAsync() : null;
        IProgress<string> progress = new Progress<string>(s => Status = s);
        try
        {
            await Task.Run(() =>
            {
                Directory.CreateDirectory(outDir);
                for (int idx = 0; idx < files.Count; idx++)
                {
                    var r = files[idx];
                    try
                    {
                        if (r.Texture is { } t && r.Store is { } s)
                        {
                            var d = TtpfDecoder.Decode(s, t);
                            var stem = SafeName(HashNamesStore.TryGet(t.HashHex) ?? t.HashHex);
                            Png.Write(Path.Combine(outDir, stem + ".png"), d.Rgba, d.Width, d.Height);
                            ok++;
                        }
                        else if (r.Entry is { } e)
                        {
                            var archivePath = Path.Combine(root, e.Archive);
                            var stem = SafeName(e.Display);

                            if (e.Kind == ResourceKind.Audio)
                            {
                                var data = RageResource.ReadAll(archivePath, e.ToCarved());
                                var tracks = AwcDecoder.Decode(data);
                                if (tracks.Count > 0)
                                {
                                    for (int ti = 0; ti < tracks.Count; ti++)
                                    {
                                        var name = tracks.Count == 1 ? $"{stem}.wav" : $"{stem}_track{ti:D2}.wav";
                                        using var fs = File.Create(Path.Combine(outDir, name));
                                        AwcDecoder.WriteWav(fs, tracks[ti]);
                                        ok++;
                                    }
                                }
                                else
                                {
                                    File.WriteAllBytes(Path.Combine(outDir, AppendExtensionIfMissing(stem, ".awc")), data);
                                    ok++;
                                }
                            }
                            else if (Categorizer.IsModel(e.Category))
                            {
                                var res = RageResource.Load(archivePath, e.ToCarved(), withGfx: true);
                                var meshes = Drawable.ExtractMeshes(res, catalog);
                                if (meshes.Count > 0)
                                {
                                    GltfExport.WriteGlb(meshes, Path.Combine(outDir, stem + ".glb"));
                                }
                                else
                                {
                                    var data = RageResource.ReadAll(archivePath, e.ToCarved());
                                    File.WriteAllBytes(Path.Combine(outDir, AppendExtensionIfMissing(stem, RawExtension(e))), data);
                                }
                                ok++;
                            }
                            else
                            {
                                var data = RageResource.ReadAll(archivePath, e.ToCarved());
                                File.WriteAllBytes(Path.Combine(outDir, AppendExtensionIfMissing(stem, RawExtension(e))), data);
                                ok++;
                            }
                        }
                    }
                    catch
                    {
                        failed++;
                    }
                    if ((idx + 1) % 25 == 0 || idx + 1 == files.Count)
                        progress.Report($"Batch exporting... {idx + 1:N0}/{files.Count:N0} ({ok:N0} exported, {failed:N0} failed)");
                }
            });
            Status = $"Batch exported {ok:N0} file(s) to {outDir}" + (failed > 0 ? $" ({failed:N0} failed)" : string.Empty);
        }
        finally
        {
            IsBusy = false;
        }
    }

    private static string AppendExtensionIfMissing(string stem, string ext) =>
        stem.EndsWith(ext, StringComparison.OrdinalIgnoreCase) ? stem : stem + ext;

    public async Task ExtractRawAsync(IReadOnlyList<RowItem> rows, string outDir)
    {
        var files = rows.Where(r => !r.IsFolder).ToList();
        if (files.Count == 0)
        {
            Status = "Select one or more files to extract.";
            return;
        }
        IsBusy = true;
        int ok = 0, failed = 0;
        var root = FolderPath;
        try
        {
            await Task.Run(() =>
            {
                foreach (var r in files)
                {
                    try
                    {
                        if (r.Entry is { } e)
                        {
                            var data = RageResource.ReadAll(Path.Combine(root, e.Archive), e.ToCarved());
                            File.WriteAllBytes(Path.Combine(outDir, SafeName(e.Display) + RawExtension(e)), data);
                        }
                        else if (r.Texture is { } t && r.Store is { } s)
                        {
                            var d = TtpfDecoder.Decode(s, t);
                            Png.Write(Path.Combine(outDir, t.HashHex + ".png"), d.Rgba, d.Width, d.Height);
                        }
                        ok++;
                    }
                    catch
                    {
                        failed++;
                    }
                }
            });
            Status = $"Extracted {ok} file(s) to {outDir}" + (failed > 0 ? $" ({failed} failed)" : string.Empty);
        }
        finally
        {
            IsBusy = false;
        }
    }

    public async Task ExportAllTexturesAsync(string outDir)
    {
        try
        {
            await ExportAllTexturesCoreAsync(outDir);
        }
        catch (Exception ex)
        {
            Status = $"Texture export failed: {ex.Message}";
            IsBusy = false;
        }
    }

    private async Task ExportAllTexturesCoreAsync(string outDir)
    {
        var catalog = await GetCatalogAsync();
        IsBusy = true;
        IProgress<string> progress = new Progress<string>(s => Status = s);
        var root = FolderPath;
        try
        {
            await Task.Run(() =>
            {
                int done = 0, ok = 0, failed = 0;
                int total = catalog.Stores.Sum(s => s.Textures.Count);
                foreach (var store in catalog.Stores)
                {
                    var rel = Path.GetRelativePath(root, store.Path);
                    var dir = Path.Combine(outDir, Path.ChangeExtension(rel, null));
                    Directory.CreateDirectory(dir);
                    foreach (var t in store.Textures)
                    {
                        done++;
                        var png = Path.Combine(dir, t.HashHex + ".png");
                        try
                        {
                            if (!File.Exists(png))
                            {
                                var d = TtpfDecoder.Decode(store, t);
                                Png.Write(png, d.Rgba, d.Width, d.Height);
                            }
                            ok++;
                        }
                        catch
                        {
                            failed++;
                        }
                        if (done % 200 == 0)
                            progress.Report($"Exporting textures... {done:N0}/{total:N0} ({failed:N0} failed)");
                    }
                }
                progress.Report($"Exported {ok:N0} textures ({failed:N0} failed) to {outDir}");
            });
        }
        finally
        {
            IsBusy = false;
        }
    }

    private static string SafeName(string s)
    {
        foreach (var c in Path.GetInvalidFileNameChars()) s = s.Replace(c, '_');
        return s;
    }

    private static string RawExtension(IndexEntry e) => e.Kind switch
    {
        ResourceKind.Audio => ".awc",
        ResourceKind.Video => ".bk2",
        ResourceKind.Xml => ".xml",
        ResourceKind.Text => ".txt",
        ResourceKind.Png => ".png",
        ResourceKind.Dds => ".dds",
        ResourceKind.Shader => ".psocache",
        _ => ".bin",
    };

    public string PathOf(RowItem row) => row.Entry is { } e
        ? $"{e.Archive}@0x{e.Offset:x}/{e.Display}"
        : row.Store is { } s ? $"{Path.GetRelativePath(FolderPath, s.Path)}/{row.Name}" : row.Folder?.Path ?? row.Name;

    public void Dispose()
    {
        FavoritesStore.Changed -= OnFavoritesChanged;
        TagVisibility.Changed -= OnTagVisibilityChanged;
        Thumbnails.Dispose();
        AudioPreview.Dispose();
        AudioLibrary.Dispose();
        Radio.Dispose();
        World.Dispose();
        Peds.Dispose();
        _rowsCts?.Cancel();
        _rowsCts?.Dispose();
        _indexCts?.Cancel();
    }
}
