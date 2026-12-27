using System;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading;
using WtfTokens;

static void Check(bool ok, [System.Runtime.CompilerServices.CallerLineNumber] int line = 0)
{
    if (!ok) throw new Exception("Windows regression failed at line " + line);
}

var now = DateTimeOffset.UtcNow;
var at = now.ToUnixTimeSeconds();
var prefs = new Options(false, true);
var budgetAlerts = new Alerts();
var samplePlan = new ChatBudget("12345678-1234-4321-8123-000000000001", (at-20)*1000, 5, at+60, at-40);
var sampleHit = new BudgetReading(5, 3, at*1000, true, false, at);
foreach (bool source in new[] { false, true })
{
    Notice? SendBudget(BudgetReading? value, bool names = true, bool enabled = true) =>
        budgetAlerts.Budgets(source, [samplePlan], new Report([new Chat("Trip", null, at, 0, 0, 0, true, samplePlan.Id)],
            [], null, false, 1, Budgets: [value]), new Options(names, enabled), now).SingleOrDefault();
    Check(SendBudget(null) == null && SendBudget(sampleHit with { Used = 4, Crossed = null }) == null);
    var savedPlans = budgetAlerts.EncodePlans(source, [samplePlan, samplePlan]);
    var restarted = new Alerts();
    Check(restarted.RestorePlans(source, savedPlans, now).SequenceEqual([samplePlan]));
    Check(restarted.Pending(source, samplePlan, now));
    var notice = SendBudget(sampleHit);
    var updated = new Alerts();
    var bytes = budgetAlerts.EncodePlans(source, [samplePlan]);
    Check(updated.RestorePlans(source, bytes, now).SequenceEqual([samplePlan]));
    Check(!updated.Pending(source, samplePlan, now) && updated.Pending(!source, samplePlan, now));
    Check(updated.RestorePlans(source, bytes, now.AddSeconds(60)).Count == 0);
    Check(updated.RestorePlans(source, [42], now).Count == 0);
    Check(updated.RestorePlans(source, new byte[16385], now).Count == 0);
    Check(updated.RestorePlans(source, updated.EncodePlans(source, [samplePlan with { Id = "invalid" }]), now).Count == 0);
    Check(updated.RestorePlans(source, updated.EncodePlans(source, []), now).Count == 0);
    Check(notice is { Budget: true, Headline: "5% budget reached" } && notice.Detail.Contains("Trip") &&
        notice.Destination == samplePlan.Id && notice.Claude == source);
    Check(SendBudget(sampleHit) == null);
    budgetAlerts.Remove(source, samplePlan);
    Check(SendBudget(sampleHit, false)?.Detail.Contains("Trip") == false);
    budgetAlerts.Remove(source, samplePlan);
    Check(SendBudget(sampleHit, true, false) == null);
    budgetAlerts.Remove(source, samplePlan);
    Check(SendBudget(sampleHit with { Ended = true }) == null && budgetAlerts.Pending(source, samplePlan, now));
    var recovered = new Alerts();
    Check(recovered.RestorePlans(source, budgetAlerts.EncodePlans(source, [samplePlan]), now).SequenceEqual([samplePlan]));
    Check(recovered.Pending(source, samplePlan, now));
    Check(SendBudget(sampleHit, true, false) == null && !budgetAlerts.Pending(source, samplePlan, now));
}
Check(budgetAlerts.History.Count == 4);
var limits = new[] { new Limit(new(300, 91, at + 400), 30, false), new Limit(new(10080, 84, at + 700), 12, false) };
Check(new Dashboard().Range == Period.Today);
Check(new Dashboard(Section.Chats).Range == Period.Recent);
Check(new Dashboard(Section.Week).Range == Period.Week);
Check(new Dashboard(Section.Spikes).Title(true) == "Usage spikes");
Check(new Dashboard(Section.Spikes).Title(false) == "Spikes and retries");
Check(Dashboard.Bounds(Period.Recent, now) == (at - 3599, at + 1));
Check(Dashboard.Bounds(Period.Week, now) == (at - 604799, at + 1));
Check(Dashboard.Bounds(Period.All, now) == (0, at + 1));
var local = now.ToLocalTime();
var midnight = new DateTimeOffset(local.Date).ToUnixTimeSeconds();
Check(Dashboard.Bounds(Period.Today, local) == (midnight, at + 1));
Check(Dashboard.Bounds(Period.Yesterday, local) == (new DateTimeOffset(local.Date.AddDays(-1)).ToUnixTimeSeconds(), midnight));
Check(Dashboard.Age(limits[0] with { AgeSeconds = 120 }) == null);
Check(Dashboard.Age(limits[0] with { AgeSeconds = 121 }) == "Updated 2m ago");
Check(Dashboard.Age(limits[0] with { AgeSeconds = 3600 }) == "Updated 1h ago");
Check(Dashboard.Age(limits[0] with { AgeSeconds = 86400 }) == "Updated 1d ago");
Check(Dashboard.Remaining(limits[0]) == "9% left");
Check(Dashboard.Remaining(limits[0] with { Expired = true }) == "Waiting for update");
Check(Dashboard.Outlook(null) == null && Dashboard.Outlook(new(7, null, null)) == "Daily guide · 7% per day");
Check(Dashboard.Outlook(new(7, 5, null)) == "On track until reset");
Check(Dashboard.Outlook(new(7, 10, at)) == "May run out " + Dashboard.Moment(at));
var burst = Wire.Read<Chat>("""{"title":"Private","project":"Secret","peak":50000,"helper_peak":true,"peak_at":1}""");
Check(burst.HelperPeak && burst.PeakAt == 1 && Dashboard.Name(burst, true) == "Private");
Check(Dashboard.Name(burst, false) == "Chat · " + Dashboard.Moment(0));
Check(Dashboard.Name(burst with { Title = " " }, true) == "Secret");
var retry = burst with { Peak = 0, Retries = 1 };
var big = burst with { Peak = 80000, Retries = 2 };
var review = new Report([retry, burst, burst with { Peak = 49999 }, big], [], null, false, 0);
Check(Dashboard.Review(review, true).SequenceEqual([big, burst]));
Check(Dashboard.Review(review, false).SequenceEqual([big, burst, retry]));
Check(!Dashboard.Review(review with { Chats = [] }, false).Any());
var warning = Wire.Read<Report>("""{"chats":[],"windows":[],"alerts":[{"issue":"cache","helper":true,"title":"Private"}]}""").Alerts!.Single();
Check(warning.Helper && warning.Advice.Contains("reused") && !warning.Advice.Contains("Private"));
Check((warning with { Issue = "retry" }).Advice.Contains("error"));
Check((warning with { Issue = "runaway" }).Advice.Contains("progress"));
Check((warning with { Issue = "fast" }).Advice.Contains("five minutes"));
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
    var a = await engine.Load(false, false, Period.Week, stop.Token);
    Check(a.Windows.Single().Reading.Used == 91);
    var b = await engine.Load(true, false, Period.Week, stop.Token);
    Check(b.Chats.Single().Work == 300 && b.Windows.Length == 0);
    ChatBudget[] plans = [new(chat.sessionId, (at - 10) * 1000, 20, at + 400, at)];
    var watched = await engine.Load(true, false, Period.Yesterday, stop.Token,
        [new(10080, 55, at + 400, at - 10), new(10080, 75, at + 400, at)], plans);
    Check(watched.Budgets?.Single() is { Used: 20, Shared: 0, Crossed: not null } && watched.Windows.Length == 1);
    Check((await engine.Load(false, false, Period.Week, stop.Token, null, plans)).Budgets?.Single() == null);
    Check(a.Weekly?.Previous == 0 && b.Weekly?.Previous == 0 && b.Chats.Single().PreviousWork == 0);
    Check((await engine.Load(true, false, Period.Today, stop.Token)).Weekly == null);
    var recent = await engine.Load(true, false, Period.Recent, stop.Token);
    Check(recent.Chats.Single().Peak == 300 && recent.Weekly == null);
    Check((await engine.Load(true, false, Period.All, stop.Token)).Chats.Single().Work == 300);
    var spike = chat with { message = new { id = "burst", usage = new { input_tokens = 50000, output_tokens = 250 } } };
    var earlier = chat with { timestamp = now.AddDays(-8).ToString("O"), message = new { id = "prior", usage = new { input_tokens = 100, output_tokens = 250 } } };
    var file = Path.Combine(claude.FullName, chat.sessionId + ".jsonl");
    File.WriteAllLines(file, [JsonSerializer.Serialize(earlier), JsonSerializer.Serialize(chat), JsonSerializer.Serialize(spike)]);
    var changed = await engine.Load(true, false, Period.Week, stop.Token);
    Check(changed.Weekly?.Previous == 350 && changed.Chats.Single().PreviousWork == 350);
    Check(Dashboard.Review(changed, true).Single().Peak == 50550);
    Check((await engine.Load(true, false, Period.All, stop.Token)).Chats.Single().Work == 50900);
    File.WriteAllText(file, JsonSerializer.Serialize(chat) + "\n");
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
