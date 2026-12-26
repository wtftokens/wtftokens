using System;
using System.Linq;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using static WtfTokens.Ui;

namespace WtfTokens;

partial class Tray
{
    void Settings()
    {
        Header();
        if (welcome)
            Add(body, Card(Column(Text("Where did my\ntokens go?", 30, Brushes.White, true),
                Text("Find the W near the clock. If it’s hidden, click the up arrow on your taskbar.", 14, Brushes.WhiteSmoke)), true), 18);
        else Add(body, Text("Settings", 24, null, true), 18);
        Add(body, Text("Reads Codex and Claude Code activity saved on this PC. Your usage stays here.", 14, Muted));
        var names = new CheckBox { Content = "Show chat names in the menu and alerts", IsChecked = prefs.Names };
        var alertsOn = new CheckBox { Content = "Alert me to unusual usage and low limits", IsChecked = prefs.Alerts };
        var login = new CheckBox { Content = "Open at sign-in", IsChecked = Install.AtLogin };
        var awayOn = new CheckBox { Content = "Away Mode", IsChecked = prefs.Away };
        Add(body, Card(Column(login, names, alertsOn, awayOn,
            Text("After 10 minutes away, see what kept running in Alerts. Nothing gets paused.", 12, Muted))));
        var levels = new[] { 0, 5, 10, 20 };
        ComboBox Level(int value) => new()
        {
            ItemsSource = new[] { "Off", "5% left", "10% left", "20% left" },
            SelectedIndex = Array.IndexOf(levels, value),
            Width = 105,
            Padding = new Thickness(6)
        };
        var shortLimit = Level(prefs.Short);
        var weekly = Level(prefs.Weekly);
        var claudeShort = Level(prefs.ClaudeShort);
        var claudeWeekly = Level(prefs.ClaudeWeekly);
        var limits = Card(Column(Text("Codex reminders", 14, null, true),
            Row(Text("5-hour limit"), shortLimit), Row(Text("Weekly limit"), weekly),
            Text("Claude Code reminders", 14, null, true),
            Row(Text("5-hour limit"), claudeShort), Row(Text("Weekly limit"), claudeWeekly),
            Text("Claude limits need Connect on the Claude Code tab.", 12, Muted),
            Text("Both apps can warn about busy chats, repeated failures and runaway work.", 12, Muted)));
        limits.Visibility = prefs.Alerts ? Visibility.Visible : Visibility.Collapsed;
        alertsOn.Checked += (_, _) => limits.Visibility = Visibility.Visible;
        alertsOn.Unchecked += (_, _) => limits.Visibility = Visibility.Collapsed;
        Add(body, limits);
        var error = Text("", 13, Urgent);
        error.Visibility = Visibility.Collapsed;
        Add(body, error);
        Add(body, Button(welcome ? "Open my menu" : "Save settings", () =>
        {
            var next = new Options(names.IsChecked == true, alertsOn.IsChecked == true,
                levels[shortLimit.SelectedIndex], levels[weekly.SelectedIndex],
                levels[claudeShort.SelectedIndex], levels[claudeWeekly.SelectedIndex], awayOn.IsChecked == true);
            try
            {
                if (Install.AtLogin != login.IsChecked) Install.Login(login.IsChecked == true);
                Install.Save(next);
            }
            catch (Exception) { error.Text = "Windows couldn’t save these settings. Check sign-in permissions."; error.Visibility = Visibility.Visible; return; }
            bool resetNotices = prefs.Names != next.Names || prefs.Alerts != next.Alerts;
            bool restart = resetNotices || prefs.Away != next.Away;
            if (restart)
            {
                away.Finish(true);
                if (!next.Away || (!next.Names && prefs.Names)) away.Clear();
                if (icon != null) icon.Text = "wtftokens · Open usage";
            }
            if (resetNotices)
            {
                alerts.History.Clear();
                pending.Clear();
                NextBanner();
            }
            prefs = next;
            if (restart) Monitor();
            welcome = false;
            Open(0);
        }, true));
        Add(body, Row(Button("Preview alert", () => Enqueue(new(false, "Above your usual usage", "Sample chat · 125K tokens in 5 min", DateTimeOffset.Now))),
            Button("Quit", () => { icon?.Dispose(); icon = null; Shutdown(); })));
    }

    void History()
    {
        Header();
        if (prefs.Away)
        {
            var summary = Column(Text("While you were away", 17, null, true));
            if (away.Latest is { } r)
            {
                Add(summary, Text($"{DateTimeOffset.FromUnixTimeSeconds(r.Start).LocalDateTime:g} · {r.Chats.Count} active · {r.Flagged.Count} flagged", 13, Muted));
                Add(summary, Text((r.Partial ? "Partial check. " : "") + "Nothing was paused.", 12, Muted));
                foreach (var finding in r.Findings) Add(summary, Text(finding, 13));
                Add(summary, Button("Clear report", () => { away.Clear(); Open(1); }));
            }
            else Add(summary, Text(away.Unavailable ? "Waiting for the Windows idle timer." : "After 10 minutes away, any activity will appear here when you return.", 13, Muted));
            Add(body, Card(summary));
        }
        Add(body, Text("Recent alerts", 24, null, true), 18);
        Add(body, Text("The last five alerts from this run.", 13, Muted));
        if (alerts.History.Count == 0)
            Add(body, Card(Text(prefs.Alerts ? "No alerts yet." : "Turn on alerts in Settings to catch unusual usage.", 14)));
        foreach (var n in alerts.History.Reverse())
        {
            var entry = Column(Text($"{(n.Claude ? "Claude Code" : "Codex")}   ·   {n.At.LocalDateTime:g}", 12, Muted),
                Text(n.Headline, 16, null, true), Text(n.Detail, 13, Muted));
            if (n.Destination != null) Add(entry, Button("Open chat", () => Visit(n.Claude, n.Destination)));
            Add(body, Card(entry));
        }
        Add(body, Button("Alert settings", () => Open(2)));
    }

    async void Load(bool first = false)
    {
        request?.Cancel();
        using var job = new CancellationTokenSource(TimeSpan.FromSeconds(45));
        request = job;
        loading = true;
        if (first) Draw(null, "Reading local usage…", true);
        try
        {
            var report = await engine.Load(claude, prefs.Names, days, job.Token,
                claude ? quota.Load(DateTimeOffset.UtcNow.ToUnixTimeSeconds()) : null);
            if (request == job && !job.IsCancellationRequested) Draw(report, "");
        }
        catch (Exception)
        {
            if (request == job && panel.IsVisible)
                Draw(null, "No readable history yet. Send a message in " + (claude ? "Claude Code" : "Codex") + " on this PC, then refresh.");
        }
        finally
        {
            if (request == job) { request = null; loading = false; }
        }
    }

    FrameworkElement ConnectionCard(bool hasReadings)
    {
        var state = quota.State;
        var connected = state == Connection.Connected;
        var detail = Text(state switch
        {
            Connection.Custom => "Claude already has a custom status line. We’ll leave it alone.",
            Connection.Unavailable => "Can’t safely update Claude’s settings. Your chat totals still work.",
            Connection.Connected when hasReadings => "Connected · Readings stay on this PC.",
            Connection.Connected => "Connected. Restart Claude Code and send a message. Supported plans share limit readings.",
            _ => "Connect adds a local Claude Code status line for 5-hour and weekly limits. Only percentages and times are saved."
        }, 12, Muted);
        var box = Column(Text("Claude plan limits", 14, null, true), detail);
        if (state is Connection.Off or Connection.Connected)
            Add(box, Button(connected ? "Disconnect" : "Connect", () =>
            {
                try { quota.Connect(!connected); alerts.Gap(); Load(true); }
                catch (Exception) { detail.Text = "Couldn’t change the connection. Refresh to check your status line."; }
            }, !connected));
        return Card(box);
    }

    void Draw(Report? report, string message, bool firstLoad = false)
    {
        Header();
        var tabs = new UniformGrid { Columns = 2 };
        tabs.Children.Add(Button("Codex", () => { claude = false; Open(0); }, !claude));
        tabs.Children.Add(Button("Claude Code", () => { claude = true; Open(0); }, claude));
        Add(body, tabs, 16);
        if (handoffError != null) { Add(body, Text(handoffError, 13, Urgent)); if (report != null) handoffError = null; }
        if (away.Unread) Add(body, Button("While you were away  →  Review activity", () => Open(1)));
        if (offline) Add(body, Text("Alerts paused. Retrying the monitor…", 13, Urgent));
        if (claude && (report == null && !firstLoad || report?.Windows.Length == 0))
            Add(body, ConnectionCard(false));
        if (report == null) Add(body, Card(Text(message, 14, Muted)));
        else
        {
            var hero = Column();
            foreach (var limit in report.Windows.OrderByDescending(w => w.Reading.Minutes))
            {
                var r = limit.Reading;
                string period = r.Minutes == 300 ? "5 hours" : "Weekly";
                string remaining = limit.Expired ? "Waiting for update" : $"{100 - r.Used:0.#}% left";
                Add(hero, Row(Text(period, 15, Brushes.WhiteSmoke, true), Text(remaining, 20, Brushes.White, true)), 14);
                if (!limit.Expired)
                {
                    Add(hero, Bar((100 - r.Used) / 100, true), 7);
                    string stale = limit.AgeSeconds > 120 ? "Last reported  ·  " : "";
                    Add(hero, Text($"{stale}Resets {DateTimeOffset.FromUnixTimeSeconds(r.Reset).LocalDateTime:ddd, MMM d · HH:mm}", 12, Brushes.LightGray), 6);
                }
            }
            if (report.Forecast?.RunsOut is long end)
                Add(hero, Text($"At this pace you may run out {DateTimeOffset.FromUnixTimeSeconds(end).LocalDateTime:ddd, MMM d}.", 13, Brushes.White, true));
            else if (report.Forecast?.DailyRate is double rate)
                Add(hero, Text($"At {rate:0.#} points a day, you’re on track for the weekly reset.", 13, Brushes.WhiteSmoke));
            else if (report.Forecast?.DailyBudget is double budget)
                Add(hero, Text($"About {budget:0.#}% a day until your weekly reset.", 13, Brushes.WhiteSmoke));
            ulong work = report.Chats.Aggregate(0UL, (s, c) => s + c.Work);
            if (hero.Children.Count == 0)
            {
                Add(hero, Text($"{Wire.Count(work)} fresh tokens", 25, Brushes.White, true));
                Add(hero, Text(claude ? "Local Claude Code usage. Waiting for plan readings." : "Waiting for Codex to report plan limits.", 13, Brushes.LightGray));
            }
            Add(body, Card(hero, true), 14);
            Add(body, Row(Text("Where did my usage go?", 16, null, true),
                Button(days == 1 ? "Today ⇄" : "7 days ⇄", () => { days = days == 1 ? 7 : 1; Open(0); })), 17);
            Add(body, Text($"{work:N0} fresh tokens  ·  {report.Active} active now", 13, Muted), 4);
            if (report.Partial) Add(body, Text("Some history was incomplete. Totals may be low.", 12, Muted));
            var list = Column();
            int i = 0;
            foreach (var c in report.Chats.Take(20))
            {
                string label = (prefs.Names ? Wire.Label(c.Title) ?? Wire.Label(c.Project) : null)
                    ?? $"Chat · {DateTimeOffset.FromUnixTimeSeconds(c.Started).LocalDateTime:ddd HH:mm}";
                FrameworkElement amount = Text(Wire.Count(c.Work), 14, null, true);
                if (ChatLink.Id(c.Destination) is string destination)
                {
                    var provider = claude;
                    amount = Row(amount, Button("Open chat", () => Visit(provider, destination)));
                }
                Add(list, Row(Text(label, 14, null, true), amount), i++ == 0 ? 0 : 16);
                Add(list, Bar(work == 0 ? 0 : (double)c.Work / work), 6);
                if (c.Helpers > 0 || c.Retries > 0)
                    Add(list, Text($"{Wire.Count(c.Helpers)} from helpers  ·  {c.Retries} retry loops", 12, c.Retries > 0 ? Urgent : Muted), 5);
            }
            if (i == 0) Add(list, Text("No activity recorded for this period.", 14, Muted));
            if (report.Chats.Length > i) Add(list, Text($"Showing the {i} busiest chats.", 12, Muted));
            Add(body, Card(list));
        }
        if (claude && report?.Windows.Length > 0) Add(body, ConnectionCard(true));
        Add(body, Row(Text("On this PC  ·  Excludes reused text", 12, Muted), Button("Refresh", () => Load(true))));
    }
}
