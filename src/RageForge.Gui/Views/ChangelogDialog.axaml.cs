/* RAGEFORGE - Changelog Dialog */

using Avalonia.Controls;
using RageForge.Gui.Models;

namespace RageForge.Gui.Views;

public partial class ChangelogDialog : Window
{
    public ChangelogDialog()
    {
        InitializeComponent();
        DataContext = this;
        CloseButton.Click += (_, _) => Close();
    }

    public IReadOnlyList<ChangelogRelease> Releases => ChangelogStore.Releases;
}
