/* RAGEFORGE - Favorites View Model */

using System.Collections.ObjectModel;
using System.IO;
using System.Linq;
using CommunityToolkit.Mvvm.ComponentModel;
using RageForge.Core.Carve;
using RageForge.Core.Index;
using RageForge.Core.Ttpf;
using RageForge.Gui.Models;

namespace RageForge.Gui.ViewModels;

public sealed partial class FavoritesViewModel : ViewModelBase
{
    private readonly FavoritesStore _store;
    private readonly Func<string> _gameRoot;
    private readonly Func<IReadOnlyList<IndexEntry>> _index;
    private readonly Func<IReadOnlyList<TtpfStore>> _stores;

    public FavoritesViewModel(
        FavoritesStore store,
        Func<string> gameRoot,
        Func<IReadOnlyList<IndexEntry>> index,
        Func<IReadOnlyList<TtpfStore>> stores)
    {
        _store = store;
        _gameRoot = gameRoot;
        _index = index;
        _stores = stores;
    }

    public IReadOnlyList<string> Filters { get; } = ["All", "Audio", "Video", "Models", "Textures", "Other"];

    [ObservableProperty] private ObservableCollection<RowItem> _items = [];
    [ObservableProperty] private RowItem? _selectedItem;
    [ObservableProperty] private string _search = string.Empty;
    [ObservableProperty] private string _filter = "All";
    [ObservableProperty] private string _listInfo = "No favorites yet. Right-click any item or click the star in the viewer.";

    partial void OnSearchChanged(string value) => Refresh();
    partial void OnFilterChanged(string value) => Refresh();

    public void Refresh()
    {
        var all = BuildRows(Search.Trim(), Filter, "Name", desc: false);
        Items = new ObservableCollection<RowItem>(all);
        ListInfo = _store.Count == 0
            ? "No favorites yet. Right-click any item or click the star in the viewer."
            : $"{all.Count:N0} of {_store.Count:N0} favorites";
    }

    public List<RowItem> BuildRows(string filterText, string typeFilter, string column, bool desc)
    {
        var root = _gameRoot();
        var entries = _index();
        var entryByKey = entries.Count > 0
            ? entries.GroupBy(FavoritesStore.KeyOf).ToDictionary(g => g.Key, g => g.First(), StringComparer.Ordinal)
            : null;

        var stores = _stores();
        Dictionary<string, (TtpfStore Store, TtpfTexture Tex)>? texByKey = null;
        if (stores.Count > 0)
        {
            texByKey = new Dictionary<string, (TtpfStore, TtpfTexture)>(StringComparer.Ordinal);
            foreach (var s in stores)
            {
                foreach (var t in s.Textures)
                    texByKey.TryAdd(FavoritesStore.KeyOf(s, t, root), (s, t));
            }
        }

        var rows = new List<RowItem>();
        foreach (var fav in _store.All)
        {
            RowItem row;
            if (entryByKey is not null && entryByKey.TryGetValue(fav.Key, out var entry))
            {
                row = RowItem.ForEntry(entry).WithFavorite(fav);
            }
            else if (texByKey is not null && texByKey.TryGetValue(fav.Key, out var texPair))
            {
                row = RowItem.ForTexture(texPair.Store, texPair.Tex, root).WithFavorite(fav);
            }
            else
            {
                row = new RowItem
                {
                    Name = fav.OriginalName,
                    Type = fav.Type,
                    Size = fav.Size,
                    Location = fav.Location,
                    Glyph = "",
                    FavoriteKey = fav.Key,
                    IsFavorite = true,
                    FavoriteLabel = fav.Label,
                };
            }

            if (!MatchesType(row, typeFilter))
                continue;
            if (filterText.Length > 0
                && !row.Name.Contains(filterText, StringComparison.OrdinalIgnoreCase)
                && !(row.FavoriteLabel?.Contains(filterText, StringComparison.OrdinalIgnoreCase) ?? false)
                && !row.Type.Contains(filterText, StringComparison.OrdinalIgnoreCase))
                continue;

            rows.Add(row);
        }

        Comparison<RowItem> cmp = column switch
        {
            "Type" => (a, b) => string.Compare(a.Type, b.Type, StringComparison.OrdinalIgnoreCase),
            "Size" => (a, b) => a.Size.CompareTo(b.Size),
            "Location" => (a, b) => string.Compare(a.Location, b.Location, StringComparison.OrdinalIgnoreCase),
            _ => (a, b) => string.Compare(a.DisplayName, b.DisplayName, StringComparison.OrdinalIgnoreCase),
        };
        rows.Sort(desc ? (a, b) => cmp(b, a) : cmp);
        return rows;
    }

    private static bool MatchesType(RowItem row, string typeFilter) => typeFilter switch
    {
        "Audio" => row.Entry?.Kind == ResourceKind.Audio || row.Type.Contains("Audio", StringComparison.OrdinalIgnoreCase),
        "Video" => row.Entry?.Kind == ResourceKind.Video || row.Type.Contains("Video", StringComparison.OrdinalIgnoreCase),
        "Models" => row.Entry is { } e && Categorizer.IsModel(e.Category),
        "Textures" => row.Texture is not null || row.Entry?.Tag == "td" || row.Type.Contains("Texture", StringComparison.OrdinalIgnoreCase),
        "Other" => !(row.Entry?.Kind is ResourceKind.Audio or ResourceKind.Video)
            && !(row.Entry is { } e2 && Categorizer.IsModel(e2.Category))
            && row.Texture is null && row.Entry?.Tag != "td",
        _ => true,
    };
}
