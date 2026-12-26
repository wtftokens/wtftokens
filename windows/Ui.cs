using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;

namespace WtfTokens;

static class Ui
{
    public static readonly Brush Muted = new SolidColorBrush(Color.FromRgb(92, 92, 96));
    public static readonly Brush Urgent = new SolidColorBrush(Color.FromRgb(195, 32, 35));
    public static Brush Ink => (Brush)Application.Current.Resources["Ink"];
    public static Brush Paper => (Brush)Application.Current.Resources["Paper"];

    public static TextBlock Text(string value, double size = 13, Brush? color = null, bool bold = false) =>
        new()
        {
            Text = value,
            FontSize = size,
            Foreground = color ?? Brushes.Black,
            TextWrapping = TextWrapping.Wrap,
            FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
            VerticalAlignment = VerticalAlignment.Center
        };

    public static Button Button(string title, Action action, bool primary = false)
    {
        var b = new Button { Content = title };
        if (primary) { b.Background = Ink; b.Foreground = Brushes.White; }
        b.Click += (_, _) => action();
        return b;
    }

    public static StackPanel Column(params FrameworkElement[] items)
    {
        var box = new StackPanel();
        foreach (var item in items) Add(box, item);
        return box;
    }

    public static void Add(Panel p, FrameworkElement child, double gap = 10)
    {
        if (p.Children.Count > 0) child.Margin = new Thickness(0, gap, 0, 0);
        p.Children.Add(child);
    }

    public static DockPanel Row(FrameworkElement left, FrameworkElement right)
    {
        var row = new DockPanel();
        DockPanel.SetDock(right, Dock.Right);
        right.Margin = new Thickness(10, 0, 0, 0);
        row.Children.Add(right);
        row.Children.Add(left);
        return row;
    }

    public static Border Card(UIElement item, bool dark = false) => new()
    {
        Child = item,
        CornerRadius = new CornerRadius(16),
        Padding = new Thickness(16),
        Background = dark ? Ink : Brushes.White,
        BorderThickness = new Thickness(1),
        BorderBrush = new SolidColorBrush(Color.FromArgb(24, 0, 0, 0))
    };

    public static FrameworkElement Brand()
    {
        using var stream = Install.Resource("W.ico");
        var image = BitmapFrame.Create(stream, BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
        var logo = new Image { Source = image, Width = 28, Height = 28, Margin = new Thickness(0, 0, 8, 0) };
        var group = new DockPanel();
        group.Children.Add(logo);
        group.Children.Add(Text("wtftokens", 18, null, true));
        return group;
    }

    public static Window PanelWindow(UIElement body, double width)
    {
        var surface = new Border
        {
            Background = Paper,
            Padding = new Thickness(18),
            Margin = new Thickness(13),
            CornerRadius = new CornerRadius(21),
            Child = body,
            Effect = new DropShadowEffect { ShadowDepth = 3, BlurRadius = 15, Opacity = .28 }
        };
        var w = new Window
        {
            Title = "wtftokens",
            ShowInTaskbar = false,
            WindowStyle = WindowStyle.None,
            ResizeMode = ResizeMode.NoResize,
            AllowsTransparency = true,
            Background = Brushes.Transparent,
            Topmost = true,
            Width = width,
            SizeToContent = SizeToContent.Height,
            FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI"),
            FontSize = 13,
            Content = surface,
            UseLayoutRounding = true
        };
        return w;
    }

    public static FrameworkElement Bar(double fraction, bool dark = false)
    {
        var grid = new Grid { Height = 6, ClipToBounds = true };
        var part = Math.Clamp(fraction, 0, 1);
        grid.ColumnDefinitions.Add(new() { Width = new GridLength(part, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new() { Width = new GridLength(1 - part, GridUnitType.Star) });
        grid.Children.Add(new Border { Background = dark ? Brushes.White : Ink, CornerRadius = new CornerRadius(3) });
        return new Border { Child = grid, Background = dark ? Brushes.DimGray : Brushes.Gainsboro, CornerRadius = new CornerRadius(3) };
    }
}
