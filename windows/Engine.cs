using System;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace WtfTokens;

sealed class Engine(string path)
{
    Process Start(params string[] args)
    {
        var info = new ProcessStartInfo(path)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardInput = Array.IndexOf(args, "--quota-input") >= 0 || Array.IndexOf(args, "--budget-input") >= 0,
            StandardOutputEncoding = Encoding.UTF8,
            WorkingDirectory = Path.GetDirectoryName(path)!
        };
        if (info.RedirectStandardInput) info.StandardInputEncoding = new UTF8Encoding(false);
        foreach (string arg in args) if (arg.Length > 0) info.ArgumentList.Add(arg);
        return Process.Start(info) ?? throw new IOException();
    }

    static void Stop(Process child)
    {
        try { if (!child.HasExited) child.Kill(); }
        catch (InvalidOperationException) { }
        catch (System.ComponentModel.Win32Exception) { }
    }

    public async Task<Report> Load(bool claude, bool names, Period period, CancellationToken cancel, Reading[]? quota = null, ChatBudget[]? plans = null)
    {
        var (start, end) = Dashboard.Bounds(period, DateTimeOffset.Now);
        using var child = Start("menu",
            start.ToString(), end.ToString(),
            claude ? "--claude" : "", names ? "--titles" : "", "--chat-links",
            claude && quota != null ? "--quota-input" : "", plans is { Length: > 0 } ? "--budget-input" : "");
        try
        {
            if (child.StartInfo.RedirectStandardInput)
            {
                var format = new JsonSerializerOptions { PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower };
                var input = child.StandardInput.BaseStream;
                if (plans is { Length: > 0 })
                {
                    await JsonSerializer.SerializeAsync(input, plans, format, cancel).ConfigureAwait(false);
                    await input.WriteAsync(new byte[] { 10 }, cancel).ConfigureAwait(false);
                }
                if (claude && quota != null)
                    await JsonSerializer.SerializeAsync(input, quota, format, cancel).ConfigureAwait(false);
                child.StandardInput.Close();
            }
            var json = await child.StandardOutput.ReadToEndAsync(cancel).ConfigureAwait(false);
            await child.WaitForExitAsync(cancel).ConfigureAwait(false);
            if (child.ExitCode != 0) throw new IOException();
            return Wire.Read<Report>(json);
        }
        finally { Stop(child); }
    }

    public async Task Watch(bool names, Action<Frame?> handle, CancellationToken cancel, bool away = false, bool alerts = true)
    {
        while (!cancel.IsCancellationRequested)
        {
            try
            {
                using var child = Start("menu-watch", alerts ? "--codex-limits" : "", alerts ? "--claude-chats" : "",
                    alerts ? "--tokens" : "", alerts ? "50000" : "", alerts ? "--smart" : "", "--chat-links", names ? "--titles" : "", away ? "--away" : "", away ? "50000" : "");
                try
                {
                    while (await child.StandardOutput.ReadLineAsync(cancel) is { } line)
                        handle(Wire.Read<Frame>(line));
                }
                finally { Stop(child); }
            }
            catch (OperationCanceledException) when (cancel.IsCancellationRequested) { return; }
            catch (Exception ex) when (ex is IOException or System.ComponentModel.Win32Exception
                or System.Text.Json.JsonException)
            { }
            if (cancel.IsCancellationRequested) return;
            handle(null);
            await Task.Delay(TimeSpan.FromSeconds(30), cancel);
        }
    }
}
