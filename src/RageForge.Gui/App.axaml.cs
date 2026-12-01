/* RAGEFORGE - App */

using Avalonia;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Markup.Xaml;
using RageForge.Gui.ViewModels;
using RageForge.Gui.Views;

namespace RageForge.Gui;

public partial class App : Application
{
    public override void Initialize()
    {
        AvaloniaXamlLoader.Load(this);
    }

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
            CrashLog.Install();
            LegacyFiles.Clean();
            var vm = new MainViewModel();
            CrashLog.Report = message => Avalonia.Threading.Dispatcher.UIThread.Post(() => vm.Status = message);
            var window = new MainWindow { DataContext = vm };
            var splash = new SplashWindow();
            var args = desktop.Args ?? [];
            int at = Array.IndexOf(args, "--open");
            string? open = at >= 0 && at + 1 < args.Length ? args[at + 1] : null;

            desktop.ShutdownMode = Avalonia.Controls.ShutdownMode.OnExplicitShutdown;
            desktop.MainWindow = splash;

            splash.Opened += async (_, _) =>
            {
                await vm.InitializeAsync(allowPrompts: false);
                desktop.MainWindow = window;
                desktop.ShutdownMode = Avalonia.Controls.ShutdownMode.OnMainWindowClose;
                window.Show();
                splash.Close();
            };

            window.Opened += (_, _) =>
            {
                vm.RaiseStartupPromptsIfNeeded();
                if (open is not null)
                    vm.OpenByName(open);
                int t = Array.IndexOf(args, "--time");
                if (t >= 0 && t + 1 < args.Length && double.TryParse(args[t + 1], System.Globalization.CultureInfo.InvariantCulture, out var hours))
                    vm.World.TimeOfDay = Math.Clamp(hours, 0, 23.99);
                int w = Array.IndexOf(args, "--world");
                if (w >= 0 && w + 1 < args.Length)
                    vm.OpenWorldByName(args[w + 1]);
                _ = Task.Run(async () =>
                {
                    await Task.Delay(3000);
                    await Avalonia.Threading.Dispatcher.UIThread.InvokeAsync(vm.CheckForUpdateAsync);
                });
            };
        }

        base.OnFrameworkInitializationCompleted();
    }
}