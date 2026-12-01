/* RAGEFORGE - 3D Models View Model */

using System.Collections.ObjectModel;
using System.Threading;
using System.Threading.Tasks;
using CommunityToolkit.Mvvm.ComponentModel;
using RageForge.Core.Index;
using RageForge.Gui.Models;

namespace RageForge.Gui.ViewModels;

public sealed partial class ModelGroupNode : ObservableObject
{
    public AssetCategory? Category { get; init; }
    public required string Name { get; init; }
    public required string Description { get; init; }
    public required string Glyph { get; init; }

    [ObservableProperty] private int _count;
}

public sealed partial class ModelsViewModel : ViewModelBase, IDisposable
{
    private static readonly AssetCategory[] ModelCategories =
    [
        AssetCategory.Props,
        AssetCategory.Vehicles,
        AssetCategory.Weapons,
        AssetCategory.Characters,
        AssetCategory.Animals,
        AssetCategory.Clothing,
        AssetCategory.AirSea,
        AssetCategory.OtherModels,
    ];

    private readonly Func<IReadOnlyList<IndexEntry>> _index;
    private readonly Func<RowItem, RowItem> _annotate;
    private readonly Action<string> _status;
    private List<RowItem> _all = [];
    private IReadOnlyList<IndexEntry>? _builtFrom;
    private int _builtCount = -1;
    private CancellationTokenSource? _filterCts;
    private int _buildVersion;
    private int _filterVersion;
    private bool _disposed;

    public ModelsViewModel(
        Func<IReadOnlyList<IndexEntry>> index,
        Func<RowItem, RowItem> annotate,
        Action<string> status)
    {
        _index = index;
        _annotate = annotate;
        _status = status;

        Groups.Add(new ModelGroupNode
        {
            Category = null,
            Name = "All Models",
            Description = "Every indexed 3D model resource in the selected categories",
            Glyph = "\uE7B8",
        });

        foreach (var category in ModelCategories)
        {
            Groups.Add(new ModelGroupNode
            {
                Category = category,
                Name = Categorizer.Label(category),
                Description = $"Indexed {Categorizer.Label(category).ToLowerInvariant()} resources",
                Glyph = GlyphFor(category),
            });
        }

        _selectedGroup = Groups[0];
    }

    public IReadOnlyList<string> SortOptions { get; } =
    [
        "Name",
        "Type",
        "Size (Largest)",
        "Location",
    ];

    public ObservableCollection<ModelGroupNode> Groups { get; } = [];
    [ObservableProperty] private ModelGroupNode? _selectedGroup;

    [ObservableProperty] private ObservableCollection<RowItem> _items = [];
    [ObservableProperty] private RowItem? _selectedItem;
    [ObservableProperty] private string _search = string.Empty;
    [ObservableProperty] private string _sortBy = "Name";
    [ObservableProperty] private string _listInfo = "Open the Models tab after indexing to browse 3D resources.";

    partial void OnSelectedGroupChanged(ModelGroupNode? value) => _ = ApplyFilterAsync();
    partial void OnSortByChanged(string value) => _ = ApplyFilterAsync();

    partial void OnSearchChanged(string value)
    {
        _filterCts?.Cancel();
        _filterCts?.Dispose();
        var cts = _filterCts = new CancellationTokenSource();
        var token = cts.Token;
        _ = Task.Delay(120, token).ContinueWith(
            _ => Avalonia.Threading.Dispatcher.UIThread.Post(() => _ = ApplyFilterAsync()),
            token,
            TaskContinuationOptions.OnlyOnRanToCompletion,
            TaskScheduler.Default);
    }

    public void Activate()
    {
        var source = _index();
        if (ReferenceEquals(_builtFrom, source) && _builtCount == source.Count)
            return;

        _builtFrom = source;
        _builtCount = source.Count;
        int version = Interlocked.Increment(ref _buildVersion);
        ListInfo = "Loading 3D models...";

        _ = Task.Run(() => BuildAll(source)).ContinueWith(t =>
        {
            if (_disposed || version != _buildVersion || t.IsFaulted || t.IsCanceled) return;
            var (rows, counts) = t.Result;
            Avalonia.Threading.Dispatcher.UIThread.Post(() =>
            {
                if (_disposed || version != _buildVersion) return;
                _all = rows;
                ApplyGroupCounts(counts);
                _ = ApplyFilterAsync();
            });
        }, TaskScheduler.Default);
    }

    public void RefreshAnnotations()
    {
        if (_all.Count == 0) return;
        foreach (var row in _all)
            _annotate(row);
        _ = ApplyFilterAsync();
    }

    private (List<RowItem> Rows, Dictionary<AssetCategory, int> Counts) BuildAll(IReadOnlyList<IndexEntry> source)
    {
        var rows = new List<RowItem>();
        var counts = new Dictionary<AssetCategory, int>(ModelCategories.Length);
        foreach (var entry in source)
        {
            if (!IsModelCategory(entry.Category))
                continue;
            rows.Add(_annotate(RowItem.ForEntry(entry)));
            counts.TryGetValue(entry.Category, out int cur);
            counts[entry.Category] = cur + 1;
        }
        return (rows, counts);
    }

    private void ApplyGroupCounts(Dictionary<AssetCategory, int> counts)
    {
        Groups[0].Count = _all.Count;
        for (int i = 1; i < Groups.Count; i++)
        {
            var category = Groups[i].Category;
            Groups[i].Count = category is { } c && counts.TryGetValue(c, out int n) ? n : 0;
        }
    }

    private async Task ApplyFilterAsync()
    {
        var snapshot = _all;
        if (snapshot.Count == 0)
        {
            Items = [];
            SelectedItem = null;
            ListInfo = "No indexed 3D model resources.";
            return;
        }

        int version = Interlocked.Increment(ref _filterVersion);
        var category = SelectedGroup?.Category;
        var needle = Search.Trim();
        var sortBy = SortBy;

        var list = await Task.Run(() => FilterAndSort(snapshot, category, needle, sortBy));
        if (_disposed || version != _filterVersion) return;

        var previous = SelectedItem;
        Items = new ObservableCollection<RowItem>(list);
        SelectedItem = previous is not null && list.Contains(previous) ? previous : null;
        ListInfo = $"{list.Count:N0} model resource(s)";
        if (list.Count > 0)
            _status($"Models: {list.Count:N0} resource(s)");
    }

    private static List<RowItem> FilterAndSort(
        List<RowItem> source,
        AssetCategory? category,
        string needle,
        string sortBy)
    {
        var list = new List<RowItem>(category is null && needle.Length == 0 ? source.Count : Math.Min(source.Count, 1024));
        foreach (var r in source)
        {
            if (category is { } c && r.Entry?.Category != c)
                continue;
            if (needle.Length > 0
                && !r.DisplayName.Contains(needle, StringComparison.OrdinalIgnoreCase)
                && !r.Type.Contains(needle, StringComparison.OrdinalIgnoreCase)
                && !r.Location.Contains(needle, StringComparison.OrdinalIgnoreCase)
                && !r.Offset.Contains(needle, StringComparison.OrdinalIgnoreCase))
                continue;
            list.Add(r);
        }

        Comparison<RowItem> cmp = sortBy switch
        {
            "Type" => (a, b) => string.Compare(a.Type, b.Type, StringComparison.OrdinalIgnoreCase),
            "Size (Largest)" => (a, b) => b.Size.CompareTo(a.Size),
            "Location" => (a, b) => string.Compare(a.Location, b.Location, StringComparison.OrdinalIgnoreCase),
            _ => (a, b) => string.Compare(a.DisplayName, b.DisplayName, StringComparison.OrdinalIgnoreCase),
        };

        list.Sort(cmp);
        return list;
    }

    public static bool IsModelCategory(AssetCategory category) => category is
        AssetCategory.Props
        or AssetCategory.Vehicles
        or AssetCategory.Weapons
        or AssetCategory.Characters
        or AssetCategory.Animals
        or AssetCategory.Clothing
        or AssetCategory.AirSea
        or AssetCategory.OtherModels;

    private static string GlyphFor(AssetCategory category) => category switch
    {
        AssetCategory.Props => "\uE7B8",
        AssetCategory.Vehicles => "\uE804",
        AssetCategory.Weapons => "\uE7A8",
        AssetCategory.Characters => "\uE77B",
        AssetCategory.Animals => "\uE8FD",
        AssetCategory.Clothing => "\uE8D4",
        AssetCategory.AirSea => "\uE709",
        _ => "\uE7B8",
    };

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        _filterCts?.Cancel();
        _filterCts?.Dispose();
    }
}
