using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Serialization;

namespace WtfTokens;

record Activity([property: JsonPropertyName("codexIdle")] bool CodexIdle, [property: JsonPropertyName("claudeIdle")] bool ClaudeIdle = false);

// An account change is only unexplained after uninterrupted quiet observations.
// Missing heartbeats, sleep, local token changes and new reset windows break the chain.
sealed class QuietUsage
{
    sealed class Track
    {
        public readonly Queue<Reading> Samples = new();
        public long? Pending;
    }

    readonly Dictionary<int, Track> tracks = new();
    long previous, mutedUntil;
    public void Clear() => tracks.Clear();

    public Notice? Check(bool claude, Limit[] windows, bool idle, Options prefs, DateTimeOffset now, bool low)
    {
        long t = now.ToUnixTimeSeconds();
        if (t < previous || t - previous > 20) Clear();
        previous = t;
        if (low || !idle || t < mutedUntil)
        {
            Clear();
            return null;
        }
        foreach (int minutes in new[] { 300, 10080 })
        {
            int threshold = prefs.Threshold(claude, minutes);
            var w = windows.FirstOrDefault(x => x.Reading.Minutes == minutes);
            tracks.Remove(minutes, out var track);
            if (threshold == 0 || w is null || w.Expired) continue;
            var r = w.Reading;
            if (r.At > t || t - r.At > 900 || r.Reset <= t || r.Reset > r.At + 60 * minutes) continue;
            if (track?.Samples.LastOrDefault() is Reading last &&
                (last.At > r.At || last.Used > r.Used || Math.Abs(track.Samples.Peek().Reset - r.Reset) > 60 ||
                (last.At == r.At && last.Used != r.Used))) track = null;
            track ??= new();
            while (track.Samples.TryPeek(out var old) && r.At - old.At > 900) track.Samples.Dequeue();
            if (track.Samples.LastOrDefault()?.At != r.At)
            {
                if (t - r.At > 15) continue;
                track.Samples.Enqueue(r);
            }
            tracks[minutes] = track;
            double delta = r.Used - track.Samples.Peek().Used;
            if (delta < 5) { track.Pending = null; continue; }
            track.Pending ??= t;
            if (t - track.Pending < 60 || t - r.At > 120) continue;
            mutedUntil = t + 3600;
            Clear();
            string period = minutes == 300 ? "5-hour" : "Weekly";
            return new(claude, $"{period} allowance fell {delta:0.#} points",
                "No matching activity on this PC. Check your other devices.", now);
        }
        return null;
    }
}
