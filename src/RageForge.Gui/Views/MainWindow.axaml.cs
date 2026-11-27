/* RAGEFORGE - Main Window */

using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Input.Platform;
using Avalonia.Platform.Storage;
using RageForge.Gui.Models;
using RageForge.Gui.ViewModels;

namespace RageForge.Gui.Views;

public partial class MainWindow : Window
{
    public MainWindow()
    {
        InitializeComponent();

        MenuOpenFolder.Click += async (_, _) => await PickGameFolderAsync();
        MenuExit.Click += (_, _) => Close();
        MenuOpen.Click += (_, _) => Vm?.Open(List.SelectedItem as RowItem);
        CtxOpen.Click += (_, _) => Vm?.Open(List.SelectedItem as RowItem);
        MenuExtract.Click += async (_, _) => await ExtractAsync();
        CtxExtract.Click += async (_, _) => await ExtractAsync();
        MenuFavorite.Click += async (_, _) => await FavoriteRowAsync(ActiveSelectedRow());
        CtxFavorite.Click += async (_, _) => await FavoriteRowAsync(List.SelectedItem as RowItem);
        MenuUnfavorite.Click += (_, _) => UnfavoriteRow(ActiveSelectedRow());
        CtxUnfavorite.Click += (_, _) => UnfavoriteRow(List.SelectedItem as RowItem);
        TreeCtxNote.Click += async (_, _) => await EditTreeNoteAsync(Tree.SelectedItem as TreeNode);
        TreeCtxClearNote.Click += (_, _) =>
        {
            if (Tree.SelectedItem is TreeNode n) Vm?.SetNodeNote(n, null);
        };
        Tree.DoubleTapped += async (_, _) =>
        {
            if (Tree.SelectedItem is TreeNode n && n.Kind is NodeKind.Archive or NodeKind.ArchiveCategory or NodeKind.Category or NodeKind.TextureStore)
                await EditTreeNoteAsync(n);
        };
        Tree.KeyDown += async (_, e) =>
        {
            if (e.Key == Key.F2 && Tree.SelectedItem is TreeNode n)
            {
                await EditTreeNoteAsync(n);
                e.Handled = true;
            }
        };
        FavOpenButton.Click += (_, _) => Vm?.Open(FavList.SelectedItem as RowItem, Vm.Favorites.Items);
        FavRenameButton.Click += async (_, _) => await FavoriteRowAsync(FavList.SelectedItem as RowItem);
        FavRemoveButton.Click += (_, _) => UnfavoriteRow(FavList.SelectedItem as RowItem);
        FavCtxOpen.Click += (_, _) => Vm?.Open(FavList.SelectedItem as RowItem, Vm.Favorites.Items);
        FavCtxRename.Click += async (_, _) => await FavoriteRowAsync(FavList.SelectedItem as RowItem);
        FavCtxRemove.Click += (_, _) => UnfavoriteRow(FavList.SelectedItem as RowItem);
        FavCtxCopyName.Click += async (_, _) =>
        {
            if (FavList.SelectedItem is RowItem r && Clipboard is not null)
                await Clipboard.SetTextAsync(r.DisplayName);
        };
        FavList.DoubleTapped += (_, _) => Vm?.Open(FavList.SelectedItem as RowItem, Vm.Favorites.Items);
        FavList.KeyDown += async (_, e) =>
        {
            if (Vm is not { } vm || FavList.SelectedItem is not RowItem r) return;
            if (e.Key == Key.Enter) { vm.Open(r, vm.Favorites.Items); e.Handled = true; }
            else if (e.Key == Key.Delete) { UnfavoriteRow(r); e.Handled = true; }
            else if (e.Key == Key.F2) { await FavoriteRowAsync(r); e.Handled = true; }
        };
        MenuCopyName.Click += async (_, _) => await CopyAsync(r => r.Name);
        CtxCopyName.Click += async (_, _) => await CopyAsync(r => r.Name);
        MenuCopyPath.Click += async (_, _) => await CopyAsync(r => Vm!.PathOf(r));
        CtxCopyPath.Click += async (_, _) => await CopyAsync(r => Vm!.PathOf(r));
        MenuProperties.Click += (_, _) => Properties();
        CtxProperties.Click += (_, _) => Properties();
        MenuExportTextures.Click += async (_, _) => await ExportTexturesAsync();
        PedExportButton.Click += async (_, _) => await ExportPedAsync();
        CtxOpenWorld.Click += (_, _) => Vm?.OpenInWorld(List.SelectedItem as RowItem);
        PlaceList.DoubleTapped += (_, _) => Vm?.World.LoadSelectedCommand.Execute(null);
        WorldViewport.CameraMoved += (eye, height) => Avalonia.Threading.Dispatcher.UIThread.Post(() => Vm?.World.UpdateCamera(eye, height));
        WorldViewport.SceneLost += () => Avalonia.Threading.Dispatcher.UIThread.Post(() => Vm?.World.Reload());
        WorldViewport.StatsUpdated += text => Avalonia.Threading.Dispatcher.UIThread.Post(() => WorldStats.Text = text);

        List.DoubleTapped += (_, _) => Vm?.Open(List.SelectedItem as RowItem);
        List.KeyDown += OnListKeyDown;
        SearchBox.KeyDown += (_, e) =>
        {
            if (e.Key != Key.Down || List.ItemCount == 0) return;
            if (List.SelectedIndex < 0) List.SelectedIndex = 0;
            (List.ContainerFromIndex(List.SelectedIndex) as Control ?? List).Focus();
            e.Handled = true;
        };
        AddHandler(KeyDownEvent, OnWindowKeyDown, Avalonia.Interactivity.RoutingStrategies.Tunnel);
        DataContextChanged += (_, _) =>
        {
            if (Vm is not { } vm) return;
            vm.ViewerRequested += ShowViewer;
            vm.World.ChunkReady += (chunk, scene) => WorldViewport.AddChunk(chunk, scene, chunk.Level);
            vm.World.ChunkDropped += cell => WorldViewport.RemoveChunk(cell);
            vm.World.UploadBacklog = () => WorldViewport.UploadBacklog;
            vm.World.NativeFormats = WorldViewport.IsNative;
            WorldViewport.TextureSource = vm.World.TextureMips;
            WorldViewport.UploadsDrained += () => Avalonia.Threading.Dispatcher.UIThread.Post(vm.World.ResumeStreaming);
            vm.World.StreamStarted += (target, radius, camera) => WorldViewport.BeginStreaming(target, radius, camera);
        };
        Closed += (_, _) => Vm?.Dispose();
    }

    private MainViewModel? Vm => DataContext as MainViewModel;

    private void OnListKeyDown(object? sender, KeyEventArgs e)
    {
        if (Vm is not { } vm) return;
        switch (e.Key)
        {
            case Key.Enter:
                vm.Open(List.SelectedItem as RowItem);
                e.Handled = true;
                break;
            case Key.Back:
                vm.BackCommand.Execute(null);
                e.Handled = true;
                break;
            case Key.F2:
                _ = FavoriteRowAsync(List.SelectedItem as RowItem);
                e.Handled = true;
                break;
        }
    }

    private void OnWindowKeyDown(object? sender, KeyEventArgs e)
    {
        if (Vm is { } mode && e.KeyModifiers.HasFlag(KeyModifiers.Control) && e.Key is Key.D1 or Key.D2 or Key.D3 or Key.D4)
        {
            if (e.Key == Key.D1) mode.IsExplorerMode = true;
            else if (e.Key == Key.D2) mode.IsWorldMode = true;
            else if (e.Key == Key.D3) mode.IsPedsMode = true;
            else mode.IsFavoritesMode = true;
            e.Handled = true;
            return;
        }
        if (e.Key == Key.F && e.KeyModifiers.HasFlag(KeyModifiers.Control))
        {
            if (Vm?.IsFavoritesMode == true)
            {
                FavSearchBox.Focus();
                FavSearchBox.SelectAll();
            }
            else
            {
                SearchBox.Focus();
                SearchBox.SelectAll();
            }
            e.Handled = true;
        }
    }

    private void ShowViewer(PreviewViewModel vm)
    {
        var w = new ViewerWindow { DataContext = vm };
        w.Show(this);
    }

    private void Properties()
    {
        if (Vm is not { } vm) return;
        var row = List.SelectedItem as RowItem ?? (vm.CurrentNode is { } n ? RowItem.ForFolder(n) : null);
        vm.ShowProperties(row);
    }

    private async Task PickGameFolderAsync()
    {
        if (Vm is not { } vm) return;
        try
        {
            var folders = await StorageProvider.OpenFolderPickerAsync(new FolderPickerOpenOptions
            {
                Title = "Game folder (contains the .rpf archives)",
                AllowMultiple = false,
            });
            if (folders.Count == 0) return;
            if (folders[0].TryGetLocalPath() is not { } path)
            {
                vm.Status = "Pick a folder on a local or mapped drive.";
                return;
            }
            await vm.OpenGameFolderAsync(path);
        }
        catch (Exception ex)
        {
            CrashLog.Write("open game folder", ex);
            vm.Status = $"Cannot open the folder: {ex.Message} (details in {CrashLog.PathName})";
        }
    }

    private async Task<string?> PickOutputFolderAsync(string title)
    {
        var folders = await StorageProvider.OpenFolderPickerAsync(new FolderPickerOpenOptions { Title = title, AllowMultiple = false });
        return folders.Count > 0 ? folders[0].TryGetLocalPath() : null;
    }

    private async Task ExtractAsync()
    {
        if (Vm is not { } vm) return;
        var rows = List.SelectedItems?.OfType<RowItem>().ToList() ?? [];
        if (rows.Count == 0) return;
        if (await PickOutputFolderAsync("Extract to folder") is { } dir)
            await vm.ExtractRawAsync(rows, dir);
    }

    private async Task ExportTexturesAsync()
    {
        if (Vm is not { } vm) return;
        if (await PickOutputFolderAsync("Export all textures to folder") is { } dir)
            await vm.ExportAllTexturesAsync(dir);
    }

    private async Task ExportPedAsync()
    {
        if (Vm is not { } vm || !vm.Peds.HasMeshes) return;
        var name = vm.Peds.SuggestedExportName();
        var file = await StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions
        {
            Title = "Export Ped as glTF Binary",
            SuggestedFileName = name,
            DefaultExtension = "glb",
        });
        if (file?.TryGetLocalPath() is { } path)
            await vm.Peds.ExportGlbAsync(path);
    }

    private RowItem? ActiveSelectedRow() => Vm?.IsFavoritesMode == true
        ? FavList.SelectedItem as RowItem
        : List.SelectedItem as RowItem;

    private async Task EditTreeNoteAsync(TreeNode? node)
    {
        if (Vm is not { } vm || node is null) return;
        var dlg = new FavoriteDialog(node.Note ?? string.Empty, node.Name, !string.IsNullOrWhiteSpace(node.Note))
        {
            Title = "Archive / Folder Note",
        };
        var res = await dlg.ShowDialog<FavoriteDialogResult?>(this);
        if (res is null) return;
        if (res.Action == FavoriteDialogAction.Save)
            vm.SetNodeNote(node, res.Label);
        else if (res.Action == FavoriteDialogAction.Remove)
            vm.SetNodeNote(node, null);
    }

    private async Task FavoriteRowAsync(RowItem? row)
    {
        if (Vm is not { } vm || row is null) return;
        if (row.Folder is { } folder)
        {
            await EditTreeNoteAsync(folder);
            return;
        }
        var key = FavoritesStore.KeyOf(row, vm.FolderPath);
        if (string.IsNullOrEmpty(key)) return;
        var existing = vm.FavoritesStore.TryGet(key);
        var dlg = new FavoriteDialog(existing?.Label ?? row.Name, row.Name, existing is not null);
        var res = await dlg.ShowDialog<FavoriteDialogResult?>(this);
        if (res is null) return;
        if (res.Action == FavoriteDialogAction.Save)
            vm.SetFavorite(row, res.Label);
        else if (res.Action == FavoriteDialogAction.Remove)
            vm.RemoveFavorite(row);
    }

    private void UnfavoriteRow(RowItem? row)
    {
        if (Vm is not { } vm || row is null || row.IsFolder) return;
        vm.RemoveFavorite(row);
    }

    private async Task CopyAsync(Func<RowItem, string> pick)
    {
        var rows = List.SelectedItems?.OfType<RowItem>().ToList() ?? [];
        if (rows.Count == 0 || Clipboard is null) return;
        await Clipboard.SetTextAsync(string.Join(Environment.NewLine, rows.Select(pick)));
    }
}
