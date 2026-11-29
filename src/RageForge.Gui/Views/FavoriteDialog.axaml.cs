/* RAGEFORGE - Favorite Dialog */

using Avalonia.Controls;

namespace RageForge.Gui.Views;

public enum FavoriteDialogAction
{
    Cancel,
    Save,
    Remove,
}

public sealed record FavoriteDialogResult(FavoriteDialogAction Action, string Label);

public partial class FavoriteDialog : Window
{
    public FavoriteDialog()
    {
        InitializeComponent();
        SaveButton.Click += (_, _) => Close(new FavoriteDialogResult(FavoriteDialogAction.Save, NameBox.Text?.Trim() ?? string.Empty));
        RemoveButton.Click += (_, _) => Close(new FavoriteDialogResult(FavoriteDialogAction.Remove, string.Empty));
        CancelButton.Click += (_, _) => Close(new FavoriteDialogResult(FavoriteDialogAction.Cancel, string.Empty));
        Opened += (_, _) =>
        {
            NameBox.Focus();
            NameBox.SelectAll();
        };
    }

    public FavoriteDialog(string currentLabel, string originalName, bool isExisting) : this()
    {
        Title = isExisting ? "Edit Favorite" : "Add to Favorites";
        NameBox.Text = string.IsNullOrWhiteSpace(currentLabel) ? originalName : currentLabel;
        OriginalText.Text = $"Original: {originalName}";
        RemoveButton.IsVisible = isExisting;
    }

    public static FavoriteDialog ForRename(string currentLabel, string originalName, bool hasCustomLabel)
    {
        var dlg = new FavoriteDialog(currentLabel, originalName, hasCustomLabel)
        {
            Title = "Rename item",
        };
        dlg.RemoveButton.Content = "Clear name";
        return dlg;
    }

    public static FavoriteDialog ForBatchRename(int count)
    {
        var dlg = new FavoriteDialog
        {
            Title = "Batch Rename",
        };
        dlg.NameBox.Text = string.Empty;
        dlg.OriginalText.Text = $"Renaming {count:N0} selected items as: Name (1), Name (2), Name (3)...";
        dlg.RemoveButton.Content = "Clear names";
        dlg.RemoveButton.IsVisible = true;
        return dlg;
    }
}
