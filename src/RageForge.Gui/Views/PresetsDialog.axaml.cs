/* RAGEFORGE - Rename & Color Presets Dialog */

using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Media;
using RageForge.Gui.Models;

namespace RageForge.Gui.Views;

public sealed record PresetListItem(TagPreset Preset)
{
    public string Name => Preset.Name;
    public bool HasKeybind => !string.IsNullOrWhiteSpace(Preset.Keybind);
    public string KeybindText => Preset.Keybind ?? string.Empty;
    public bool HasColor => !string.IsNullOrWhiteSpace(Preset.ColorHex) && Preset.ColorHex != PresetStore.ClearColorToken;
    public IBrush ColorBrush => HasColor
        ? new SolidColorBrush(Color.Parse(Preset.ColorHex!))
        : Brushes.Transparent;
}

public sealed record PresetColorOption(string Label, string? Value)
{
    public bool HasSwatch => !string.IsNullOrWhiteSpace(Value) && Value != PresetStore.ClearColorToken;
    public IBrush Swatch => HasSwatch
        ? new SolidColorBrush(Color.Parse(Value!))
        : Brushes.Transparent;
}

public partial class PresetsDialog : Window
{
    private readonly List<PresetColorOption> _colorOptions;
    private string? _editingId;
    private string? _capturedKeybind;
    private bool _capturingKey;

    public PresetsDialog()
    {
        InitializeComponent();

        _colorOptions =
        [
            new PresetColorOption("Keep Current", null),
            new PresetColorOption("Clear Color", PresetStore.ClearColorToken),
            ..PresetStore.ColorOptions.Select(c => new PresetColorOption(c.Name, c.Hex)),
        ];
        ColorCombo.ItemsSource = _colorOptions;
        ColorCombo.SelectedIndex = 0;

        PresetList.SelectionChanged += (_, _) =>
        {
            if (PresetList.SelectedItem is PresetListItem item)
                LoadPresetIntoEditor(item.Preset);
        };

        NewButton.Click += (_, _) => StartNewPreset();
        DeleteButton.Click += (_, _) => DeleteSelectedPreset();
        KeybindButton.Click += (_, _) => BeginKeyCapture();
        ClearKeyButton.Click += (_, _) =>
        {
            _capturingKey = false;
            _capturedKeybind = null;
            RefreshKeyButtonText();
            TryAutoSave();
        };
        SaveButton.Click += (_, _) => SaveCurrentPreset();
        CloseButton.Click += (_, _) => Close();
        AddHandler(KeyDownEvent, OnDialogKeyDown, RoutingStrategies.Tunnel);

        RefreshList();
        if (PresetList.ItemCount > 0)
            PresetList.SelectedIndex = 0;
        else
            StartNewPreset();
    }

    private void RefreshList(string? selectId = null)
    {
        var items = PresetStore.Shared.Presets.Select(p => new PresetListItem(p)).ToList();
        PresetList.ItemsSource = items;
        if (selectId is not null)
        {
            var match = items.FirstOrDefault(i => i.Preset.Id == selectId);
            if (match is not null)
                PresetList.SelectedItem = match;
        }
        DeleteButton.IsEnabled = PresetList.SelectedItem is not null;
    }

    private void StartNewPreset()
    {
        _capturingKey = false;
        _editingId = null;
        PresetList.SelectedItem = null;
        NameBox.Text = string.Empty;
        RenameBox.Text = string.Empty;
        ColorCombo.SelectedIndex = 0;
        _capturedKeybind = null;
        RefreshKeyButtonText();
        ErrorText.IsVisible = false;
        DeleteButton.IsEnabled = false;
        NameBox.Focus();
    }

    private void LoadPresetIntoEditor(TagPreset preset)
    {
        _capturingKey = false;
        _editingId = preset.Id;
        NameBox.Text = preset.Name;
        RenameBox.Text = preset.RenamePattern ?? string.Empty;
        _capturedKeybind = preset.Keybind;
        RefreshKeyButtonText();

        int colorIdx = _colorOptions.FindIndex(o => string.Equals(o.Value, preset.ColorHex, StringComparison.OrdinalIgnoreCase));
        ColorCombo.SelectedIndex = colorIdx >= 0 ? colorIdx : 0;
        ErrorText.IsVisible = false;
        DeleteButton.IsEnabled = true;
    }

    private void BeginKeyCapture()
    {
        _capturingKey = true;
        KeybindButton.Content = "Press a key combo (Esc to cancel)...";
    }

    private void RefreshKeyButtonText()
    {
        KeybindButton.Content = string.IsNullOrWhiteSpace(_capturedKeybind)
            ? "None (click to set)"
            : _capturedKeybind;
    }

    private void OnDialogKeyDown(object? sender, KeyEventArgs e)
    {
        if (!_capturingKey) return;
        e.Handled = true;
        if (e.Key == Key.Escape)
        {
            _capturingKey = false;
            RefreshKeyButtonText();
            return;
        }
        if (e.Key is Key.LeftShift or Key.RightShift or Key.LeftCtrl or Key.RightCtrl or Key.LeftAlt or Key.RightAlt or Key.LWin or Key.RWin or Key.System)
            return;

        _capturedKeybind = PresetStore.FormatKeybind(e.Key, e.KeyModifiers);
        _capturingKey = false;
        RefreshKeyButtonText();
        TryAutoSave();
    }

    private void TryAutoSave()
    {
        var name = NameBox.Text?.Trim() ?? string.Empty;
        if (string.IsNullOrEmpty(name)) return;
        var rename = string.IsNullOrWhiteSpace(RenameBox.Text) ? null : RenameBox.Text.Trim();
        var color = (ColorCombo.SelectedItem as PresetColorOption)?.Value;
        if (rename is null && color is null) return;
        SaveCurrentPreset();
    }

    private void SaveCurrentPreset()
    {
        var name = NameBox.Text?.Trim() ?? string.Empty;
        if (string.IsNullOrEmpty(name))
        {
            ShowError("Please enter a preset name.");
            return;
        }

        var rename = string.IsNullOrWhiteSpace(RenameBox.Text) ? null : RenameBox.Text.Trim();
        var color = (ColorCombo.SelectedItem as PresetColorOption)?.Value;
        if (rename is null && color is null)
        {
            ShowError("Choose a rename pattern, a color action, or both.");
            return;
        }

        var id = _editingId ?? Guid.NewGuid().ToString("N")[..8];
        var preset = new TagPreset(id, name, rename, color, _capturedKeybind);
        PresetStore.Shared.AddOrUpdate(preset);
        _editingId = id;
        ErrorText.IsVisible = false;
        RefreshList(selectId: id);
    }

    private void DeleteSelectedPreset()
    {
        if (PresetList.SelectedItem is not PresetListItem item) return;
        PresetStore.Shared.Delete(item.Preset.Id);
        RefreshList();
        if (PresetList.ItemCount > 0)
            PresetList.SelectedIndex = 0;
        else
            StartNewPreset();
    }

    private void ShowError(string message)
    {
        ErrorText.Text = message;
        ErrorText.IsVisible = true;
    }
}
