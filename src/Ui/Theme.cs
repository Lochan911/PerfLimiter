// Colors, window material and small building blocks.
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;
using Microsoft.Win32;

namespace PerfLimiter.Ui
{
    internal static class Theme
    {
        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int what, ref int value, int size);
        [DllImport("dwmapi.dll")] static extern int DwmExtendFrameIntoClientArea(IntPtr h, ref Margins m);
        [StructLayout(LayoutKind.Sequential)] struct Margins { internal int L, R, T, B; }
        internal static bool Dark { get; private set; } = true;
        internal static bool Moves => SystemParameters.ClientAreaAnimation;
        static readonly int Build = int.TryParse(Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion", "CurrentBuildNumber", "0") as string, out int b) ? b : 0;

        internal static void Load(ResourceDictionary into, string choice)
        {
            string xaml; using (var s = new StreamReader(typeof(Theme).Assembly.GetManifestResourceStream("Theme.xaml"), Encoding.UTF8)) xaml = s.ReadToEnd().Replace("TIME", Moves ? "0:0:0.16" : "0:0:0");
            into["Icons"] = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets");
            Paint(into, choice); into.MergedDictionaries.Add((ResourceDictionary)XamlReader.Parse(xaml));
        }
        internal static void Paint(ResourceDictionary r, string choice)
        {
            Dark = choice == "dark" || choice != "light" && Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme", 1) is 0;
            void C(string key, string dark, string light) => Put(key, (Color)ColorConverter.ConvertFromString(Dark ? dark : light));
            void Put(string key, Color c) { var b = new SolidColorBrush(c); b.Freeze(); r[key] = b; }
            C("Base", "#202020", "#F3F3F3"); C("Card", "#0EFFFFFF", "#B8FFFFFF"); C("Raised", "#3A3A3A", "#FFFFFF"); C("Panel", "#2C2C2C", "#F9F9F9"); C("PanelTint", "#D82A2A2A", "#D0F9F9F9"); C("Line", "#18FFFFFF", "#17000000"); C("Control", "#10FFFFFF", "#CCFFFFFF");
            C("Hover", "#12FFFFFF", "#0C000000"); C("Chosen", "#1EFFFFFF", "#14000000"); C("Rail", "#7AFFFFFF", "#72000000"); C("Text", "#FFFFFF", "#1B1B1B"); C("Text2", "#C8C8C8", "#5A5A5A"); C("Off", "#8A8A8A", "#7A7A7A");
            C("Accent", "#EBAE58", "#E9A94B"); C("OnAccent", "#1B1204", "#1B1204"); C("AccentText", "#F0B968", "#8A4F00"); C("Cpu", "#F0B968", "#A86200"); C("Gpu", "#A9B4FF", "#4B55C9"); C("Mem", "#74D9C6", "#0C7A67"); C("Heat", "#FF9D8A", "#B4391F"); C("Good", "#7FD694", "#1A7A34"); C("Bad", "#FF9D8A", "#B4391F");
            if (!SystemParameters.HighContrast) return;
            foreach (string k in new[] { "Base", "Card", "Raised", "Panel", "Control" }) Put(k, SystemColors.WindowColor);
            foreach (string k in new[] { "Text", "Text2", "Line", "Rail", "AccentText", "Cpu", "Gpu", "Mem", "Heat", "Good", "Bad" }) Put(k, SystemColors.WindowTextColor);
            Put("Hover", Color.FromArgb(70, SystemColors.HighlightColor.R, SystemColors.HighlightColor.G, SystemColors.HighlightColor.B)); Put("Chosen", Color.FromArgb(110, SystemColors.HighlightColor.R, SystemColors.HighlightColor.G, SystemColors.HighlightColor.B));
            Put("Accent", SystemColors.HighlightColor); Put("OnAccent", SystemColors.HighlightTextColor); Put("Off", SystemColors.GrayTextColor);
        }

        /// The Windows 11 material behind the window (Mica, or Acrylic for the small panel); a plain color where Windows has none.
        internal static void Dress(Window w, bool panel)
        {
            if (PresentationSource.FromVisual(w) is not HwndSource s) return;
            int dark = Dark ? 1 : 0; DwmSetWindowAttribute(s.Handle, 20, ref dark, 4);
            if (panel) { int round = 2; DwmSetWindowAttribute(s.Handle, 33, ref round, 4); }
            bool clear = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "EnableTransparency", 1) is not 0;
            int kind = panel ? 3 : 2;
            if (Build >= 22621 && clear && !SystemParameters.HighContrast && DwmSetWindowAttribute(s.Handle, 38, ref kind, 4) == 0)
            { var all = new Margins { L = -1, R = -1, T = -1, B = -1 }; DwmExtendFrameIntoClientArea(s.Handle, ref all); s.CompositionTarget.BackgroundColor = Colors.Transparent; if (panel) w.SetResourceReference(Control.BackgroundProperty, "PanelTint"); else w.Background = Brushes.Transparent; }
            else w.SetResourceReference(Control.BackgroundProperty, panel ? "Panel" : "Base");
        }
    }

    internal static class U
    {
        internal static TextBlock T(string text, double size = 14, string brush = "Text", bool bold = false)
        {
            var t = new TextBlock { Text = text, FontSize = size, TextWrapping = TextWrapping.Wrap, FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal, VerticalAlignment = VerticalAlignment.Center };
            t.SetResourceReference(TextBlock.ForegroundProperty, brush); return t;
        }
        internal static TextBlock Icon(string glyph, double size = 16, string brush = "Text")
        { var t = T(glyph, size, brush); t.SetResourceReference(TextBlock.FontFamilyProperty, "Icons"); t.TextWrapping = TextWrapping.NoWrap; AutomationProperties.SetIsOffscreenBehavior(t, IsOffscreenBehavior.Offscreen); return t; }
        internal static Border Card(UIElement inside, double pad = 16)
        { var b = new Border { CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(1), Padding = new Thickness(pad), Child = inside }; b.SetResourceReference(Border.BackgroundProperty, "Card"); b.SetResourceReference(Border.BorderBrushProperty, "Line"); return b; }
        internal static StackPanel V(double gap, params UIElement[] all) => Stack(Orientation.Vertical, gap, all);
        internal static StackPanel H(double gap, params UIElement[] all) => Stack(Orientation.Horizontal, gap, all);
        static StackPanel Stack(Orientation o, double gap, UIElement[] all)
        {
            var p = new StackPanel { Orientation = o };
            foreach (var e in all) { if (p.Children.Count > 0 && e is FrameworkElement f && f.Margin == default) f.Margin = o == Orientation.Vertical ? new Thickness(0, gap, 0, 0) : new Thickness(gap, 0, 0, 0); p.Children.Add(e); }
            return p;
        }
        /// "*,Auto,120": one element per column.
        internal static Grid Cols(string widths, double gap, params UIElement[] all)
        {
            var g = new Grid(); var c = new GridLengthConverter(); int i = 0;
            foreach (string w in widths.Split(',')) g.ColumnDefinitions.Add(new ColumnDefinition { Width = (GridLength)c.ConvertFromInvariantString(w) });
            foreach (var e in all) { Grid.SetColumn(e, i); if (i > 0 && e is FrameworkElement f && f.Margin == default) f.Margin = new Thickness(gap, 0, 0, 0); g.Children.Add(e); i++; }
            return g;
        }
        internal static T Styled<T>(T e, string style) where T : FrameworkElement { e.SetResourceReference(FrameworkElement.StyleProperty, style); return e; }
        internal static T Named<T>(T e, string name) where T : DependencyObject { AutomationProperties.SetName(e, name); return e; }
        internal static Button Btn(string text, Action click, string style = "Btn") { var b = Styled(new Button { Content = text }, style); if (click != null) b.Click += (_, _) => click(); return b; }
        internal static CheckBox Toggle(string title, string detail, bool on, Action<bool> set)
        {
            var c = Styled(new CheckBox { Content = detail == null ? T(title) : V(2, T(title), T(detail, 12.5, "Text2")), IsChecked = on }, "Toggle"); Named(c, title);
            c.Click += (_, _) => set(c.IsChecked == true); return c;
        }
        internal static Border Segments(string name, IEnumerable<(string Text, bool On, Action Pick)> all)
        {
            var p = new StackPanel { Orientation = Orientation.Horizontal }; string group = Guid.NewGuid().ToString();
            foreach (var s in all) { var r = Styled(new RadioButton { Content = s.Text, GroupName = group, IsChecked = s.On }, "Seg"); var pick = s.Pick; r.Checked += (_, _) => pick(); p.Children.Add(r); }
            var b = new Border { CornerRadius = new CornerRadius(5), Padding = new Thickness(2), Child = p, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center }; b.SetResourceReference(Border.BackgroundProperty, "Control"); return Named(b, name);
        }
        internal static Slider Slide(string name, double min, double max, double value, double step, Action<double> moved)
        {
            var s = Styled(new Slider { Minimum = min, Maximum = max, SmallChange = step, LargeChange = step * 5, TickFrequency = step, IsSnapToTickEnabled = true, Value = value }, "Slide");
            s.ValueChanged += (_, e) => moved(e.NewValue); return Named(s, name);
        }
        internal static string Gb(long bytes) => bytes < 0 ? "–" : bytes >= 1L << 30 ? (bytes / 1073741824.0).ToString("0.0") + " GB" : (bytes >> 20).ToString("N0") + " MB";
        internal static string N(double v, string unit, string format = "0") => double.IsNaN(v) ? "–" : v.ToString(format) + unit;
    }
}
