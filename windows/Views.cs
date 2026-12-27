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
        var alertsOn = new CheckBox { Content = "Alert me to chat budgets, unusual usage and low limits", IsChecked = prefs.Alerts };
        var login = new CheckBox { Content = "Open at sign-in", IsChecked = Install.AtLogin };
        var awayOn = new CheckBox { Content = "Away Mode", IsChecked = prefs.Away };
        Add(body, Card(Column(login, names, alertsOn, awayOn,
            Text("After 10 minutes away, see what kept running in Alerts. Nothing gets paused.", 12, Muted))));
        if (!welcome)
        {
            var modes = Column(Text("Session budgets", 15, null, true),
                Text("Shadow only alerts you. Autonomous also adds one reminder to the AI’s next supported tool result or prompt. Nothing pauses.", 13, Muted),
                Text("Switching on adds local hooks for that provider immediately. Restart it and review any permission request. Existing custom hooks stay untouched.", 12, Muted));
            foreach (bool source in new[] { false, true })
            {
                var service = Reminder(source);
                var provider = source ? "Claude Code" : "Codex";
                var status = Text("", 12, Muted);
                string Label() => provider + (service.Enabled ? " · Switch to Shadow" : " · Enable Autonomous");
                var switchMode = new Button { Content = Label() };
                switchMode.Click += (_, _) =>
                {
                    try
                    {
                        service.Set(!service.Enabled);
                        status.Text = service.Enabled ? "Restart " + provider + " to load reminders." : "Shadow mode is on.";
                    }
                    catch (Exception) { status.Text = "Check provider settings. Existing custom hooks can’t be replaced."; }
                    switchMode.Content = Label();
                };
                Add(modes, switchMode);
                Add(modes, status, 2);
            }
            Add(body, Card(modes));
        }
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
        if (!welcome && quota.State == Connection.Connected) Add(body, ConnectionCard(true));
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
            var source = claude;
            var requested = Plans.ToArray();
            var report = await engine.Load(source, prefs.Names, dashboard.Range, job.Token,
                claude ? quota.Load(DateTimeOffset.UtcNow.ToUnixTimeSeconds()) : null, requested);
            if (request == job && !job.IsCancellationRequested && source == claude)
            {
                Draw(CheckBudgets(source, requested, report), "");
            }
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
                try
                {
                    quota.Connect(!connected);
                    alerts.Gap();
                    if (page == 0) Load(true);
                    else
                    {
                        box.Children.RemoveAt(box.Children.Count - 1);
                        detail.Text = "Disconnected. Reconnect from the Claude Code tab.";
                    }
                }
                catch (Exception) { detail.Text = "Couldn’t change the connection. Refresh to check your status line."; }
            }, !connected));
        return Card(box);
    }

    static Border Divider(bool dark = false) => new()
    {
        Height = 1, Background = dark ? Brushes.DimGray : Brushes.Gainsboro
    };

    static Button Flat(string name, FrameworkElement content, Action action, bool dark = false)
    {
        var button = Button(name, action);
        System.Windows.Automation.AutomationProperties.SetName(button, name);
        button.Content = content;
        button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        button.Background = Brushes.Transparent;
        button.Foreground = dark ? Brushes.White : Brushes.Black;
        button.Padding = new Thickness(5, dark ? 4 : 10, 5, dark ? 4 : 10);
        return button;
    }

    // Inherit the button's foreground so the hover state stays legible.
    static TextBlock Caption(string text, double size = 14) =>
        new() { Text = text, FontSize = size, VerticalAlignment = VerticalAlignment.Center,
                TextTrimming = TextTrimming.CharacterEllipsis };

    static StackPanel Disclosure(string name, FrameworkElement label, FrameworkElement detail,
        bool expanded, Action<bool> remember, bool dark = false)
    {
        var arrow = Caption("");
        void Show(bool open)
        {
            detail.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
            arrow.Text = open ? "−" : "+";
        }
        Show(expanded);
        var toggle = Flat(name, Row(label, arrow), () =>
        {
            expanded = !expanded;
            Show(expanded);
            remember(expanded);
        }, dark);
        return Column(toggle, detail);
    }

    void Overview(Report report)
    {
        var week = report.Windows.FirstOrDefault(w => w.Reading.Minutes == 10080);
        var shortTerm = report.Windows.FirstOrDefault(w => w.Reading.Minutes == 300);
        if (claude && !report.Windows.Any(w => !w.Expired))
            Add(body, ConnectionCard(false));
        else
        {
            var hero = Column();
            foreach (var limit in new[] { week, shortTerm })
            {
                if (limit == null) continue;
                bool weekly = limit.Reading.Minutes == 10080;
                if (hero.Children.Count > 0) Add(hero, Divider(true), 12);
                var amount = Text(Dashboard.Remaining(limit), weekly && !limit.Expired ? 28 : 16, Brushes.White, true);
                var period = Text(weekly ? "Weekly" : "5 hours", 13, Brushes.WhiteSmoke, true);
                if (weekly)
                {
                    Add(hero, limit.Expired ? period : Row(period,
                        Text("Resets " + Dashboard.Moment(limit.Reading.Reset), 12, Brushes.LightGray)));
                    Add(hero, amount, 2);
                }
                else Add(hero, Row(period, amount));
                if (limit.Expired) continue;
                if (weekly) Add(hero, Bar(1 - limit.Reading.Used / 100, true), 7);
                else Add(hero, Text("Resets " + Dashboard.Moment(limit.Reading.Reset), 12, Brushes.LightGray), 5);
                if (Dashboard.Age(limit) is string stale) Add(hero, Text(stale, 12, Brushes.WhiteSmoke), 3);
                if (weekly && limit.Reading.Used >= 100)
                    Add(hero, Text("Weekly limit reached", 13, Brushes.White), 5);
                else if (weekly && Dashboard.Outlook(report.Forecast) is string outlook)
                {
                    var detail = Column();
                    if (report.Forecast?.DailyRate is double rate)
                        Add(detail, Text($"Recent average · {rate:0.#}% per day", 12, Brushes.WhiteSmoke));
                    if (report.Forecast?.DailyBudget is double budget)
                        Add(detail, Text($"To last until reset · {budget:0.#}% per day", 12, Brushes.WhiteSmoke), 4);
                    if (limit.AgeSeconds <= 120) Add(detail, Text("Updated in the last 2 minutes", 12, Brushes.LightGray), 4);
                    Add(hero, Disclosure(outlook, Caption(outlook, 13), detail, dashboard.Details, x => dashboard.Details = x, true), 6);
                }
            }
            if (hero.Children.Count == 0)
            {
                Add(hero, Text($"{Wire.Count(Total(report))} new tokens today", 22, Brushes.White, true));
                Add(hero, Text("Waiting for Codex to report plan limits.", 13, Brushes.LightGray));
            }
            Add(body, Card(hero, true), 14);
        }

        void Link(Section view, string glyph, string note = "")
        {
            var next = new Dashboard(view);
            var title = next.Title(claude);
            var icon = Caption(glyph, 16);
            icon.FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets");
            icon.Width = 30;
            var line = new DockPanel();
            line.Children.Add(icon);
            line.Children.Add(Row(Caption(title), Caption(note + "   ›", 13)));
            Add(body, Flat(title, line, () => Open(0, next)), view == Section.Chats ? 9 : 1);
        }
        Link(Section.Chats, "\uE8BD", !claude && report.Active > 0 ? $"{report.Active} active" : "");
        Add(body, Divider(), 1);
        Link(Section.Week, "\uE9D2");
        Add(body, Divider(), 1);
        Link(Section.Spikes, "\uE9D9", report.Alerts is { Length: > 0 } ? "Check now" : "");
    }

    static ulong Total(Report report) => report.Chats.Aggregate(0UL, (sum, c) => sum + c.Work);

    void WeeklySummary(Weekly week, Report report, ulong work)
    {
        var card = Column(Text("NEW TOKENS ON THIS PC", 11, Brushes.LightGray, true),
                          Text(week.Headline, 23, Brushes.White, true));
        double scale = Math.Max(1UL, Math.Max(work, week.Previous));
        void Line(string label, ulong amount)
        {
            Add(card, Row(Text(label, 13, Brushes.WhiteSmoke), Text(Wire.Count(amount), 14, Brushes.White, true)));
            Add(card, Bar(amount / scale, true), 5);
        }
        Line("Last 7 days", work);
        Line("7 days before", week.Previous);
        Add(card, Text(week.Detail, 13, Brushes.White, true));
        if (report.Partial) Add(card, Text("Incomplete records. Totals may be low.", 12, Brushes.WhiteSmoke));
        var helpers = report.Chats.Aggregate(0UL, (sum, c) => sum + c.Helpers);
        var detail = Column(Text($"Helpers used {Wire.Count(helpers)} tokens, previously {Wire.Count(week.PreviousHelpers)}.", 13, Brushes.WhiteSmoke),
            Text("Excludes reused text. Your plan may count usage differently.", 12, Brushes.LightGray));
        Add(card, Disclosure("How we count", Caption("How we count", 13), detail, dashboard.Details, x => dashboard.Details = x, true));
        Add(body, Card(card, true));
        Add(body, Text("Chats in the last 7 days", 16, null, true), 17);
    }

    void Breakdown(Report report)
    {
        ulong work = Total(report);
        bool review = dashboard.View == Section.Spikes;
        var warnings = review && dashboard.Range == Period.Today ? report.Alerts ?? [] : Array.Empty<Warning>();
        if (dashboard.View == Section.Week && report.Weekly is Weekly week)
            WeeklySummary(week, report, work);
        else
        {
            if (review)
            {
                foreach (var alert in warnings)
                {
                    var name = Dashboard.Name(alert.Title, alert.Project, alert.Started, prefs.Names);
                    Add(body, Card(Column(Text("Check now · " + name, 14, Brushes.White, true),
                        Text((alert.Helper ? "Helper · " : "") + alert.Advice, 13, Brushes.WhiteSmoke)), true));
                }
                Add(body, Text("Spikes show 50,000 or more new tokens in five minutes. A big task can explain a spike."
                    + (claude ? "" : " A retry loop means the same action failed at least three times in two minutes."), 13, Muted));
            }
            else
                Add(body, Text($"{work:N0} new tokens · Excludes reused text", 13, Muted));
            if (report.Partial) Add(body, Text("Incomplete records. Totals may be low.", 12, Muted));
        }
        var chats = review ? Dashboard.Review(report, claude).ToArray() : report.Chats;
        var list = Column();
        foreach (var c in chats.Take(20))
        {
            var name = Dashboard.Name(c, prefs.Names);
            var detail = Column(Text($"Started {Dashboard.Moment(c.Started)}", 12, Muted));
            if (c.PreviousWork is ulong before)
                Add(detail, Text(before == 0 ? "No work recorded the week before" : $"Week before · {Wire.Count(before)} tokens", 12, Muted), 4);
            if (c.Helpers > 0) Add(detail, Text($"{Wire.Count(c.Helpers)} tokens from helpers", 12, Muted), 4);
            if (!review && c.Retries > 0) Add(detail, Text($"Retry loops · {c.Retries}", 12, Urgent), 4);
            if (ChatLink.Id(c.Destination) is string destination)
            {
                var provider = claude;
                if (dashboard.View is Section.Chats or Section.Week)
                    BudgetControl(detail, c, destination, report);
                Add(detail, Button("Open chat", () => Visit(provider, destination)));
            }
            var key = (c.Started, c.Destination, name);
            double share = work == 0 ? 0 : (double)c.Work / work;
            var label = Row(Caption(name), Caption(Wire.Count(c.Work) + (review ? " total" : $" · {share:P0}"), 12));
            Add(list, Disclosure(name, label, detail, dashboard.Expanded.Contains(key), open =>
            {
                if (open) dashboard.Expanded.Add(key);
                else dashboard.Expanded.Remove(key);
            }), 6);
            if (!review) Add(list, Bar(share), 1);
            else
            {
                if (Dashboard.Spiked(c))
                    Add(list, Text($"{(c.HelperPeak ? "Helper" : "Main chat")} · {Wire.Count(c.Peak)} in 5 min · {Dashboard.Moment(c.PeakAt)}", 12, Muted), 3);
                if (!claude && c.Retries > 0)
                    Add(list, Text($"Retry loops · {c.Retries}. Check the error before trying again.", 12, Urgent), 3);
            }
        }
        if (chats.Length == 0 && warnings.Length == 0)
            Add(list, Text(review ? "Nothing to review for this period." : "No activity recorded for this period.", 14, Muted));
        if (chats.Length > 20) Add(list, Text($"Showing 20 of {chats.Length} chats.", 12, Muted));
        if (list.Children.Count > 0) Add(body, Card(list));
    }

    void Draw(Report? report, string message, bool firstLoad = false)
    {
        Header();
        var tabs = new UniformGrid { Columns = 2 };
        void Select(bool provider)
        {
            claude = provider;
            Open(0, new Dashboard(dashboard.View, dashboard.Range));
        }
        tabs.Children.Add(Button("Codex", () => Select(false), !claude));
        tabs.Children.Add(Button("Claude Code", () => Select(true), claude));
        Add(body, tabs, 16);
        bool home = dashboard.View == Section.Overview;
        if (!home)
        {
            Add(body, Row(Text(dashboard.Title(claude), 18, null, true), Button("Back", () => Open(0))));
            if (dashboard.View != Section.Week)
            {
                var periods = new UniformGrid { Rows = 1 };
                void Choice(Period period, string label)
                {
                    var choice = Button(label, () => Open(0, new Dashboard(dashboard.View, period)), dashboard.Range == period);
                    choice.Padding = new Thickness(3, 7, 3, 7);
                    periods.Children.Add(choice);
                }
                if (dashboard.View == Section.Chats) Choice(Period.Recent, "Last hour");
                Choice(Period.Today, "Today");
                Choice(Period.Yesterday, "Yesterday");
                Choice(Period.All, "All time");
                Add(body, periods);
            }
        }
        if (handoffError != null) { Add(body, Text(handoffError, 13, Urgent)); if (report != null) handoffError = null; }
        if (away.Unread) Add(body, Button("While you were away  →  Review activity", () => Open(1)));
        if (offline) Add(body, Text("Alerts paused. Retrying the monitor…", 13, Urgent));
        if (report == null)
        {
            Add(body, Card(Text(message, 14, Muted)));
            if (home && claude && !firstLoad) Add(body, ConnectionCard(false));
        }
        else if (home) Overview(report);
        else
        {
            if (dashboard.View is Section.Chats or Section.Week) BudgetSummary(report);
            Breakdown(report);
        }
        var footer = Row(Text("On this PC", 12, Muted), Button("Refresh", () => Load(true)));
        Add(body, footer);
    }
}
