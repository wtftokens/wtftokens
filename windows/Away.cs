using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace WtfTokens;

record Work(ulong Root, ulong Thread, long At, ulong Tokens, string? Reason, string? Title);
record AwayFrame(long Sampled, Work[]? Codex, Work[]? Claude);

static class IdleTimer
{
    [StructLayout(LayoutKind.Sequential)]
    struct InputInfo { public uint Size, Time; }

    [DllImport("user32.dll", ExactSpelling = true)]
    static extern bool GetLastInputInfo(ref InputInfo input);

    public static long? Seconds()
    {
        var info = new InputInfo { Size = (uint)Marshal.SizeOf<InputInfo>() };
        if (!GetLastInputInfo(ref info)) return null;
        uint elapsed = unchecked((uint)Environment.TickCount64 - info.Time);
        return elapsed > int.MaxValue ? null : elapsed / 1000;
    }
}

// Observation only. Engine labels are meaningful only for this watcher process.
sealed class AwayMode
{
    public sealed class Summary(long start)
    {
        public readonly long Start = start;
        public long End = start;
        public bool Partial;
        public readonly HashSet<(bool, ulong)> Chats = new(), Flagged = new();
        public readonly List<string> Findings = new();
    }
    Dictionary<(bool, ulong), Work> previous = new();
    Summary? current;
    public Summary? Latest { get; private set; }
    public bool Unread { get; private set; }
    public bool Active => current != null;
    public bool Unavailable { get; private set; }
    public void Clear() { Latest = null; Unread = false; }
    public void MarkRead() => Unread = false;

    public void Finish(bool partial)
    {
        if (current != null && current.Chats.Count > 0)
        {
            current.Partial = partial;
            Latest = current;
            Unread = current.Flagged.Count > 0;
        }
        previous.Clear();
        current = null;
    }

    public void Prune(long now)
    {
        if (Latest != null && (now < Latest.End || now - Latest.End >= 86400)) Clear();
    }

    public void Observe(AwayFrame? frame, long now, long? idle, bool names)
    {
        Unavailable = idle == null;
        if (current != null && (now - current.End is < 0 or > 20)) Finish(true);
        Prune(now);
        if (idle is null or < 0 || frame == null || now - frame.Sampled is < 0 or > 20 ||
            (frame.Codex == null && frame.Claude == null)) { Finish(true); return; }
        if (idle < 600) { Finish(false); return; }
        current ??= new(Math.Max(now - idle.Value + 600, frame.Sampled));
        current.End = now;
        var next = new Dictionary<(bool, ulong), Work>();
        foreach (var (claude, rows) in new[] { (false, frame.Codex), (true, frame.Claude) })
            foreach (var row in rows ?? [])
            {
                if (row.At < current.Start || now - row.At is < 0 or > 60) continue;
                var root = (claude, row.Root);
                var thread = (claude, row.Thread);
                current.Chats.Add(root);
                if (row.Reason is not ("retry" or "runaway" or "unusual" or "sustained") || current.Flagged.Contains(root)) continue;
                if (!previous.TryGetValue(thread, out var first) || first.Root != row.Root || first.Reason != row.Reason || row.At < first.At)
                {
                    next[thread] = row with { Title = null };
                    continue;
                }
                if (row.At - first.At < 30) { next[thread] = first; continue; }
                current.Flagged.Add(root);
                string label = claude ? "Claude Code" : "Codex";
                if (row.Root != row.Thread) label += " helper";
                if (names && Wire.Label(row.Title) is string title) label += " · " + title;
                string why = row.Reason == "retry" ? "Repeated failures" : "Sustained high use";
                current.Findings.Insert(0, $"{label}\n{why} · {Wire.Count(row.Tokens)} tokens in 5 min");
                if (current.Findings.Count > 5) current.Findings.RemoveAt(5);
            }
        previous = next;
    }
}
