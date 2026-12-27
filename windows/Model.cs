using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;

namespace WtfTokens;

record Reading(int Minutes, double Used, long Reset, long At = 0);
record Limit(Reading Reading, long AgeSeconds, bool Expired);
record Forecast(double? DailyBudget, double? DailyRate, long? RunsOut);
record Chat(string? Title, string? Project, long Started, ulong Work, ulong Helpers, int Retries, bool Active, string? Destination = null, ulong? PreviousWork = null,
            ulong Peak = 0, long PeakAt = 0, bool HelperPeak = false);
record Weekly(ulong Previous, ulong PreviousHelpers, string Headline, string Detail);
record Report(Chat[] Chats, Limit[] Windows, Forecast? Forecast, bool Partial, int Active, Weekly? Weekly = null, Warning[]? Alerts = null);
record Spike(ulong Tokens, string? Reason, string? Title, bool Helper, string? Id = null);
record Frame(Limit[] Windows, Spike[]? Codex, Spike[]? Claude, Activity? Activity = null, AwayFrame? Away = null);
record Notice(bool Claude, string Headline, string Detail, DateTimeOffset At, string? Destination = null);
record Options(bool Names = false, bool Alerts = false, int Short = 10, int Weekly = 10,
    int ClaudeShort = 10, int ClaudeWeekly = 10, bool Away = false)
{
    public int Threshold(bool claude, int minutes) => minutes switch
    {
        300 => claude ? ClaudeShort : Short,
        10080 => claude ? ClaudeWeekly : Weekly,
        _ => 0
    };
}

static class Wire
{
    static readonly JsonSerializerOptions Format = new() { PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower };
    public static T Read<T>(string line) => JsonSerializer.Deserialize<T>(line, Format) ?? throw new JsonException();
    public static string Count(ulong n) => n switch
    {
        >= 1000000 => $"{n / 1000000d:0.##}M",
        >= 1000 => $"{n / 1000d:0.#}K",
        _ => n.ToString()
    };
    public static string? Label(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return null;
        var clean = string.Concat(value.Take(100).Where(c => !char.IsControl(c) &&
            char.GetUnicodeCategory(c) != System.Globalization.UnicodeCategory.Format)).Trim();
        return clean.Length > 0 ? clean : null;
    }
}

// Keep all private labels in process memory. The engine handles per-chat cooldowns.
sealed class Alerts
{
    readonly QuietUsage[] quiet = [new(), new()];
    public void Gap() { foreach (var q in quiet) q.Clear(); }
    readonly Dictionary<(bool, int), long> resets = new();
    readonly Dictionary<bool, DateTimeOffset> last = new();
    public readonly Queue<Notice> History = new();

    IEnumerable<Notice> Quota(bool claude, Limit[] windows, bool idle, Options prefs, DateTimeOffset now)
    {

        bool low = false;
        foreach (var w in windows)
        {
            var r = w.Reading;
            int threshold = prefs.Threshold(claude, r.Minutes);
            if (threshold == 0 || w.Expired || w.AgeSeconds > 120 || r.Reset <= now.ToUnixTimeSeconds()
                || 100 - r.Used > threshold || resets.GetValueOrDefault((claude, r.Minutes)) >= r.Reset - 60) continue;
            if (r.Reset > 253402300799) continue;
            low = true;
            resets[(claude, r.Minutes)] = r.Reset;
            string name = r.Minutes == 300 ? "5-hour" : "weekly";
            yield return Save(new(claude, $"{100 - r.Used:0.#}% of your {name} limit left",
                $"{(claude ? "Claude Code" : "Codex")} resets {DateTimeOffset.FromUnixTimeSeconds(r.Reset).LocalDateTime:ddd, MMM d · HH:mm}", now));
        }
        if (quiet[claude ? 1 : 0].Check(claude, windows, idle, prefs, now, low) is Notice drop) yield return Save(drop);
    }

    public IEnumerable<Notice> Accept(Frame frame, Options prefs, DateTimeOffset now, Reading[]? samples = null)
    {
        if (!prefs.Alerts) { Gap(); yield break; }
        var t = now.ToUnixTimeSeconds();
        var windows = (samples ?? []).GroupBy(x => x.Minutes).Select(g => g.MaxBy(x => x.At)!)
            .Where(r => r.At <= t && r.Reset > t).Select(r => new Limit(r, t - r.At, false)).ToArray();
        foreach (var n in Quota(false, frame.Windows, frame.Activity?.CodexIdle == true, prefs, now)) yield return n;
        foreach (var n in Quota(true, windows, frame.Activity?.ClaudeIdle == true, prefs, now)) yield return n;
        foreach (var (claude, spikes) in new[] { (false, frame.Codex), (true, frame.Claude) })
        {
            if (spikes is null) continue;
            foreach (var spike in spikes)
            {
                var title = prefs.Names ? Wire.Label(spike.Title) : null;
                string label = title ?? (spike.Helper ? "A helper" : "A chat");
                string action = spike.Reason switch
                {
                    "retry" => "Repeated failures",
                    "runaway" => "Check a long-running chat",
                    "unusual" => "Above your usual usage",
                    _ => "Heavy chat usage"
                };
                var notice = Save(new(claude, action, $"{label} · {Wire.Count(spike.Tokens)} tokens in 5 min", now, ChatLink.Id(spike.Id)));
                if (now - last.GetValueOrDefault(claude) < TimeSpan.FromMinutes(15)) continue;
                last[claude] = now;
                yield return notice;
            }
        }
    }

    Notice Save(Notice n)
    {
        if (History.Count == 5) History.Dequeue();
        History.Enqueue(n);
        return n;
    }
}
