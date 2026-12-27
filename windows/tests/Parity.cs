using System;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace WtfTokens;

static class Parity
{
    static void Check(bool ok, [System.Runtime.CompilerServices.CallerLineNumber] int line = 0)
    {
        if (!ok) throw new Exception("Parity check failed at line " + line);
    }

    static void Refused(Action action)
    {
        try { action(); }
        catch (Exception e) when (e is IOException or InvalidDataException or JsonException or InvalidOperationException) { return; }
        throw new Exception("Unsafe operation accepted");
    }

    public static async Task Test(string root, Engine engine, long now, CancellationToken token)
    {
        string config = Path.Combine(root, ".claude"), folder = Path.Combine(root, "local");
        var store = new ClaudeQuota(config, folder, Path.Combine(root, "Test User", "wtftokens.exe"));
        string file = Path.Combine(config, "settings.json"), cache = Path.Combine(folder, "usage.json");
        foreach (bool source in new[] { false, true })
        {
            var settings = Path.Combine(config, source ? "settings.json" : "hooks.json");
            var service = new Reminders(source, config, folder, Path.Combine(root, "Test User", "wtftokens.exe"));
            var plan = new ChatBudget("12345678-1234-4321-8123-000000000001", (now-60)*1000, 5, now+600, now-80);
            byte[] Reply(string evt, string? id = null) => service.Respond(new MemoryStream(JsonSerializer.SerializeToUtf8Bytes(
                new { session_id = id ?? plan.Id, hook_event_name = evt, prompt = "private-value" })), now);
            File.WriteAllText(settings, """{"hooks":{"Stop":[]},"theme":"dark"}""");
            Refused(() => service.Set(true));
            Check(!service.Enabled && File.ReadAllText(settings).Contains("Stop"));
            File.WriteAllText(settings, """{"theme":"dark"}""");
            service.Sync([plan], [plan]);
            Check(Reply("PostToolUse").Length == 0);
            service.Set(true);
            Check(service.Enabled && service.Registered && Reply("UserPromptSubmit").Length == 0);
            foreach (var evt in new[] { "PostToolUse", "UserPromptSubmit" })
            {
                bool rapid = evt == "PostToolUse";
                service.Sync([plan], [plan], rapid ? [plan] : []);
                service.Sync([plan], []);
                Check(Reply("Stop").Length == 0 && Reply(evt, "12345678-1234-4321-8123-000000000002").Length == 0);
                using var result = JsonDocument.Parse(Reply(evt));
                var output = result.RootElement.GetProperty("hookSpecificOutput");
                var advice = output.GetProperty("additionalContext").GetString()!;
                Check(advice.Contains("half this budget") == rapid && advice.Contains("avoid unnecessary retries") != rapid);
                Check(output.GetProperty("hookEventName").GetString() == evt &&
                    output.GetProperty("additionalContext").GetString()!.Contains("5%") &&
                    !result.RootElement.GetRawText().Contains("private-value") && Reply(evt).Length == 0);
            }
            service.Sync([plan], [plan]);
            service.Sync([], []);
            Check(Reply("PostToolUse").Length == 0);
            service.Sync([plan with { Reset = now }], [plan]);
            Check(Reply("PostToolUse").Length == 0);
            service.Sync([plan], [plan]);
            service.Set(false);
            Check(!service.Enabled && Reply("PostToolUse").Length == 0 && !service.Registered && File.ReadAllText(settings).Contains("dark"));
        }
        File.WriteAllText(file, "{\"theme\":\"dark\"}");
        Check(store.State == Connection.Off);
        store.Connect(true);
        Check(store.State == Connection.Connected && File.ReadAllText(file).Contains("--claude-line"));
        Refused(() => store.Connect(true));
        string Send(long when, object payload) => store.Capture(new MemoryStream(JsonSerializer.SerializeToUtf8Bytes(new { rate_limits = payload, ignored = "private-value" })), when);
        for (int i = 0; i < 4; i++)
        {
            var text = Send(now - 86400 + i * 28800, new
            {
                seven_day = new { used_percentage = 20 + 10 * i, resets_at = now + 200000 },
                five_hour = new { used_percentage = 90, resets_at = now + 1200 }
            });
            Check(text.Contains("Week") && text.Contains("5h") == (i == 3));
        }
        Check(Send(now, new { five_hour = new { used_percentage = -1, resets_at = now + 200 }, seven_day = new { used_percentage = 42, resets_at = now - 1 } }) == "");
        Check(!File.ReadAllText(cache).Contains("private-value"));
        var samples = store.Load(now);
        Check(samples.Length == 5 && store.Load(now + 200001).Length == 0);
        var report = await engine.Load(true, false, Period.Week, token, samples);
        Check(report.Windows.Length == 2 && report.Forecast?.DailyRate == 30 && report.Forecast.RunsOut != null);
        Check(report.Chats.Single().Destination == "12345678-1234-4321-8123-000000000001");
        var limits = new Alerts();
        var at = DateTimeOffset.FromUnixTimeSeconds(now);
        var frame = new Frame([new(new(300, 90, now + 1200), 0, false)], null, null);
        var prefs = new Options(Alerts: true);
        Check(limits.Accept(frame, prefs, at, samples).Select(n => n.Claude).SequenceEqual(new[] { false, true }));
        Check(!limits.Accept(frame, prefs, at, samples).Any());
        Check(!new Alerts().Accept(frame, prefs with { Short = 0, ClaudeShort = 5 }, at, samples).Any());
        Send(now, new { seven_day = new { used_percentage = 12, resets_at = now + 250000 } });
        Check(store.Load(now).Length == 2);
        Refused(() => store.Capture(new MemoryStream(new byte[1048577]), now));
        long bucket = now - now % 900 + 900;
        foreach (var (offset, percent) in new[] { (1, 20), (2, 20), (3, 25), (3, 26), (4, 26), (5, 26) })
            Send(bucket + offset, new { seven_day = new { used_percentage = percent, resets_at = now + 250000 } });
        Check(store.Load(bucket + 5).Where(r => r.Minutes == 10080 && r.At >= bucket)
            .Select(r => (r.At - bucket, r.Used)).SequenceEqual(new (long, double)[] { (1, 20), (2, 20), (3, 26), (5, 26) }));
        store.Connect(false);
        Check(!File.Exists(cache) && store.State == Connection.Off && JsonDocument.Parse(File.ReadAllText(file)).RootElement.GetProperty("theme").GetString() == "dark");
        foreach (var content in new[] { "{\"statusLine\":{\"command\":\"custom\"}}", "{", "[]", "{\"statusLine\":null}" })
        {
            File.WriteAllText(file, content);
            Refused(() => store.Connect(true));
            Refused(() => store.Connect(false));
            Check(File.ReadAllText(file) == content && store.Load(now).Length == 0);
        }
        File.Delete(file);
        var simple = new ClaudeQuota(config, folder, Path.Combine(root, "wtftokens.exe"));
        simple.Connect(true);
        Check(simple.State == Connection.Connected);
        simple.Connect(false);
        var unsafePath = new ClaudeQuota(config, folder, Path.Combine(root, "bad$path", "app.exe"));
        Check(unsafePath.State == Connection.Unavailable);
        if (!OperatingSystem.IsWindows())
        {
            var other = Path.Combine(root, "other.json");
            File.Move(file, other);
            File.CreateSymbolicLink(file, other);
            Check(simple.State == Connection.Unavailable);
            Refused(() => simple.Connect(true));
        }
        Links();
        Away(now);
    }

    static void Links()
    {
        var id = Guid.NewGuid().ToString("D");
        Check(ChatLink.Target(false, id.ToUpperInvariant())?.FileName == "codex://threads/" + id);
        var claude = ChatLink.Target(true, id)!;
        Check(Path.IsPathFullyQualified(claude.FileName) && !claude.UseShellExecute &&
            claude.ArgumentList.SequenceEqual(new[] { "--desktop", "--resume", id }));
        foreach (var bad in new[] { null, "", id + " ", id + "?x", "{" + id + "}", id.Replace("-", ""), "https://example.org", Guid.Empty.ToString() })
            Check(ChatLink.Target(true, bad) == null && ChatLink.Target(false, bad) == null);
        var notice = new Alerts().Accept(new([], null, [new(120000, "retry", "hidden", true, id)]), new(Alerts: true), DateTimeOffset.Now).Single();
        Check(notice.Destination == id && !notice.Detail.Contains("hidden"));
        Check(Wire.Read<Frame>("""{"windows":[],"activity":{"codexIdle":true,"claudeIdle":true}}""").Activity is { CodexIdle: true, ClaudeIdle: true });
    }

    static void Away(long now)
    {
        var mode = new AwayMode();
        void Poll(long t, long idle, bool same = false)
        {
            Work row = new(1, 2, same ? now : t, 123456, "retry", "secret");
            mode.Observe(new(t, [row, row with { Thread = 3 }], [row]), t, idle, false);
        }
        Poll(now, 599);
        Check(!mode.Active);
        for (int i = 0; i <= 30; i += 5) Poll(now + i, 600 + i, true);
        Poll(now + 35, 0);
        Check(mode.Latest?.Chats.Count == 2 && !mode.Unread);
        for (int i = 40; i <= 70; i += 5) Poll(now + i, 650 + i);
        Poll(now + 75, 0);
        Check(mode.Unread && mode.Latest!.Flagged.Count == 2 && mode.Latest.Findings.All(f => !f.Contains("secret")));
        mode.MarkRead();
        Check(!mode.Unread);
        Poll(now + 80, 700);
        Poll(now + 110, 730);
        Check(mode.Latest!.Partial && mode.Latest.Flagged.Count == 0);
        mode.Observe(null, now + 111, null, false);
        Check(mode.Unavailable && !mode.Active);
        mode.Prune(now + 86520);
        Check(mode.Latest == null);
    }
}
