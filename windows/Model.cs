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
record ChatBudget(string Id, long Start, int Limit, long Reset, [property: System.Text.Json.Serialization.JsonIgnore] long Started);
record BudgetReading(double Used, double Shared, long? Crossed, bool Partial, bool Ended, long? Updated, bool Rapid = false);
record Report(Chat[] Chats, Limit[] Windows, Forecast? Forecast, bool Partial, int Active, Weekly? Weekly = null, Warning[]? Alerts = null, BudgetReading?[]? Budgets = null);
record Spike(ulong Tokens, string? Reason, string? Title, bool Helper, string? Id = null);
record Frame(Limit[] Windows, Spike[]? Codex, Spike[]? Claude, Activity? Activity = null, AwayFrame? Away = null);
record Notice(bool Claude, string Headline, string Detail, DateTimeOffset At, string? Destination = null, bool Budget = false);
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
    readonly HashSet<(bool, ChatBudget)> finished = new();

    // Keep display metadata and alert state out of the engine's wire format.
    sealed record Saved(string Id, long Start, int Limit, long Reset, long Started, bool Handled);

    public byte[] EncodePlans(bool source, IEnumerable<ChatBudget> plans) =>
        JsonSerializer.SerializeToUtf8Bytes(plans.Select(p => new Saved(p.Id, p.Start, p.Limit,
            p.Reset, p.Started, finished.Contains((source, p)))));

    public List<ChatBudget> RestorePlans(bool source, byte[] data, DateTimeOffset now)
    {
        finished.RemoveWhere(item => item.Item1 == source);
        if (data.Length > 16384) return [];
        Saved?[]? rows;
        try { rows = JsonSerializer.Deserialize<Saved?[]>(data); }
        catch (JsonException) { return []; }
        if (rows == null || rows.Length > 32) return [];
        var plans = new List<ChatBudget>();
        var seen = new HashSet<string>();
        long at = now.ToUnixTimeSeconds();
        foreach (var row in rows)
        {
            if (row == null || ChatLink.Id(row.Id) is not string id ||
                row.Start <= 0 || row.Start / 1000 > at || row.Reset <= at ||
                row.Reset - row.Start / 1000 > 604860 || row.Limit is < 1 or > 100 ||
                row.Started < 0 || row.Started > at || !seen.Add(id)) continue;
            var plan = new ChatBudget(id, row.Start, row.Limit, row.Reset, row.Started);
            plans.Add(plan);
            if (row.Handled) finished.Add((source, plan));
        }
        return plans;
    }

    public void Remove(bool claude, ChatBudget plan) => finished.Remove((claude, plan));
    public bool Pending(bool claude, ChatBudget plan, DateTimeOffset now) =>
        plan.Reset > now.ToUnixTimeSeconds() && !finished.Contains((claude, plan));

    public IEnumerable<Notice> Budgets(bool claude, ChatBudget[] plans, Report report, Options prefs, DateTimeOffset now)
    {
        if (report.Budgets is not { } values || values.Length != plans.Length) yield break;
        foreach (var (plan, reading) in plans.Zip(values))
        {
            if (!Pending(claude, plan, now) || reading == null || reading.Ended) continue;
            if (reading.Crossed is not long hit || hit < plan.Start || hit / 1000 >= plan.Reset ||
                reading.Updated == null || reading.Used < plan.Limit || ChatLink.Id(plan.Id) is not string id) continue;
            finished.Add((claude, plan));
            if (!prefs.Alerts) continue;
            var chat = prefs.Names ? report.Chats.FirstOrDefault(c => ChatLink.Id(c.Destination) == id) : null;
            yield return Save(new(claude, $"{plan.Limit}% budget reached",
                (Wire.Label(chat?.Title) ?? "Chat budget") + " · Estimate only · No pause", now, id, true));
        }
    }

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
