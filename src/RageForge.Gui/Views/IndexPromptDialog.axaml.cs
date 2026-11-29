/* RAGEFORGE - First-Run & Index Scan Prompt Dialog */

using System.Diagnostics;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using RageForge.Gui.Models;

namespace RageForge.Gui.Views;

public enum IndexPromptChoice
{
    Later,
    SelectFolderOnly,
    SelectFolderAndScan,
    BuildIndexNow,
}

public partial class IndexPromptDialog : Window
{
    public IndexPromptDialog()
    {
        InitializeComponent();
        LaterButton.Click += (_, _) => Close(IndexPromptChoice.Later);
    }

    public static IndexPromptDialog ForFirstLaunch(bool simulateMissingBink = false)
    {
        var dlg = new IndexPromptDialog
        {
            Title = "Welcome to RageForge",
        };
        dlg.IconGlyph.Text = "\uE8B7";
        dlg.HeadlineText.Text = "Select Game Folder & Build Asset Index";
        dlg.BodyText.Text =
            "No game folder is selected yet. Choose the folder containing your .rpf archives to get started.\n\n" +
            "Building the asset index right after is strongly recommended: because .rpf tables of contents are encrypted, archives appear empty until scanned. Indexing unlocks all Categories (Audio, Video, Vehicles, Characters, Models, Maps), instant search, and World/Peds.";
        dlg.HintText.Text = "You only need to scan once — progress is cached automatically and can be cancelled or resumed anytime.";
        dlg.SecondaryButton.IsVisible = true;
        dlg.SecondaryButton.Content = "Select Folder Only";
        dlg.PrimaryButton.Content = "Select Folder & Scan";
        dlg.SecondaryButton.Click += (_, _) => dlg.Close(IndexPromptChoice.SelectFolderOnly);
        dlg.PrimaryButton.Click += (_, _) => dlg.Close(IndexPromptChoice.SelectFolderAndScan);
        dlg.InitBinkSection(simulateMissingBink);
        return dlg;
    }

    public static IndexPromptDialog ForUnindexedFolder(int archiveCount, bool simulateMissingBink = false)
    {
        var dlg = new IndexPromptDialog
        {
            Title = "Build Asset Index?",
        };
        dlg.IconGlyph.Text = "\uE721";
        dlg.HeadlineText.Text = "Strongly Recommended: Build Asset Index";
        dlg.BodyText.Text =
            $"Found {archiveCount:N0} .rpf archive(s), but no asset index exists for this folder yet.\n\n" +
            "Because .rpf tables of contents are encrypted, scanning once is strongly recommended so you can easily browse Categories (Audio, Video, Vehicles, Weapons, Characters, Models, Maps), use global search, and open World/Peds.";
        dlg.HintText.Text = "This only needs to run once — finished archives are cached automatically and you can cancel/resume anytime.";
        dlg.SecondaryButton.IsVisible = false;
        dlg.PrimaryButton.Content = "Build Index Now";
        dlg.PrimaryButton.Click += (_, _) => dlg.Close(IndexPromptChoice.BuildIndexNow);
        dlg.InitBinkSection(simulateMissingBink);
        return dlg;
    }

    private void InitBinkSection(bool simulateMissingBink)
    {
        var found = simulateMissingBink ? null : ToolPaths.FindRadVideo();
        if (found is not null)
        {
            BinkCard.IsVisible = false;
            return;
        }

        BinkCard.IsVisible = true;
        UpdateBinkStatus(null);

        BinkDownloadButton.Click += (_, _) =>
        {
            try
            {
                Process.Start(new ProcessStartInfo(ToolPaths.RadVideoDownloadUrl) { UseShellExecute = true })?.Dispose();
            }
            catch (Exception ex)
            {
                BinkStatusText.Text = $"[!] Could not open browser: {ex.Message}";
                BinkStatusText.Foreground = Brush.Parse("#FFEF4444");
            }
        };

        BinkLocateButton.Click += async (_, _) =>
        {
            var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
            {
                Title = "Select radvideo64.exe",
                AllowMultiple = false,
                FileTypeFilter =
                [
                    new FilePickerFileType("RAD Video Tools") { Patterns = ["radvideo64.exe", "*.exe"] },
                ],
            });
            if (files.Count == 0) return;
            if (files[0].TryGetLocalPath() is not { } path)
            {
                BinkStatusText.Text = "[!] Pick an executable on a local or mapped drive.";
                BinkStatusText.Foreground = Brush.Parse("#FFEF4444");
                return;
            }
            ToolPaths.SetRadVideoPath(path);
            UpdateBinkStatus(path);
        };

        BinkRescanButton.Click += async (_, _) =>
        {
            BinkRescanButton.IsEnabled = false;
            try
            {
                var scanned = await Task.Run(ToolPaths.FindRadVideo);
                UpdateBinkStatus(scanned);
            }
            finally
            {
                BinkRescanButton.IsEnabled = true;
            }
        };
    }

    private void UpdateBinkStatus(string? foundPath)
    {
        if (!string.IsNullOrEmpty(foundPath))
        {
            BinkStatusText.Text = $"[OK] Found: {foundPath}";
            BinkStatusText.Foreground = Brush.Parse("#FF22C55E");
        }
        else
        {
            BinkStatusText.Text = "[!] RAD Video Tools (Bink 2) not found";
            BinkStatusText.Foreground = Brush.Parse("#FFF59E0B");
        }
    }
}
