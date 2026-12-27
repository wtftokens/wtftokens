using System;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;

namespace WtfTokens;

// A private outbox is also the user's opt-in. Provider configuration alone
// cannot enable reminders. Only the two supported events can consume one.
sealed class Reminders(bool claude, string config, string folder, string executable)
{
    static readonly string[] Events = ["PostToolUse", "UserPromptSubmit"];
    readonly string settings = Path.Combine(config, claude ? "settings.json" : "hooks.json");
    readonly string queue = Path.Combine(folder, claude ? "claude-reminders.json" : "codex-reminders.json");
    readonly ClaudeQuota files = new(config, folder, executable);
    sealed record Entry(string Id, long Start, int Limit, long Reset, bool Rapid = false);

    public static Reminders Local(bool source, string exe)
    {
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        var path = Environment.GetEnvironmentVariable(source ? "CLAUDE_CONFIG_DIR" : "CODEX_HOME");
        return new(source, string.IsNullOrWhiteSpace(path) ? Path.Combine(home, source ? ".claude" : ".codex") : path,
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "wtftokens"), exe);
    }

    JsonObject Hooks()
    {
        var command = files.Command("--budget-reminder " + (claude ? "claude" : "codex"));
        var hooks = new JsonObject();
        foreach (string name in Events)
            hooks[name] = JsonSerializer.SerializeToNode(new[] { new { hooks = new[] { new { type = "command", command, timeout = 5 } } } });
        return hooks;
    }

    (byte[]? raw, JsonObject obj) Config()
    {
        if (!Path.IsPathFullyQualified(config) || new DirectoryInfo(config).LinkTarget != null) throw new IOException();
        var raw = ClaudeQuota.Read(settings, 1048576);
        var obj = raw == null ? new JsonObject() : JsonNode.Parse(raw,
            documentOptions: new JsonDocumentOptions { AllowDuplicateProperties = false })?.AsObject() ?? throw new InvalidDataException();
        return (raw, obj);
    }

    public bool Enabled => File.Exists(queue);
    public bool Registered => JsonNode.DeepEquals(Config().obj["hooks"], Hooks());

    public void Set(bool on)
    {
        using var gate = files.Lock();
        // Revoke first, even if someone has edited the hook since setup.
        if (!on && Enabled) File.Delete(queue);
        var (raw, obj) = Config();
        var hooks = Hooks();
        bool ours = JsonNode.DeepEquals(obj["hooks"], hooks);
        if (!ours && obj.ContainsKey("hooks")) throw new IOException();
        if (on && !ours)
        {
            Directory.CreateDirectory(config);
            obj["hooks"] = hooks;
        }
        else if (!on && ours) obj.Remove("hooks");
        if (on != ours)
            ClaudeQuota.Replace(settings, JsonSerializer.SerializeToUtf8Bytes(obj, new JsonSerializerOptions { WriteIndented = true }), raw);
        if (on && !Enabled) ClaudeQuota.Replace(queue, "[]"u8.ToArray(), null);
    }

    void Update(Func<Entry[], Entry[]> change)
    {
        if (!Enabled) return;
        using var gate = files.Lock();
        if (ClaudeQuota.Read(queue, 16384) is not byte[] raw) return;
        var rows = JsonSerializer.Deserialize<Entry[]>(raw) ?? throw new InvalidDataException();
        if (rows.Length > 32) throw new InvalidDataException();
        var next = change(rows);
        if (!rows.SequenceEqual(next)) ClaudeQuota.Replace(queue, JsonSerializer.SerializeToUtf8Bytes(next), raw);
    }

    public void Sync(ChatBudget[] active, ChatBudget[] reached, System.Collections.Generic.HashSet<ChatBudget>? rapid = null)
    {
        Update(rows => active.Select(p => reached.Contains(p)
            ? new Entry(p.Id, p.Start, p.Limit, p.Reset, rapid?.Contains(p) == true)
            : rows.FirstOrDefault(e => e.Id == p.Id && e.Start == p.Start && e.Limit == p.Limit && e.Reset == p.Reset))
            .OfType<Entry>().ToArray());
    }

    public byte[] Respond(Stream input, long now)
    {
        using var doc = JsonDocument.Parse(ClaudeQuota.Bounded(input, 1048576));
        var root = doc.RootElement;
        if (!Enabled || root.TryGetProperty("agent_id", out _) ||
            !root.TryGetProperty("session_id", out var session) || ChatLink.Id(session.GetString()) is not string id ||
            !root.TryGetProperty("hook_event_name", out var evt) || evt.GetString() is not string name ||
            !Events.Contains(name) || !Registered) return [];
        Entry? hit = null;
        Update(rows =>
        {
            hit = rows.SingleOrDefault(e => e.Id == id && e.Start > 0 && e.Start / 1000 <= now && e.Reset > now &&
                e.Reset - e.Start / 1000 <= 604860 && e.Limit is >= 1 and <= 100);
            return rows.Where(e => e != hit && e.Reset > now).ToArray();
        });
        if (hit == null) return [];
        var advice = hit.Rapid
            ? "At least half this budget went in five minutes. Finish the required changes and regression tests first. Skip optional exploration and keep the summary short."
            : "Please keep the remaining work concise and avoid unnecessary retries.";
        return JsonSerializer.SerializeToUtf8Bytes(new { hookSpecificOutput = new { hookEventName = name,
            additionalContext = $"wtftokens estimates this chat reached its {hit.Limit}% weekly budget. {advice}" } });
    }
}
