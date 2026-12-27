using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using static WtfTokens.Ui;

namespace WtfTokens;

partial class Tray
{
    readonly List<ChatBudget> codexPlans = new(), claudePlans = new();
    List<ChatBudget> ForProvider(bool source) => source ? claudePlans : codexPlans;
    List<ChatBudget> Plans => ForProvider(claude);
    readonly HashSet<bool> storageErrors = new();
    bool HasBudgets => codexPlans.Count + claudePlans.Count > 0;

    readonly Reminders[] reminders = [Reminders.Local(false, Install.Exe), Reminders.Local(true, Install.Exe)];
    Reminders Reminder(bool source) => reminders[source ? 1 : 0];

    void SavePlans(bool source, ChatBudget[]? reached = null, HashSet<ChatBudget>? rapid = null)
    {
        try
        {
            var plans = ForProvider(source);
            Install.SaveBudgets(source, plans.Count == 0 ? null : alerts.EncodePlans(source, plans));
            Reminder(source).Sync(plans.ToArray(), reached ?? [], rapid);
            storageErrors.Remove(source);
        }
        catch (Exception) { storageErrors.Add(source); }
    }

    void RestorePlans()
    {
        foreach (bool source in new[] { false, true })
        {
            try
            {
                if (Install.ReadBudgets(source) is not byte[] data) continue;
                var plans = ForProvider(source);
                plans.AddRange(alerts.RestorePlans(source, data, DateTimeOffset.UtcNow));
                if (plans.Count == 0 || !data.SequenceEqual(alerts.EncodePlans(source, plans)))
                    SavePlans(source);
            }
            catch (Exception) { storageErrors.Add(source); }
        }
        if (HasBudgets) refresh.Start();
    }

    void ExpirePlans()
    {
        long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        foreach (bool source in new[] { false, true })
        {
            var plans = ForProvider(source);
            foreach (var plan in plans.Where(p => p.Reset <= now)) alerts.Remove(source, plan);
            if (plans.RemoveAll(p => p.Reset <= now) > 0) SavePlans(source);
        }
    }

    readonly HashSet<bool> checking = new();
    bool Watching(bool source) => (prefs.Alerts || Reminder(source).Enabled) && ForProvider(source)
        .Any(plan => alerts.Pending(source, plan, DateTimeOffset.UtcNow));

    Report CheckBudgets(bool source, ChatBudget[] requested, Report report)
    {
        var plans = ForProvider(source);
        if (!plans.SequenceEqual(requested) || report.Budgets is not { } values || values.Length != requested.Length)
            return report with { Budgets = null };
        var now = DateTimeOffset.UtcNow;
        var kept = new List<BudgetReading?>();
        foreach (var (plan, value) in requested.Zip(values))
        {
            if (plan.Reset <= now.ToUnixTimeSeconds())
            {
                alerts.Remove(source, plan);
                plans.Remove(plan);
            }
            else kept.Add(value);
        }
        var current = report with { Budgets = kept.ToArray() };
        var pending = plans.Where(p => alerts.Pending(source, p, now)).ToArray();
        var notices = alerts.Budgets(source, plans.ToArray(), current, prefs, now).ToArray();
        var reached = pending.Where(p => !alerts.Pending(source, p, now)).ToArray();
        if (plans.Count != requested.Length || reached.Length > 0)
            SavePlans(source, reached, plans.Where((_, i) => kept[i]?.Rapid == true).ToHashSet());
        foreach (var notice in notices) Enqueue(notice);
        return current;
    }

    async void PollBudgets(bool source)
    {
        if (!Watching(source) || !checking.Add(source)) return;
        var requested = ForProvider(source).ToArray();
        using var job = new CancellationTokenSource(TimeSpan.FromSeconds(45));
        try
        {
            var report = await engine.Load(source, prefs.Names, Period.Week, job.Token,
                source ? quota.Load(DateTimeOffset.UtcNow.ToUnixTimeSeconds()) : null, requested);
            if (!job.IsCancellationRequested) CheckBudgets(source, requested, report);
        }
        catch (Exception) { /* Retry on the next tick without logging private data. */ }
        finally { checking.Remove(source); }
    }

    void Tick()
    {
        ExpirePlans();
        bool visible = page == 0 && !welcome && panel.IsVisible;
        if (visible && !loading) Load();
        if (!visible || claude) PollBudgets(false);
        if (!visible || !claude) PollBudgets(true);
        if (!visible && !HasBudgets) refresh.Stop();
    }

    void BudgetControl(StackPanel detail, Chat chat, string id, Report report)
    {
        if (Plans.Any(p => p.Id == id)) return;
        if (Plans.Count >= 32)
        {
            Add(detail, Text("Remove a budget to add another.", 12, Muted));
            return;
        }
        Add(detail, Text("Set a weekly budget for this chat", 13, null, true));
        var week = Array.Find(report.Windows, w => w.Reading.Minutes == 10080 && !w.Expired);
        if (week == null)
        {
            Add(detail, Text(claude ? "Connect Claude Code in Settings and wait for a weekly update." : "Use Codex and wait for a weekly update.", 12, Muted));
            return;
        }
        Add(detail, Text("From now until reset. Includes helpers. Enable alerts for a chime and banner. Nothing pauses.", 12, Muted), 3);
        var choices = new UniformGrid { Rows = 1 };
        foreach (int limit in new[] { 5, 10, 20, 30, 50 })
        {
            var option = Button($"{limit}%", () =>
            {
                if (Plans.Count >= 32 || Plans.Any(p => p.Id == id)) return;
                var now = DateTimeOffset.UtcNow;
                if (week.Reading.Reset > now.ToUnixTimeSeconds())
                {
                    Plans.Add(new(id, now.ToUnixTimeMilliseconds(), limit, week.Reading.Reset, chat.Started));
                    SavePlans(claude);
                }
                Load(true);
            });
            option.Padding = new System.Windows.Thickness(2, 7, 2, 7);
            choices.Children.Add(option);
        }
        Add(detail, choices);
    }

    void BudgetSummary(Report report)
    {
        if (storageErrors.Contains(claude))
            Add(body, Text("Windows couldn’t save or load your budgets. Check them after restarting.", 12, Urgent));
        if (Plans.Count == 0) return;
        var box = Column(Text("Session budgets · Preview", 15, null, true),
            Text("Estimates based on your account while this chat works. Chats keep running. Budgets stay on this device until your weekly reset.", 12, Muted));
        for (int i = 0; i < Plans.Count; i++)
        {
            var plan = Plans[i];
            var chat = report.Chats.FirstOrDefault(c => ChatLink.Id(c.Destination) == plan.Id);
            var name = Dashboard.Name(chat?.Title, chat?.Project, plan.Started, prefs.Names);
            Add(box, Row(Text(name, 13, null, true), Button("Remove", () =>
            {
                alerts.Remove(claude, plan);
                Plans.Remove(plan);
                SavePlans(claude);
                Load(true);
            })));
            if (report.Budgets?.Length == Plans.Count && report.Budgets[i] is BudgetReading reading)
            {
                if (reading.Ended)
                    Add(box, Text("Waiting for a matching weekly reading."));
                else if (reading.Updated is not long at)
                    Add(box, Text($"{plan.Limit}% of your week · Waiting for a weekly update"));
                else
                {
                    Add(box, Bar(Math.Min(1, reading.Used / plan.Limit)), 3);
                    Add(box, Text($"About {reading.Used:0.##}% of your week · {plan.Limit}% budget", 13, null, true), 4);
                    if (reading.Shared > 0)
                        Add(box, Text($"Another {reading.Shared:0.##}% overlapped with other chats and is excluded.", 12, Muted), 3);
                    if (reading.Crossed is long ms)
                        Add(box, Text($"Estimated budget reached {DateTimeOffset.FromUnixTimeMilliseconds(ms).LocalDateTime:g}", 12, null, true), 3);
                    if (reading.Partial) Add(box, Text("Some usage could not be verified.", 12, Muted), 3);
                    if (DateTimeOffset.UtcNow.ToUnixTimeSeconds() - at > 120)
                        Add(box, Text($"Last update {Dashboard.Moment(at)}", 12, Muted), 3);
                }
            }
            else Add(box, Text("No reliable reading yet.", 12, Muted));
            Add(box, Text($"Since {DateTimeOffset.FromUnixTimeMilliseconds(plan.Start).LocalDateTime:g}", 12, Muted), 3);
        }
        Add(body, Card(box));
    }
}
