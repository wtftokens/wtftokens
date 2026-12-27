using System;
using System.Collections.Generic;
using System.Linq;

namespace WtfTokens;

record Warning(string Issue, string? Title, string? Project, long Started, bool Helper)
{
    public string Advice => Issue switch
    {
        "retry" => "The same step keeps failing. Check the error before trying again.",
        "runaway" => "Heavy usage has continued for several minutes. Check that the chat is making progress.",
        "cache" => "Less text is being reused. Avoid resending long instructions.",
        _ => "At least 50,000 new tokens in five minutes. Check whether this chat should still be running."
    };
}

enum Section { Overview, Chats, Week, Spikes }
enum Period { Recent, Today, Yesterday, All, Week }

sealed class Dashboard(Section section = Section.Overview, Period? period = null)
{
    public Section View { get; } = section;
    public Period Range { get; } = section switch
    {
        Section.Week => Period.Week,
        Section.Chats => period ?? Period.Recent,
        Section.Spikes => period ?? Period.Today,
        _ => Period.Today
    };
    public bool Details { get; set; }
    public HashSet<(long, string?, string?)> Expanded { get; } = new();
    public string Title(bool claude) => View switch
    {
        Section.Chats => "Usage by chat",
        Section.Week => "Weekly comparison",
        Section.Spikes => claude ? "Usage spikes" : "Spikes and retries",
        _ => "Overview"
    };

    public static (long Start, long End) Bounds(Period range, DateTimeOffset now)
    {
        long end = now.ToUnixTimeSeconds() + 1;
        long today = new DateTimeOffset(now.Date).ToUnixTimeSeconds();
        return range switch
        {
            Period.Week => (end - 7 * 86400, end),
            Period.Recent => (end - 3600, end),
            Period.Yesterday => (new DateTimeOffset(now.Date.AddDays(-1)).ToUnixTimeSeconds(), today),
            Period.All => (0, end),
            _ => (today, end)
        };
    }

    public static string Moment(long timestamp) =>
        DateTimeOffset.FromUnixTimeSeconds(timestamp).LocalDateTime.ToString("ddd, MMM d · HH:mm");

    public static string Name(Chat c, bool names) =>
        Name(c.Title, c.Project, c.Started, names);

    public static string Name(string? title, string? project, long started, bool names) =>
        (names ? Wire.Label(title) ?? Wire.Label(project) : null) ?? $"Chat · {Moment(started)}";

    public static bool Spiked(Chat c) => c.Peak >= 50000;
    public static IEnumerable<Chat> Review(Report r, bool claude) =>
        r.Chats.Where(c => Spiked(c) || (!claude && c.Retries > 0)).OrderByDescending(c => c.Peak);

    public static string? Outlook(Forecast? forecast) => forecast switch
    {
        { RunsOut: long end } => $"May run out {Moment(end)}",
        { DailyRate: not null } => "On track until reset",
        { DailyBudget: double budget } => $"Daily guide · {budget:0.#}% per day",
        _ => null
    };

    public static string Remaining(Limit limit) =>
        limit.Expired ? "Waiting for update" : $"{Math.Clamp(100 - limit.Reading.Used, 0, 100):0.#}% left";

    public static string? Age(Limit limit) => limit.Expired || limit.AgeSeconds <= 120 ? null :
        limit.AgeSeconds switch
        {
            >= 86400 => $"Updated {limit.AgeSeconds / 86400}d ago",
            >= 3600 => $"Updated {limit.AgeSeconds / 3600}h ago",
            _ => $"Updated {limit.AgeSeconds / 60}m ago"
        };
}
