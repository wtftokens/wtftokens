using System;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using Microsoft.Win32;

namespace WtfTokens;

static class Install
{
    static readonly string Folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "Programs", "wtftokens");
    public static readonly string Exe = Path.Combine(Folder, "wtftokens.exe");
    public static readonly string EnginePath = Path.Combine(Folder, "engine.exe");
    static readonly string Shortcut = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "wtftokens.lnk");
    const string Run = @"Software\Microsoft\Windows\CurrentVersion\Run";
    static string LoginCommand => $"\"{Exe}\" --background";
    public static bool Installed => string.Equals(Exe, Environment.ProcessPath, StringComparison.OrdinalIgnoreCase);
    public static Stream Resource(string name) => Assembly.GetExecutingAssembly().GetManifestResourceStream(name)
        ?? throw new InvalidDataException();

    public static void Fresh()
    {
        if (Path.Exists(Folder) || Path.Exists(Shortcut)) throw new IOException();
        string parent = Path.GetDirectoryName(Folder)!;
        Directory.CreateDirectory(parent);
        var stage = Directory.CreateDirectory(Path.Combine(parent, "wtftokens-" + Guid.NewGuid().ToString("N")));
        try
        {
            File.Copy(Environment.ProcessPath!, Path.Combine(stage.FullName, "wtftokens.exe"));
            foreach (string name in new[] { "engine.exe", "Licenses.txt" })
            {
                using var data = Resource(name);
                using var output = new FileStream(Path.Combine(stage.FullName, name), FileMode.CreateNew, FileAccess.Write);
                data.CopyTo(output);
            }
            Directory.Move(stage.FullName, Folder);
        }
        finally { if (stage.Exists && Directory.Exists(stage.FullName)) stage.Delete(true); }
        try
        {
            dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell")!)!;
            dynamic link = shell.CreateShortcut(Shortcut);
            link.TargetPath = Exe;
            link.WorkingDirectory = Folder;
            link.Save();
        }
        catch (Exception) { /* Restricted PCs may disable shortcuts. The installed folder still works. */ }
    }

    public static bool Verified()
    {
        using var original = Resource("engine.exe");
        using var file = File.OpenRead(EnginePath);
        return SHA256.HashData(original).AsSpan().SequenceEqual(SHA256.HashData(file));
    }

    public static bool AtLogin
    {
        get
        {
            using var key = Registry.CurrentUser.OpenSubKey(Run);
            return key?.GetValue("wtftokens") as string == LoginCommand;
        }
    }
    public static void Login(bool enabled)
    {
        using var key = Registry.CurrentUser.CreateSubKey(Run);
        if (key.GetValue("wtftokens") is object current && !LoginCommand.Equals(current)) throw new IOException();
        if (enabled) key.SetValue("wtftokens", LoginCommand);
        else key.DeleteValue("wtftokens", false);
    }

    const string Key = @"Software\wtftokens";
    static string BudgetKey(bool source) => source ? "WeeklyBudgets.v1.Claude" : "WeeklyBudgets.v1.Codex";

    public static byte[]? ReadBudgets(bool source)
    {
        using var key = Registry.CurrentUser.OpenSubKey(Key);
        return key?.GetValue(BudgetKey(source)) as byte[];
    }

    public static void SaveBudgets(bool source, byte[]? data)
    {
        using var key = Registry.CurrentUser.CreateSubKey(Key);
        if (data == null) key.DeleteValue(BudgetKey(source), false);
        else key.SetValue(BudgetKey(source), data, RegistryValueKind.Binary);
    }

    public static Options? Read()
    {
        using var key = Registry.CurrentUser.OpenSubKey(Key);
        if (key?.GetValue("Ready") is not 1) return null;
        int Limit(string name) => key.GetValue(name) is int n && n is 0 or 5 or 10 or 20 ? n : 10;
        return new(key.GetValue("Names") is 1, key.GetValue("Alerts") is 1, Limit("Short"), Limit("Weekly"),
            Limit("ClaudeShort"), Limit("ClaudeWeekly"), key.GetValue("Away") is 1);
    }

    public static void Save(Options o)
    {
        using var key = Registry.CurrentUser.CreateSubKey(Key);
        key.SetValue("Names", o.Names ? 1 : 0);
        key.SetValue("Alerts", o.Alerts ? 1 : 0);
        key.SetValue("Short", o.Short);
        key.SetValue("Weekly", o.Weekly);
        key.SetValue("ClaudeShort", o.ClaudeShort);
        key.SetValue("ClaudeWeekly", o.ClaudeWeekly);
        key.SetValue("Away", o.Away ? 1 : 0);
        key.SetValue("Ready", 1);
    }
}
