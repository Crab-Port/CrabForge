/* RAGEFORGE - Browser Items */

using System.Collections.Concurrent;
using System.Collections.ObjectModel;
using Avalonia.Media;
using CommunityToolkit.Mvvm.ComponentModel;
using RageForge.Core.Carve;
using RageForge.Core.Index;
using RageForge.Core.Ttpf;

namespace RageForge.Gui.Models;

public enum NodeKind
{
    FavoritesRoot,
    CategoriesRoot,
    Category,
    ArchivesRoot,
    Directory,
    Archive,
    ArchiveCategory,
    TexturesRoot,
    TextureStore,
    Search,
}

public sealed partial class TreeNode : ObservableObject
{
    public required NodeKind Kind { get; init; }
    public required string Name { get; init; }
    public TreeNode? Parent { get; init; }
    public AssetCategory? Category { get; init; }
    public string? Archive { get; init; }
    public TtpfStore? Store { get; init; }
    public string? Query { get; init; }
    public ulong FileSize { get; init; }
    public string FileSizeText => FileSize > 0 ? RowItem.FormatSize(FileSize) : string.Empty;

    [ObservableProperty] private int _count = -1;
    [ObservableProperty] private bool _isExpanded;
    [ObservableProperty] private bool _isSelected;
    [ObservableProperty] private bool _isVisible = true;
    [ObservableProperty] private string? _note;

    private ObservableCollection<TreeNode> _children = [];

    public ObservableCollection<TreeNode> Children
    {
        get => _children;
        set
        {
            if (ReferenceEquals(_children, value)) return;
            _children = value;
            OnPropertyChanged();
        }
    }

    public void ReplaceChildren(IEnumerable<TreeNode> children) =>
        Children = new ObservableCollection<TreeNode>(children);

    public string Glyph => Kind switch
    {
        NodeKind.FavoritesRoot => "\uE735",
        NodeKind.CategoriesRoot => "\uE8FD",
        NodeKind.ArchivesRoot => "\uE8F8",
        NodeKind.TexturesRoot => "\uEB9F",
        NodeKind.TextureStore => "\uEB9F",
        NodeKind.Search => "\uE721",
        NodeKind.Archive => "\uE7B8",
        _ => "\uE8B7",
    };

    public string Label
    {
        get
        {
            var countPart = Count >= 0 ? $"  ({Count:N0})" : string.Empty;
            var notePart = string.IsNullOrWhiteSpace(Note) ? string.Empty : $"  — {Note}";
            return $"{Name}{countPart}{notePart}";
        }
    }

    partial void OnCountChanged(int value) => OnPropertyChanged(nameof(Label));
    partial void OnNoteChanged(string? value) => OnPropertyChanged(nameof(Label));

    public string Path => Parent is null ? Name : $"{Parent.Path}\\{Name}";
}

public sealed partial class RowItem : ObservableObject
{
    public required string Name { get; init; }
    public required string Type { get; init; }
    public required ulong Size { get; init; }
    public string Location { get; init; } = string.Empty;
    public string Offset { get; init; } = string.Empty;
    public required string Glyph { get; init; }
    public TreeNode? Folder { get; init; }
    public IndexEntry? Entry { get; init; }
    public TtpfStore? Store { get; init; }
    public TtpfTexture? Texture { get; init; }
    public string? FavoriteKey { get; init; }
    [ObservableProperty] private bool _isFavorite;
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(DisplayName))]
    private string? _favoriteLabel;
    public string? ResolvedName { get; init; }
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(HasTagColor), nameof(TagAccentBrush), nameof(TagRowBrush))]
    private string? _tagColor;
    public int RowNumber { get; set; }
    public string RowNumberText => RowNumber > 0 ? RowNumber.ToString() : string.Empty;

    private static readonly ConcurrentDictionary<string, (IBrush Accent, IBrush Row)> TagBrushes = new(StringComparer.OrdinalIgnoreCase);

    public bool HasTagColor => !string.IsNullOrEmpty(TagColor);
    public IBrush TagAccentBrush => GetTagBrushPair(TagColor).Accent;
    public IBrush TagRowBrush => GetTagBrushPair(TagColor).Row;

    private static (IBrush Accent, IBrush Row) GetTagBrushPair(string? hex)
    {
        if (string.IsNullOrWhiteSpace(hex))
            return (Brushes.Transparent, Brushes.Transparent);
        return TagBrushes.GetOrAdd(hex, static h =>
        {
            if (Color.TryParse(h, out var c))
            {
                var accent = new SolidColorBrush(Color.FromArgb(255, c.R, c.G, c.B));
                var row = new SolidColorBrush(Color.FromArgb(0x2E, c.R, c.G, c.B));
                return (accent, row);
            }
            return (Brushes.Transparent, Brushes.Transparent);
        });
    }

    internal bool ThumbnailRequested;

    [ObservableProperty] private bool _isSelected;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(HasThumbnail))]
    private Avalonia.Media.Imaging.Bitmap? _thumbnail;

    public bool HasThumbnail => Thumbnail is not null;

    public string DimensionsText => Texture is { } t ? $"{t.Width}x{t.Height}" : SizeText;

    public string DisplayName => IsFolder
        ? (FavoriteLabel is { Length: > 0 } note ? $"{Name}  — {note}" : Name)
        : (FavoriteLabel is { Length: > 0 } lbl && !lbl.Equals(Name, StringComparison.Ordinal)
            ? $"{lbl}  [{Name}]"
            : ResolvedName is { Length: > 0 } rn && !rn.Equals(Name, StringComparison.Ordinal)
                ? $"{rn}  [{Name}]"
                : Name);

    public RowItem WithFavorite(FavoriteEntry? fav) => fav is null ? this : new()
    {
        Name = Name,
        Type = Type,
        Size = Size,
        Location = Location,
        Offset = Offset,
        Glyph = Glyph,
        Folder = Folder,
        Entry = Entry,
        Store = Store,
        Texture = Texture,
        FavoriteKey = FavoriteKey,
        IsFavorite = true,
        FavoriteLabel = fav.Label,
        ResolvedName = ResolvedName,
        TagColor = TagColor,
        RowNumber = RowNumber,
        Thumbnail = Thumbnail,
        ThumbnailRequested = ThumbnailRequested,
    };

    public RowItem WithCustomLabel(string? label) => string.IsNullOrWhiteSpace(label) ? this : new()
    {
        Name = Name,
        Type = Type,
        Size = Size,
        Location = Location,
        Offset = Offset,
        Glyph = Glyph,
        Folder = Folder,
        Entry = Entry,
        Store = Store,
        Texture = Texture,
        FavoriteKey = FavoriteKey,
        IsFavorite = IsFavorite,
        FavoriteLabel = label,
        ResolvedName = ResolvedName,
        TagColor = TagColor,
        RowNumber = RowNumber,
        Thumbnail = Thumbnail,
        ThumbnailRequested = ThumbnailRequested,
    };

    public RowItem WithTagColor(string? color) => string.IsNullOrWhiteSpace(color) ? this : new()
    {
        Name = Name,
        Type = Type,
        Size = Size,
        Location = Location,
        Offset = Offset,
        Glyph = Glyph,
        Folder = Folder,
        Entry = Entry,
        Store = Store,
        Texture = Texture,
        FavoriteKey = FavoriteKey,
        IsFavorite = IsFavorite,
        FavoriteLabel = FavoriteLabel,
        ResolvedName = ResolvedName,
        TagColor = color,
        RowNumber = RowNumber,
        Thumbnail = Thumbnail,
        ThumbnailRequested = ThumbnailRequested,
    };

    public bool IsFolder => Folder is not null;

    public string SizeText => IsFolder
        ? (Folder!.Count >= 0 ? $"{Folder.Count:N0} items" : string.Empty)
        : FormatSize(Size);

    public static string FormatSize(ulong b) => b switch
    {
        >= 1UL << 30 => $"{b / (double)(1UL << 30):F2} GB",
        >= 1UL << 20 => $"{b / (double)(1UL << 20):F1} MB",
        >= 1UL << 10 => $"{b / 1024.0:F1} KB",
        _ => $"{b} B",
    };

    public static RowItem ForFolder(TreeNode n) => new()
    {
        Name = n.Name,
        Type = n.Kind switch
        {
            NodeKind.Archive => "RPF9 archive",
            NodeKind.TextureStore => "TTPF store",
            _ => "Folder",
        },
        Size = 0,
        Glyph = n.Glyph,
        Folder = n,
        FavoriteKey = n.Path,
        FavoriteLabel = n.Note,
    };

    public static RowItem ForEntry(IndexEntry e) => new()
    {
        Name = e.Display,
        Type = TypeOf(e),
        Size = e.Size,
        Location = e.Archive,
        Offset = $"0x{e.Offset:x}",
        Glyph = GlyphOf(e),
        Entry = e,
        FavoriteKey = FavoritesStore.KeyOf(e),
    };

    public static RowItem ForTexture(TtpfStore store, TtpfTexture t, string gameRoot = "") => new()
    {
        Name = t.HashHex,
        Type = $"Texture {t.FormatName} {t.Width}x{t.Height}",
        Size = t.Size,
        Location = System.IO.Path.GetFileName(store.Path),
        Offset = $"0x{t.Virt:x}",
        Glyph = "",
        Store = store,
        Texture = t,
        ResolvedName = HashNamesStore.TryGet(t.HashHex),
        FavoriteKey = FavoritesStore.KeyOf(store, t, gameRoot),
    };

    public static string TypeOf(IndexEntry e) => e.Kind switch
    {
        ResourceKind.Audio => "Audio (AWC)",
        ResourceKind.Video => "Video (Bink 2)",
        ResourceKind.Shader => "Shader cache (PS09)",
        ResourceKind.Xml => "XML",
        ResourceKind.Text => "Text",
        ResourceKind.Pso => "PSO",
        ResourceKind.Rbf => "RBF",
        ResourceKind.Gfx => "Scaleform GFX",
        ResourceKind.Png => "PNG image",
        ResourceKind.Dds => "DDS image",
        _ when e.Tag is "dr" => "Drawable",
        _ when e.Tag is "ft" => "Fragment",
        _ when e.Tag is "td" => "Texture dictionary",
        _ when e.Tag is "it" => "Interior",
        _ when e.Tag is "mp" => "Map placement",
        _ when e.Tag is { } t => $"Resource .#{t}",
        ResourceKind.Resource => $"Resource r{e.Sub}",
        ResourceKind.RageObj => "RAGE object",
        _ => "Binary",
    };

    private static string GlyphOf(IndexEntry e) => e.Kind switch
    {
        ResourceKind.Audio => "",
        ResourceKind.Video => "",
        ResourceKind.Shader => "",
        ResourceKind.Xml or ResourceKind.Text or ResourceKind.Pso or ResourceKind.Rbf => "",
        ResourceKind.Png or ResourceKind.Dds => "",
        _ when Categorizer.IsModel(e.Category) => "",
        _ => "",
    };
}

public sealed record GalleryRow(IReadOnlyList<RowItem> Items);

public sealed partial class ExtensionFilterChip : ObservableObject
{
    public required string Key { get; init; }
    public required string Label { get; init; }
    public required int Count { get; init; }

    [ObservableProperty] private bool _isSelected;

    public string DisplayText => $"{Label} ({Count:N0})";
}
