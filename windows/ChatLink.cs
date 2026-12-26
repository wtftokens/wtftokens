using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace WtfTokens;

static class ChatLink
{
    public static string? Id(string? value) => value is { Length: 36 } && Guid.TryParseExact(value, "D", out var guid)
        && guid != Guid.Empty && string.Equals(value, guid.ToString("D"), StringComparison.OrdinalIgnoreCase) ? guid.ToString("D") : null;

    public static ProcessStartInfo? Target(bool claude, string? destination)
    {
        if (Id(destination) is not string id) return null;
        if (!claude) return new("codex://threads/" + id) { UseShellExecute = true };
        string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        if (!Path.IsPathFullyQualified(home)) return null;
        return new(Path.Combine(home, ".local", "bin", "claude.exe"))
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            WorkingDirectory = home,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            ArgumentList = { "--desktop", "--resume", id }
        };
    }

    public static async Task<bool> Open(bool claude, string? destination)
    {
        if (Target(claude, destination) is not { } target) return false;
        try
        {
            using var child = Process.Start(target);
            if (!claude) return true;
            if (child == null) return false;
            child.StandardInput.Close();
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(12));
            try
            {
                await Task.WhenAll(child.StandardOutput.BaseStream.CopyToAsync(Stream.Null, timeout.Token),
                    child.StandardError.BaseStream.CopyToAsync(Stream.Null, timeout.Token),
                    child.WaitForExitAsync(timeout.Token));
                return child.ExitCode == 0;
            }
            catch (OperationCanceledException) { if (!child.HasExited) child.Kill(); return false; }
        }
        catch (Exception) { return false; }
    }
}
