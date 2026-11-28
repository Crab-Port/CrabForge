/* RAGEFORGE - Updater (Git & GitHub Releases) */

using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Net.Http;
using System.Reflection;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace RageForge.Gui.Update;

public sealed record UpdateInfo(Version Version, string Tag, string PageUrl, string? AssetUrl, string? GitRepoRoot);

public sealed record StagedUpdate(UpdateInfo Info, string ScriptPath);

public static class Updater
{
    private const string Repository = "SKBwastaken/RageForge";
    private const string ReleasesPage = "https://github.com/" + Repository + "/releases";
    private const string AssetName = "RageForge-gui-win-x64.zip";

    private static readonly HttpClient Http = CreateClient();

    private static HttpClient CreateClient()
    {
        var c = new HttpClient { Timeout = TimeSpan.FromMinutes(10) };
        c.DefaultRequestHeaders.UserAgent.ParseAdd("RageForge-Updater");
        c.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
        return c;
    }

    public static Version CurrentVersion
    {
        get
        {
            var assembly = Assembly.GetEntryAssembly();
            var info = assembly?.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion;
            var text = info?.Split('+')[0];
            var v = Version.TryParse(text, out var parsed) ? parsed : assembly?.GetName().Version ?? new Version(0, 0, 0);
            return new Version(v.Major, v.Minor, Math.Max(0, v.Build), Math.Max(0, v.Revision));
        }
    }

    public static string? FindGitRepoRoot()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        for (int i = 0; i < 8 && dir is not null; i++, dir = dir.Parent)
        {
            if (Directory.Exists(Path.Combine(dir.FullName, ".git")))
                return dir.FullName;
        }
        return null;
    }

    public static async Task<UpdateInfo?> CheckAsync(CancellationToken ct = default)
    {
        var gitRoot = FindGitRepoRoot();

        try
        {
            using var resp = await Http.GetAsync($"https://api.github.com/repos/{Repository}/releases/latest", ct);
            if (resp.IsSuccessStatusCode)
            {
                await using var stream = await resp.Content.ReadAsStreamAsync(ct);
                using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: ct);
                var root = doc.RootElement;

                var tag = root.GetProperty("tag_name").GetString() ?? string.Empty;
                if (Version.TryParse(tag.TrimStart('v', 'V'), out var latest))
                {
                    latest = new Version(latest.Major, latest.Minor, Math.Max(0, latest.Build), Math.Max(0, latest.Revision));
                    if (latest > CurrentVersion)
                    {
                        string? asset = null;
                        if (root.TryGetProperty("assets", out var assets))
                        {
                            foreach (var a in assets.EnumerateArray())
                                if (a.GetProperty("name").GetString() == AssetName)
                                    asset = a.GetProperty("browser_download_url").GetString();
                        }
                        var page = root.TryGetProperty("html_url", out var h) ? h.GetString() : null;
                        return new UpdateInfo(latest, tag, IsReleasePage(page) ? page! : ReleasesPage, asset, gitRoot);
                    }
                }
            }
        }
        catch { }

        if (gitRoot is not null)
        {
            var behind = await CheckGitBehindCountAsync(gitRoot, ct);
            if (behind > 0)
                return new UpdateInfo(CurrentVersion, $"git (+{behind} commit{(behind == 1 ? "" : "s")})", ReleasesPage, null, gitRoot);
        }

        return null;
    }

    private static async Task<int> CheckGitBehindCountAsync(string repoRoot, CancellationToken ct)
    {
        try
        {
            await RunHiddenAsync("git", $"-C \"{repoRoot}\" fetch origin --quiet", ct);
            var (code, stdout) = await RunHiddenAsync("git", $"-C \"{repoRoot}\" rev-list --count HEAD..origin/main", ct);
            return code == 0 && int.TryParse(stdout.Trim(), out var count) ? count : 0;
        }
        catch
        {
            return 0;
        }
    }

    public static async Task<StagedUpdate?> PrepareAsync(UpdateInfo info, IProgress<string> progress, CancellationToken ct = default)
    {
        var exe = Environment.ProcessPath ?? throw new InvalidOperationException("Unknown executable path.");

        if (info.GitRepoRoot is { } repoRoot)
        {
            progress.Report("Fetching latest changes from Git...");
            await RunHiddenAsync("git", $"-C \"{repoRoot}\" fetch origin --quiet", ct);

            var work = Path.Combine(Path.GetTempPath(), "RageForge-update");
            Directory.CreateDirectory(work);
            var script = Path.Combine(work, "update-git.cmd");
            await File.WriteAllTextAsync(script,
                "@echo off\r\n" +
                "title RageForge Updater\r\n" +
                "echo RageForge Updater\r\n" +
                "echo -----------------\r\n" +
                "echo [1/3] Waiting for RageForge to close...\r\n" +
                $":wait\r\ntasklist /FI \"PID eq {Environment.ProcessId}\" | find \"{Environment.ProcessId}\" >nul && (timeout /t 1 /nobreak >nul & goto wait)\r\n" +
                "echo [2/3] Pulling latest changes from Git...\r\n" +
                $"git -C \"{repoRoot}\" pull --ff-only\r\n" +
                "if errorlevel 1 (\r\n" +
                "  echo.\r\n" +
                "  echo [!] Git pull failed.\r\n" +
                "  pause\r\n" +
                "  goto cleanup\r\n" +
                ")\r\n" +
                "echo [3/3] Building Release...\r\n" +
                $"dotnet build \"{repoRoot}\\RageForge.slnx\" -c Release\r\n" +
                "if errorlevel 1 (\r\n" +
                "  echo.\r\n" +
                "  echo [!] Build failed.\r\n" +
                "  pause\r\n" +
                "  goto cleanup\r\n" +
                ")\r\n" +
                "echo Done. Restarting RageForge...\r\n" +
                $"start \"\" \"{exe}\"\r\n" +
                ":cleanup\r\n" +
                "del \"%~f0\" >nul 2>&1\r\n", ct);

            return new StagedUpdate(info, script);
        }

        if (string.IsNullOrEmpty(info.AssetUrl))
        {
            OpenReleasePage(info);
            return null;
        }

        var appDir = AppContext.BaseDirectory.TrimEnd(Path.DirectorySeparatorChar);
        var zipWork = Path.Combine(Path.GetTempPath(), "RageForge-update", info.Tag);
        var zip = Path.Combine(zipWork, AssetName);
        var unpacked = Path.Combine(zipWork, "files");
        if (Directory.Exists(zipWork))
            Directory.Delete(zipWork, recursive: true);
        Directory.CreateDirectory(zipWork);

        using (var resp = await Http.GetAsync(info.AssetUrl, HttpCompletionOption.ResponseHeadersRead, ct))
        {
            resp.EnsureSuccessStatusCode();
            long total = resp.Content.Headers.ContentLength ?? 0;
            await using var src = await resp.Content.ReadAsStreamAsync(ct);
            await using var dst = File.Create(zip);
            var buf = new byte[1 << 16];
            long done = 0;
            int n, lastPct = -1;
            while ((n = await src.ReadAsync(buf, ct)) > 0)
            {
                await dst.WriteAsync(buf.AsMemory(0, n), ct);
                done += n;
                int pct = total > 0 ? (int)(done * 100 / total) : -1;
                if (pct != lastPct)
                {
                    lastPct = pct;
                    progress.Report(pct >= 0 ? $"Downloading {info.Tag}... {pct}%" : $"Downloading {info.Tag}... {done / (1 << 20)} MB");
                }
            }
        }

        progress.Report($"Extracting {info.Tag}...");
        ZipFile.ExtractToDirectory(zip, unpacked, overwriteFiles: true);

        var apply = Path.Combine(zipWork, "apply.cmd");
        await File.WriteAllTextAsync(apply,
            "@echo off\r\n" +
            "title RageForge Updater\r\n" +
            $"echo RageForge Updater ({info.Tag})\r\n" +
            "echo -----------------\r\n" +
            "echo [1/2] Waiting for RageForge to close...\r\n" +
            $":wait\r\ntasklist /FI \"PID eq {Environment.ProcessId}\" | find \"{Environment.ProcessId}\" >nul && (timeout /t 1 /nobreak >nul & goto wait)\r\n" +
            "echo [2/2] Installing files...\r\n" +
            $"robocopy \"{unpacked}\" \"{appDir}\" /E /R:5 /W:1 /NFL /NDL /NJH /NJS >nul\r\n" +
            "if errorlevel 8 (\r\n" +
            "  echo.\r\n" +
            "  echo [!] File copy failed.\r\n" +
            "  pause\r\n" +
            "  goto cleanup\r\n" +
            ")\r\n" +
            "echo Done. Restarting RageForge...\r\n" +
            $"start \"\" \"{exe}\"\r\n" +
            ":cleanup\r\n" +
            $"rmdir /S /Q \"{unpacked}\" >nul 2>&1\r\n" +
            "del \"%~f0\" >nul 2>&1\r\n", ct);

        return new StagedUpdate(info, apply);
    }

    public static void LaunchStaged(StagedUpdate staged)
    {
        Process.Start(new ProcessStartInfo("cmd.exe", $"/c \"{staged.ScriptPath}\"")
        {
            UseShellExecute = true,
            WindowStyle = ProcessWindowStyle.Normal,
        });
    }

    public static bool IsReleasePage(string? url) =>
        url is not null && url.StartsWith(ReleasesPage + "/", StringComparison.Ordinal) && Uri.IsWellFormedUriString(url, UriKind.Absolute);

    public static void OpenReleasePage(UpdateInfo info) =>
        Process.Start(new ProcessStartInfo(IsReleasePage(info.PageUrl) ? info.PageUrl : ReleasesPage) { UseShellExecute = true })?.Dispose();

    private static async Task<(int ExitCode, string Stdout)> RunHiddenAsync(string exe, string args, CancellationToken ct)
    {
        using var proc = new Process
        {
            StartInfo = new ProcessStartInfo(exe, args)
            {
                CreateNoWindow = true,
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
            }
        };
        proc.Start();
        var outTask = proc.StandardOutput.ReadToEndAsync(ct);
        await proc.WaitForExitAsync(ct);
        return (proc.ExitCode, await outTask);
    }
}
