using System;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading;
using WtfTokens;

static void Check(bool ok)
{
    if (!ok) throw new Exception("Windows regression failed");
}

var now = DateTimeOffset.UtcNow;
var at = now.ToUnixTimeSeconds();
var prefs = new Options(false, true);
var limits = new[] { new Limit(new(300, 91, at + 400), 30, false), new Limit(new(10080, 84, at + 700), 12, false) };
var both = new Frame(limits, [new(150000, "retry", "Private", false)], [new(120000, "unusual", "Private", true)]);
var alerts = new Alerts();
Check(!alerts.Accept(both, new(), now).Any());
var batch = alerts.Accept(both, prefs, now).ToArray();
Check(batch.Length == 3 && batch.Last().Claude && batch.All(n => !n.Detail.Contains("Private")));
Check(!alerts.Accept(both, prefs, now.AddMinutes(1)).Any() && alerts.History.Count == 5);
Check(alerts.Accept(both, prefs with { Weekly = 20 }, now).Single().Headline.Contains("weekly"));
Check(new Alerts().Accept(both, prefs with { Names = true, Short = 0 }, now).All(n => n.Detail.Contains("Private")));
Check(!new Alerts().Accept(new([limits[0] with { Expired = true }, limits[0] with { AgeSeconds = 121 }], null, null), prefs, now).Any());
Check(Wire.Label("a\n\u202eb") == "ab");
Check(Wire.Count(120000) == "120K");

foreach (var interruption in new[] { "none", "sleep", "activity", "reset" })
{
    var test = new Alerts();
    int observed = 0;
    for (int sec = 0; sec <= 90; sec += 5)
    {
        if (interruption == "sleep" && sec is > 5 and < 40) continue;
        long reset = at + 800 + (sec > 5 && interruption == "reset" ? 200 : 0);
        var limit = new Limit(new(300, sec < 10 ? 20 : 26, reset, at + sec), 0, false);
        var frame = new Frame([limit], null, null, new(!(interruption == "activity" && sec == 20)));
        observed += test.Accept(frame, prefs, now.AddSeconds(sec)).Count();
    }
    Check(observed == (interruption == "none" ? 1 : 0));
}

var root = Directory.CreateTempSubdirectory();
try
{
    foreach (var key in new[] { "HOME", "CODEX_HOME", "CLAUDE_CONFIG_DIR" })
        Environment.SetEnvironmentVariable(key, null);
    Environment.SetEnvironmentVariable("USERPROFILE", root.FullName);
    var codex = root.CreateSubdirectory(".codex/sessions");
    var claude = root.CreateSubdirectory(".claude/projects/demo");
    string stamp = now.AddSeconds(-5).ToString("O");
    var reading = new { window_minutes = 300, used_percent = 91, resets_at = at + 400 };
    var row = new { timestamp = stamp, type = "event_msg", payload = new { type = "token_count", rate_limits = new { primary = reading } } };
    File.WriteAllText(Path.Combine(codex.FullName, "chat.jsonl"), JsonSerializer.Serialize(row) + "\n");
    var chat = new
    {
        type = "assistant",
        sessionId = "12345678-1234-4321-8123-000000000001",
        timestamp = stamp,
        message = new { id = "message", usage = new { input_tokens = 50, output_tokens = 250 } }
    };
    File.WriteAllText(Path.Combine(claude.FullName, "12345678-1234-4321-8123-000000000001.jsonl"), JsonSerializer.Serialize(chat) + "\n");
    var engine = new Engine(Path.GetFullPath(args.Single()));
    using var stop = new CancellationTokenSource(TimeSpan.FromSeconds(20));
    var a = await engine.Load(false, false, 7, stop.Token);
    Check(a.Windows.Single().Reading.Used == 91);
    var b = await engine.Load(true, false, 7, stop.Token);
    Check(b.Chats.Single().Work == 300 && b.Windows.Length == 0);
    await Parity.Test(root.FullName, engine, at, stop.Token);
    using var only = new CancellationTokenSource(TimeSpan.FromSeconds(15));
    Frame? shadow = null;
    await engine.Watch(false, frame => { shadow = frame; only.Cancel(); }, only.Token, away: true, alerts: false);
    Check(shadow?.Away?.Claude != null && shadow.Codex == null && shadow.Claude == null && shadow.Windows.Length == 0);
    Frame? first = null;
    await engine.Watch(false, frame => { first = frame; stop.Cancel(); }, stop.Token, away: true);
    Check(first?.Away?.Claude != null && first.Activity != null && first.Windows.Single().Reading.Minutes == 300);
}
finally { root.Delete(true); }
Console.WriteLine("Thresholds, privacy, cooldown, USERPROFILE discovery, both menu reports, watcher, Claude forecasting, Away Mode and links passed.");
