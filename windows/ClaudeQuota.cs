using System;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace WtfTokens;

enum Connection { Off, Connected, Custom, Unavailable }

// Only the explicit Connect action installs a command. Status-line input may
// include private context. Parse it in memory and retain numeric samples only.
sealed class ClaudeQuota(string config, string folder, string executable)
{
    readonly string settings = Path.Combine(config, "settings.json");
    readonly string history = Path.Combine(folder, "usage.json");
    static readonly JsonSerializerOptions Json = new() { PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower };
    public static ClaudeQuota Local(string exe)
    {
        string? Env(string key) => Environment.GetEnvironmentVariable(key) is { Length: > 0 } s ? s : null;
        var home = Env("HOME") ?? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        return new(Env("CLAUDE_CONFIG_DIR") ?? Path.Combine(home, ".claude"),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "wtftokens"), exe);
    }

    internal string Command(string args = "--claude-line")
    {
        var path = executable.Replace('\\', '/');
        if (!Path.IsPathFullyQualified(executable) || path.StartsWith("//") ||
            path.Any(c => !char.IsLetterOrDigit(c) && !"/:._- ()".Contains(c))) throw new IOException();
        // Forward slashes work in Git Bash and PowerShell. A bare quoted path
        // is a string in PowerShell, so use its call operator for spaced paths.
        if (path.IndexOfAny([' ', '(', ')']) < 0) return path + " " + args;
        return $"powershell.exe -NoProfile -NonInteractive -Command \"[Console]::In.ReadToEnd() | & '{path}' {args}\"";
    }

    internal static byte[]? Read(string path, int cap)
    {
        var file = new FileInfo(path);
        if (file.LinkTarget != null) throw new IOException();
        if (!file.Exists) return null;
        if ((file.Attributes & FileAttributes.ReparsePoint) != 0 || file.Length > cap) throw new IOException();
        using var input = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
        return Bounded(input, cap);
    }

    internal static byte[] Bounded(Stream input, int cap)
    {
        using var data = new MemoryStream();
        byte[] chunk = new byte[8192];
        int count;
        while ((count = input.Read(chunk, 0, chunk.Length)) > 0)
        {
            if (data.Length + count > cap) throw new InvalidDataException();
            data.Write(chunk, 0, count);
        }
        return data.ToArray();
    }

    JsonObject Line => new() { ["type"] = "command", ["command"] = Command() };
    (byte[]? raw, JsonObject obj, Connection state) Config()
    {
        if (!Path.IsPathFullyQualified(config) || new DirectoryInfo(config).LinkTarget != null) throw new IOException();
        var data = Read(settings, 1048576);
        var obj = data == null ? new JsonObject() :
            JsonNode.Parse(data, documentOptions: new JsonDocumentOptions { AllowDuplicateProperties = false })?.AsObject()
            ?? throw new InvalidDataException();
        var line = Line;
        var state = !obj.ContainsKey("statusLine") ? Connection.Off :
            JsonNode.DeepEquals(obj["statusLine"], line) ? Connection.Connected : Connection.Custom;
        return (data, obj, state);
    }

    public Connection State
    {
        get { try { return Config().state; } catch (Exception) { return Connection.Unavailable; } }
    }

    internal FileStream Lock()
    {
        if (Directory.CreateDirectory(folder).LinkTarget != null) throw new IOException();
        var path = Path.Combine(folder, "quota.lock");
        if (new FileInfo(path).LinkTarget != null) throw new IOException();
        for (int attempt = 0; ; attempt++)
        {
            try { return new FileStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None); }
            catch (IOException) when (attempt < 20) { System.Threading.Thread.Sleep(10); }
        }
    }

    internal static void Replace(string path, byte[] data, byte[]? original)
    {
        var temp = path + "." + Guid.NewGuid().ToString("N");
        try
        {
            using (var stream = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                stream.Write(data);
            if (original == null) File.Move(temp, path);
            else
            {
                if (Read(path, 1048576) is not byte[] current || !current.SequenceEqual(original)) throw new IOException();
                File.Replace(temp, path, null);
            }
        }
        finally { File.Delete(temp); }
    }

    public void Connect(bool on)
    {
        using var gate = Lock();
        var (raw, obj, state) = Config();
        if (state != (on ? Connection.Off : Connection.Connected)) throw new IOException();
        if (on) obj["statusLine"] = Line;
        else obj.Remove("statusLine");
        Directory.CreateDirectory(config);
        File.Delete(history);
        Replace(settings, JsonSerializer.SerializeToUtf8Bytes(obj, new JsonSerializerOptions { WriteIndented = true }), raw);
    }

    static bool Valid(Reading r, long now) => r.Minutes is 300 or 10080 && r.Used is >= 0 and <= 100 &&
        r.At >= now - 604800 && r.At <= now && r.Reset > now && r.Reset <= r.At + r.Minutes * 60;

    static Reading[] Samples(byte[]? data, long now)
    {
        if (data == null) return [];
        try
        {
            return (JsonSerializer.Deserialize<Reading[]>(data, Json) ?? [])
            .Where(r => r != null && Valid(r, now)).OrderBy(r => r.At).TakeLast(700).ToArray();
        }
        catch (JsonException) { return []; }
    }

    public Reading[] Load(long now)
    {
        try { return File.Exists(history) && State == Connection.Connected ? Samples(Read(history, 131072), now) : []; }
        catch (Exception) { return []; }
    }

    public string Capture(Stream input, long now)
    {
        using var doc = JsonDocument.Parse(Bounded(input, 1048576));
        if (!doc.RootElement.TryGetProperty("rate_limits", out var limits) || limits.ValueKind != JsonValueKind.Object) return "";
        Reading? Parse(string key, int minutes)
        {
            if (!limits.TryGetProperty(key, out var entry) || entry.ValueKind != JsonValueKind.Object ||
                !entry.TryGetProperty("used_percentage", out var p) || p.ValueKind != JsonValueKind.Number || !p.TryGetDouble(out var used) ||
                !entry.TryGetProperty("resets_at", out var t) || t.ValueKind != JsonValueKind.Number || !t.TryGetInt64(out var reset)) return null;
            var r = new Reading(minutes, used, reset, now);
            return Valid(r, now) ? r : null;
        }
        var fresh = new[] { Parse("five_hour", 300), Parse("seven_day", 10080) }.OfType<Reading>().ToArray();
        if (fresh.Length == 0 || State != Connection.Connected) return "";
        using var gate = Lock();
        if (State != Connection.Connected) return "";
        var raw = Read(history, 131072);
        var previous = Samples(raw, now);
        // Keep the first and latest sample of each weekly plateau. Moving a rise
        // to the latest refresh can charge work to the wrong chat after restart.
        var weekly = previous.Where(r => r.Minutes == 10080 && r.At / 900 == now / 900 && r.At < now)
            .TakeLast(2).ToArray();
        bool Replaced(Reading r, Reading n)
        {
            if (r.Minutes != n.Minutes) return false;
            if (Math.Abs(r.Reset - n.Reset) > 60 || r.At == now) return true;
            if (r.Minutes == 300) return r.At / 900 == now / 900;
            return weekly.Length == 2 && r == weekly[1] && weekly[0].Used == r.Used && r.Used == n.Used;
        }
        var rows = previous.Where(r => !fresh.Any(n => Replaced(r, n))).Concat(fresh).TakeLast(700).ToArray();
        Replace(history, JsonSerializer.SerializeToUtf8Bytes(rows, Json), raw);
        return string.Join(" · ", fresh.Select(r => $"{(r.Minutes == 300 ? "5h" : "Week")} {100 - r.Used:0.#}% left"));
    }
}
