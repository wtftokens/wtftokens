using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Forms = System.Windows.Forms;
using static WtfTokens.Ui;

namespace WtfTokens;

sealed partial class Tray : Application
{
    readonly StackPanel body = new();
    readonly Engine engine = new(Install.EnginePath);
    readonly Alerts alerts = new();
    readonly ClaudeQuota quota = ClaudeQuota.Local(Install.Exe);
    readonly AwayMode away = new();
    string? handoffError;
    readonly DispatcherTimer refresh = new() { Interval = TimeSpan.FromSeconds(30) };
    readonly DispatcherTimer duration = new() { Interval = TimeSpan.FromSeconds(10) };
    readonly Queue<Notice> pending = new();
    Window panel = null!;
    Window? banner;
    Forms.NotifyIcon? icon;
    Options prefs = new();
    bool claude, offline, welcome, loading, installing;
    int page;
    Dashboard dashboard = new();
    long closedAt = -1000;
    CancellationTokenSource? watcher, request;

    [STAThread]
    static void Main(string[] args)
    {
        // Run before the tray mutex and WPF startup. No diagnostics on this private pipe.
        if (args is ["--budget-reminder", "codex" or "claude"])
        {
            try
            {
                if (!Install.Installed || !Console.IsInputRedirected || !Console.IsOutputRedirected) return;
                var data = Reminders.Local(args[1] == "claude", Install.Exe)
                    .Respond(Console.OpenStandardInput(), DateTimeOffset.UtcNow.ToUnixTimeSeconds());
                if (data.Length > 0) Console.OpenStandardOutput().Write(data);
            }
            catch (Exception) { /* Always leave tool execution and permissions unchanged. */ }
            return;
        }
        if (args is ["--claude-line"])
        {
            try
            {
                if (!Install.Installed || !Console.IsInputRedirected || !Console.IsOutputRedirected) return;
                var text = ClaudeQuota.Local(Install.Exe).Capture(Console.OpenStandardInput(), DateTimeOffset.UtcNow.ToUnixTimeSeconds());
                using var output = Console.OpenStandardOutput();
                output.Write(System.Text.Encoding.UTF8.GetBytes(text));
            }
            catch (Exception) { /* An unavailable status line must never interrupt Claude. */ }
            return;
        }
        using var guard = new Mutex(true, Install.Installed ? @"Local\wtftokens.Tray" : @"Local\wtftokens.Setup", out bool fresh);
        if (!fresh) { MessageBox.Show("wtftokens is already open. Look for the W near your clock."); return; }
        var app = new Tray { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        app.Resources = new ResourceDictionary { Source = new Uri("Styles.xaml", UriKind.Relative) };
        app.Startup += (_, _) => app.Begin(args.Contains("--background"));
        app.Run();
        GC.KeepAlive(guard);
    }

    void Begin(bool background)
    {
        var scroll = new ScrollViewer
        {
            Content = body,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            MaxHeight = Math.Min(650, SystemParameters.WorkArea.Height - 70)
        };
        panel = PanelWindow(scroll, 420);
        panel.SizeChanged += (_, _) => Position();
        panel.Closing += (_, e) =>
        {
            if (installing) { e.Cancel = true; return; }
            if (!Install.Installed) { Dispatcher.BeginInvoke(() => Shutdown()); return; }
            if (!Dispatcher.HasShutdownStarted && icon != null) { e.Cancel = true; HideMenu(); }
        };
        panel.KeyDown += (_, e) => { if (e.Key == Key.Escape) panel.Close(); };
        if (!Install.Installed) { Setup(); return; }
        try
        {
            if (!Install.Verified()) throw new InvalidDataException();
            var saved = Install.Read();
            welcome = saved == null;
            prefs = saved ?? new();
        }
        catch (Exception) { MessageBox.Show("Couldn't verify the local installation. Keep it closed and check the original installer."); Shutdown(); return; }

        using var stream = Install.Resource("W.ico");
        icon = new Forms.NotifyIcon { Icon = new System.Drawing.Icon(stream, 32, 32), Text = "wtftokens · Open usage", Visible = true };
        icon.MouseClick += (_, e) =>
        {
            if (e.Button == Forms.MouseButtons.Right) Open(2);
            else if (e.Button == Forms.MouseButtons.Left && Environment.TickCount64 - closedAt > 200)
            {
                if (panel.IsVisible && !welcome) HideMenu();
                else Open(0);
            }
        };
        // Moving focus to our own alert is still interaction with the app.
        Deactivated += (_, _) => { if (!welcome && panel.IsVisible) HideMenu(); };
        refresh.Tick += (_, _) => Tick();
        duration.Tick += (_, _) => NextBanner();
        RestorePlans();
        Monitor();
        if (!background || welcome) Open(0);
    }

    void Setup()
    {
        Add(body, Brand());
        Add(body, Card(Column(Text("Know where your\ntokens went.", 29, Brushes.White, true),
            Text("See Codex and Claude Code usage from the W near your clock.", 14, Brushes.WhiteSmoke)), true), 18);
        Add(body, Text("Installs for your Windows account only. No administrator access or extra downloads needed.", 14, Muted), 18);
        var install = new Button { Content = "Install wtftokens", Background = Ink, Foreground = Brushes.White };
        var cancel = Button("Cancel", () => Shutdown());
        install.Click += async (_, _) =>
        {
            installing = true;
            cancel.IsEnabled = false;
            install.IsEnabled = false;
            install.Content = "Installing…";
            try
            {
                await Task.Run(Install.Fresh);
                installing = false;
                Process.Start(new ProcessStartInfo(Install.Exe) { UseShellExecute = true });
                Shutdown();
            }
            catch (Exception)
            {
                installing = false;
                cancel.IsEnabled = true;
                cancel.Content = "Close";
                install.Content = "Installation stopped";
                Add(body, Text("Check Start for wtftokens or look in your local Programs folder. Existing files won't be replaced.", 13, Urgent));
            }
        };
        Add(body, install, 20);
        Add(body, cancel);
        panel.WindowStartupLocation = WindowStartupLocation.CenterScreen;
        panel.ShowInTaskbar = true;
        panel.Show();
    }

    Forms.Screen anchor = Forms.Screen.FromPoint(Forms.Cursor.Position);

    void Position()
    {
        if (!Install.Installed) return;
        var screen = anchor.WorkingArea;
        var scale = VisualTreeHelper.GetDpi(panel);
        panel.Left = screen.Right / scale.DpiScaleX - panel.Width;
        panel.Top = Math.Max(screen.Top / scale.DpiScaleY, screen.Bottom / scale.DpiScaleY - panel.ActualHeight);
    }

    void HideMenu()
    {
        closedAt = Environment.TickCount64;
        request?.Cancel();
        request = null;
        dashboard = new();
        panel.Hide();
        if (!HasBudgets) refresh.Stop();
        body.Children.Clear();
    }

    void Open(int view, Dashboard? next = null)
    {
        request?.Cancel();
        request = null;
        if (!panel.IsVisible) anchor = Forms.Screen.FromPoint(Forms.Cursor.Position);
        if (away.Active && IdleTimer.Seconds() is < 600) away.Finish(false);
        away.Prune(DateTimeOffset.UtcNow.ToUnixTimeSeconds());
        if (view == 1)
        {
            away.MarkRead();
            if (icon != null) icon.Text = "wtftokens · Open usage";
        }
        dashboard = next ?? new();
        page = welcome ? 2 : view;
        if (HasBudgets) refresh.Start(); else refresh.Stop();
        ((ScrollViewer)((Border)panel.Content).Child).ScrollToTop();
        if (page == 0) { Load(true); refresh.Start(); }
        else if (page == 1) History();
        else Settings();
        panel.Show();
        Position();
        panel.Activate();
    }

    void Header()
    {
        body.Children.Clear();
        var buttons = new StackPanel { Orientation = Orientation.Horizontal };
        if (!welcome)
        {
            if (page == 0)
            {
                buttons.Children.Add(Button(away.Unread ? "Alerts •" : "Alerts", () => Open(1)));
                buttons.Children.Add(Button("Settings", () => Open(2)));
            }
            else buttons.Children.Add(Button("Back", () => Open(0)));
        }
        Add(body, Row(Brand(), buttons));
    }

    void Monitor()
    {
        watcher?.Cancel();
        watcher?.Dispose();
        watcher = null;
        alerts.Gap();
        offline = false;
        if (!prefs.Alerts && !prefs.Away) return;
        watcher = new();
        var token = watcher.Token;
        _ = engine.Watch(prefs.Names, frame =>
        {
            if (token.IsCancellationRequested) return;
            offline = frame == null;
            if (frame == null) { alerts.Gap(); away.Finish(true); return; }
            var now = DateTimeOffset.Now;
            if (prefs.Away)
            {
                away.Observe(frame.Away, now.ToUnixTimeSeconds(), IdleTimer.Seconds(), prefs.Names);
                if (icon != null) icon.Text = away.Unread ? "wtftokens · Check your Away Mode report" : "wtftokens · Open usage";
            }
            foreach (var n in alerts.Accept(frame, prefs, now, prefs.Alerts ? quota.Load(now.ToUnixTimeSeconds()) : null)) Enqueue(n);
        }, token, prefs.Away, prefs.Alerts);
    }

    async void Visit(bool provider, string? destination)
    {
        if (ChatLink.Id(destination) != null)
        {
            if (await ChatLink.Open(provider, destination)) { HideMenu(); return; }
            handoffError = provider ? "Couldn’t open the chat. Check that Claude Code and Claude Desktop are installed."
                : "Couldn’t open the chat. Check that the Codex desktop app is installed.";
        }
        claude = provider;
        Open(0);
    }

    void Enqueue(Notice notice)
    {
        if (pending.Count < 4) pending.Enqueue(notice);
        if (banner == null) NextBanner();
    }

    void NextBanner()
    {
        duration.Stop();
        if (banner?.IsActive == true && panel.IsVisible) panel.Activate();
        banner?.Close();
        banner = null;
        if (!pending.TryDequeue(out var n)) return;
        var content = Column(Row(Text((n.Claude ? "CLAUDE CODE" : "CODEX") + "    /    USAGE ALERT", 11, Urgent, true),
            Button("Dismiss", NextBanner)), Text(n.Headline, 20, null, true), Text(n.Detail, 14, Muted),
            Button(n.Destination == null ? "Review usage" : "Open chat", () => { NextBanner(); Visit(n.Claude, n.Destination); }, true));
        banner = PanelWindow(content, 395);
        banner.ShowActivated = false;
        banner.Left = SystemParameters.WorkArea.Right - banner.Width;
        banner.Top = SystemParameters.WorkArea.Top;
        banner.Show();
        if (n.Budget) System.Media.SystemSounds.Asterisk.Play();
        duration.Start();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        request?.Cancel();
        watcher?.Cancel();
        icon?.Dispose();
        base.OnExit(e);
    }
}
