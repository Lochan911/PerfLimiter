// The window: overview, apps, performance, battery and cooling, this PC, settings.
using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace PerfLimiter.Ui
{
    // Name, value, one line of detail and the graph.
    internal sealed class Tile : Border
    {
        readonly TextBlock value, detail; internal readonly Graph Graph; readonly string name;
        internal Tile(string title, string brush, History h, string unit, double top)
        {
            name = title; value = U.T("–", 26, brush, true); detail = U.T("", 12.5, "Text2"); detail.TextAlignment = TextAlignment.Right; Graph = new Graph(h, title, brush, unit, top);
            var c = U.Card(U.V(8, U.Cols("Auto,*", 12, U.V(0, U.T(title, 13, "Text2"), value), detail), Graph), 14); CornerRadius = c.CornerRadius; Padding = c.Padding; BorderThickness = c.BorderThickness; var inside = c.Child; c.Child = null; Child = inside;
            SetResourceReference(BackgroundProperty, "Card"); SetResourceReference(BorderBrushProperty, "Line");
        }
        internal void Set(string v, string d, double at) { value.Text = v; detail.Text = d; U.Named(value, name + " " + v); Graph.Refresh(at); }
    }

    internal sealed class AppRow : INotifyPropertyChanged
    {
        public event PropertyChangedEventHandler PropertyChanged; internal string Path; internal App App; internal double Load; internal long Bytes;
        string name = "", cpu = "", memory = "", gpu = "", badge = ""; ImageSource picture;
        void Put<T>(ref T field, T v, string which) { if (Equals(field, v)) return; field = v; PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(which)); }
        public string Name { get => name; set => Put(ref name, value, nameof(Name)); } public string Cpu { get => cpu; set => Put(ref cpu, value, nameof(Cpu)); } public string Memory { get => memory; set => Put(ref memory, value, nameof(Memory)); }
        public string Gpu { get => gpu; set => Put(ref gpu, value, nameof(Gpu)); } public string Badge { get => badge; set => Put(ref badge, value, nameof(Badge)); } public ImageSource Picture { get => picture; set => Put(ref picture, value, nameof(Picture)); }
        public string Spoken => $"{Name}, CPU {Cpu}, memory {Memory}" + (Badge.Length > 0 ? ", " + Badge : "");
    }

    internal sealed class MainWindow : Window
    {
        internal static readonly (string Id, string Name, string Glyph)[] Pages = { ("overview", "Overview", "\uE9D9"), ("apps", "Apps", "\uE71D"), ("performance", "Performance", "\uE945"), ("battery", "Battery and cooling", "\uE83F"), ("pc", "This PC", "\uE977"), ("settings", "Settings", "\uE713") };
        [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr h);
        readonly Shell shell; readonly Engine e; readonly ContentControl page = new(); readonly Dictionary<string, RadioButton> nav = new(); readonly Border note; readonly TextBlock noteText = U.T("", 13.5), noteIcon = U.Icon("\uE946", 16); readonly DispatcherTimer noteEnd = new() { Interval = TimeSpan.FromSeconds(8) };
        Action refresh; internal string Current { get; private set; } string update; internal string Update { set { update = value; if (Current == "settings") Go("settings"); } }

        internal MainWindow(Shell s)
        {
            shell = s; e = s.Engine; Title = "PerfLimiter"; Width = 1020; Height = 720; MinWidth = 780; MinHeight = 520; WindowStartupLocation = WindowStartupLocation.CenterScreen; UseLayoutRounding = true; FontSize = 14; FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI");
            var area = SystemParameters.WorkArea; Width = Math.Min(Width, area.Width - 16); Height = Math.Min(Height, area.Height - 16);
            Icon = Picture(Processes.OwnPath); SetResourceReference(ForegroundProperty, "Text");
            var left = new StackPanel { Margin = new Thickness(8, 10, 8, 8) };
            foreach (var p in Pages) { var b = U.Styled(new RadioButton { Content = p.Name, Tag = p.Glyph, GroupName = "nav" }, "Nav"); U.Named(b, p.Name); string id = p.Id; b.Checked += (_, _) => Go(id); nav[id] = b; left.Children.Add(b); }
            var shut = U.Btn("\uE711", () => note.Visibility = Visibility.Collapsed, "BtnPlain"); shut.SetResourceReference(FontFamilyProperty, "Icons"); shut.MinHeight = 28; shut.Padding = new Thickness(8, 4, 8, 4); U.Named(shut, "Close message");
            note = new Border { CornerRadius = new CornerRadius(6), BorderThickness = new Thickness(1), Padding = new Thickness(14, 8, 8, 8), Margin = new Thickness(24, 0, 24, 14), Visibility = Visibility.Collapsed, Child = U.Cols("Auto,*,Auto", 10, noteIcon, noteText, shut) }; note.SetResourceReference(Border.BackgroundProperty, "Raised"); note.SetResourceReference(Border.BorderBrushProperty, "Line"); AutomationProperties.SetLiveSetting(noteText, AutomationLiveSetting.Polite);
            noteEnd.Tick += (_, _) => { noteEnd.Stop(); note.Visibility = Visibility.Collapsed; };
            var right = new Grid(); right.RowDefinitions.Add(new RowDefinition()); right.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); Grid.SetRow(note, 1); right.Children.Add(page); right.Children.Add(note); page.Focusable = false;
            // In a narrow window the menu shows only its icons, as in the apps of Windows itself.
            var all = U.Cols("226,*", 0, left, right); Content = all; bool? narrow = null;
            void Fit() { bool n = (ActualWidth > 0 ? ActualWidth : Width) < 920; if (n == narrow) return; narrow = n; all.ColumnDefinitions[0].Width = new GridLength(n ? 60 : 226); foreach (var p in Pages) { nav[p.Id].Content = n ? null : p.Name; nav[p.Id].ToolTip = n ? p.Name : null; } }
            Fit(); SizeChanged += (_, _) => Fit();
            SourceInitialized += (_, _) => Theme.Dress(this, false); Closed += (_, _) => { refresh = null; noteEnd.Stop(); }; Go("overview");
        }
        internal void Note(string text, bool problem) { noteText.Text = text; noteIcon.Text = problem ? "\uE7BA" : "\uE946"; noteIcon.SetResourceReference(TextBlock.ForegroundProperty, problem ? "Bad" : "AccentText"); note.Visibility = Visibility.Visible; noteEnd.Stop(); if (!problem) noteEnd.Start(); }
        internal void Refresh() { if (IsVisible && WindowState != WindowState.Minimized) refresh?.Invoke(); }

        internal void Go(string id)
        {
            Current = id; if (nav[id].IsChecked != true) { nav[id].IsChecked = true; return; }
            refresh = null; UIElement body = id switch { "apps" => Apps(), "performance" => Performance(), "battery" => BatteryPage(), "pc" => ThisPc(), "settings" => SettingsPage(), _ => Overview() };
            page.Content = body; refresh?.Invoke(); if (!Theme.Moves) return;
            var move = new TranslateTransform(0, 14); body.RenderTransform = move; var ease = new CubicEase { EasingMode = EasingMode.EaseOut }; var d = TimeSpan.FromMilliseconds(220);
            move.BeginAnimation(TranslateTransform.YProperty, new DoubleAnimation(14, 0, d) { EasingFunction = ease }); body.BeginAnimation(OpacityProperty, new DoubleAnimation(0, 1, d) { FillBehavior = FillBehavior.Stop });
        }
        static UIElement Scroll(string title, UIElement head, params UIElement[] all)
        {
            var top = U.Cols("*,Auto", 12, U.T(title, 26, "Text", true), head ?? new Grid()); top.Margin = new Thickness(0, 0, 0, 16);
            var v = U.V(12, all); v.Children.Insert(0, top); if (all.Length > 0 && all[0] is FrameworkElement f) f.Margin = new Thickness(0); v.Margin = new Thickness(24, 14, 24, 24); v.MaxWidth = 980;
            return new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, Content = v, Focusable = false };
        }
        static Grid Pair(UIElement a, UIElement b) => U.Cols("*,*", 12, a, b);
        /// Work that may wait for Windows runs next to the window, never in it.
        async void Do(Func<string> work, string done, Button b = null)
        {
            if (b != null) b.IsEnabled = false; string bad = await Task.Run(work); if (b != null) b.IsEnabled = true;
            if (bad != null) Note(bad, true); else if (done != null) Note(done, false); shell.Refresh();
        }

        internal static List<string> ChangedList(Engine e)
        {
            var l = new List<string>(); if (e.Profile != Profile.All[0]) l.Add(e.Custom ? $"Whole processor: at most {e.Profile.CpuMax}%" + (e.Profile.Boost == 0 ? ", boost off" : "") : "Profile: " + e.Profile.Name);
            foreach (var r in e.ActiveRules()) l.Add($"{r.Name}: at most {r.Percent}% CPU" + (r.Covered < r.Total ? $" for {r.Covered} of {r.Total} processes" : "")); if (e.GpuLimit.On) l.Add($"GPU: at most {e.GpuLimit.Milliwatts / 1000.0:0} W"); return l;
        }

        // ---- overview
        UIElement Overview()
        {
            var cpu = new Tile("CPU", "Cpu", e.Cpu, "%", 100); var gpu = new Tile("Graphics", "Gpu", e.Gpu, "%", 100); var mem = new Tile("Memory", "Mem", e.Memory, "%", 100); var heat = new Tile("Temperature", "Heat", e.Temperature, " °C", 110); var all = new[] { cpu, gpu, mem, heat };
            var range = U.Segments("Time shown", new (string, bool, Action)[] { ("2 minutes", true, () => { foreach (var t in all) t.Graph.Hour = false; }), ("1 hour", false, () => { foreach (var t in all) t.Graph.Hour = true; }) });
            var changed = U.V(4); var free = U.Btn("Release everything", () => shell.ReleaseAll()); free.VerticalAlignment = VerticalAlignment.Top; var facts = new StackPanel(); string before = null, factsBefore = null;
            refresh = () =>
            {
                var r = e.Now; cpu.Set(U.N(r.Cpu, "%"), string.Join("\n", new[] { U.N(r.Mhz / 1000, " GHz", "0.00"), U.N(r.CpuWatts, " W", "0.0") }.Where(x => x != "–")), r.At);
                var g = e.Gpus.All.OrderByDescending(x => double.IsNaN(x.Load) ? -1 : x.Load).FirstOrDefault(); gpu.Set(g == null ? "–" : U.N(g.Load, "%"), g == null ? "Windows reports no\ngraphics hardware" : g.DedicatedTotal > 1L << 28 ? U.Gb(g.DedicatedUsed) + "\nof " + U.Gb(g.DedicatedTotal) : g.SharedUsed >= 0 ? U.Gb(g.SharedUsed) + "\nshared memory" : "", r.At);
                mem.Set(U.N(r.Memory, "%"), U.Gb(r.MemoryUsed) + "\nof " + U.Gb(r.MemoryTotal), r.At); var hot = e.Gpus.All.Where(x => !double.IsNaN(x.Temperature)).OrderByDescending(x => x.Temperature).FirstOrDefault(); bool zone = hot == null || r.Zone > hot.Temperature;
                heat.Set(U.N(zone ? r.Zone : hot.Temperature, " °C"), zone ? double.IsNaN(r.Zone) ? "No sensor Windows\ncan read" : "Firmware thermal zone,\nnot the CPU core" : "Graphics chip", r.At);
                var list = ChangedList(e); string now = string.Join("|", list); free.IsEnabled = e.Changed;
                if (now != before) { before = now; changed.Children.Clear(); changed.Children.Add(U.T(list.Count == 0 ? "Nothing is changed" : "Changed by PerfLimiter", 15, "Text", true)); foreach (string x in list.DefaultIfEmpty("Windows and your PC’s maker are in charge. Choose a profile or limit an app to change something.")) changed.Children.Add(U.T(x, 13.5, "Text2")); }
                var f = Facts(r); string ff = string.Join("|", f.Select(x => x.Item1 + x.Item2)); if (ff == factsBefore) return; factsBefore = ff; facts.Children.Clear(); foreach (var x in f) { var row = U.Cols("190,*", 12, U.T(x.Item1, 13.5, "Text2"), U.T(x.Item2, 13.5)); row.Margin = new Thickness(0, 3, 0, 3); facts.Children.Add(row); }
            };
            return Scroll("Overview", range, Pair(cpu, gpu), Pair(mem, heat), U.Card(U.Cols("*,Auto", 16, changed, free)), U.Card(facts));
        }
        List<(string, string)> Facts(Reading r)
        {
            var f = new List<(string, string)> { ("Processor", $"{Engine.CpuName}, {Environment.ProcessorCount} logical processors") };
            foreach (var g in e.Gpus.All) f.Add((e.Gpus.All.Count > 1 && g.Integrated ? "Integrated graphics" : "Graphics", string.Join(", ", new[] { g.Name, U.N(g.Temperature, " °C"), double.IsNaN(g.Watts) ? U.N(g.PowerShare, "% of maximum power") : U.N(g.Watts, " W"), double.IsNaN(g.FanRpm) ? U.N(g.FanShare, "% fan") : U.N(g.FanRpm, " rpm fan"), U.N(g.Clock, " MHz") }.Where(x => x != "–"))));
            f.Add(("Committed memory", $"{U.Gb(r.CommitUsed)} of {U.Gb(r.CommitTotal)}")); f.Add(("Your processes", r.Processes.ToString("N0"))); if (r.Battery is { } b) f.Add(("Battery", U.N(b.Percent, "%") + (b.PluggedIn ? ", plugged in" : ""))); return f;
        }

        // ---- apps
        static readonly Dictionary<string, ImageSource> pictures = new(StringComparer.OrdinalIgnoreCase);
        static ImageSource Picture(string path)
        {
            lock (pictures) if (pictures.TryGetValue(path, out var known)) return known; ImageSource s = null;
            try { using var i = System.Drawing.Icon.ExtractAssociatedIcon(path); if (i != null) { s = System.Windows.Interop.Imaging.CreateBitmapSourceFromHIcon(i.Handle, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions()); s.Freeze(); } }
            catch (Exception x) when (x is ArgumentException or System.IO.IOException or Win32Exception or UnauthorizedAccessException or COMException) { }
            lock (pictures) return pictures[path] = s;
        }
        string sort = "cpu", filter = ""; string chosen;
        UIElement Apps()
        {
            var rows = new ObservableCollection<AppRow>(); var list = new ListBox { ItemsSource = rows, BorderThickness = new Thickness(0), Background = Brushes.Transparent, HorizontalContentAlignment = HorizontalAlignment.Stretch }; list.SetResourceReference(ItemsControl.ItemTemplateProperty, "AppRow"); list.SetResourceReference(ItemsControl.ItemContainerStyleProperty, "AppItem"); ScrollViewer.SetHorizontalScrollBarVisibility(list, ScrollBarVisibility.Disabled); VirtualizingPanel.SetVirtualizationMode(list, VirtualizationMode.Recycling); U.Named(list, "Running apps");
            var find = U.Styled(new TextBox { Text = filter, Width = 210 }, "Field"); U.Named(find, "Search apps"); var hint = U.T("Search", 14, "Text2"); hint.Margin = new Thickness(11, 0, 0, 1); hint.IsHitTestVisible = false; var search = new Grid { Children = { find, hint }, VerticalAlignment = VerticalAlignment.Center }; void Hint() => hint.Visibility = find.Text.Length > 0 ? Visibility.Collapsed : Visibility.Visible; Hint();
            var detail = new ContentControl { Focusable = false }; int n = 0; Action<App> live = null;
            void Fill(bool order)
            {
                var want = e.Table.Apps.Where(a => a.Blocked == null || !a.Blocked.StartsWith("Windows protects", StringComparison.Ordinal)).Where(a => filter.Length == 0 || a.Name.IndexOf(filter, StringComparison.CurrentCultureIgnoreCase) >= 0 || a.Path.EndsWith(filter + ".exe", StringComparison.OrdinalIgnoreCase)).ToList();
                var known = rows.ToDictionary(r => r.Path, StringComparer.OrdinalIgnoreCase); var keep = new HashSet<string>(want.Select(a => a.Path), StringComparer.OrdinalIgnoreCase); for (int i = rows.Count - 1; i >= 0; i--) if (!keep.Contains(rows[i].Path)) rows.RemoveAt(i);
                foreach (var a in want)
                {
                    if (!known.TryGetValue(a.Path, out var r)) { r = new AppRow { Path = a.Path }; rows.Add(r); order = true; var fresh = r; Task.Run(() => { var p = Picture(fresh.Path); Dispatcher.BeginInvoke(new Action(() => fresh.Picture = p), DispatcherPriority.Background); }); }
                    r.App = a; r.Name = a.Parts.Count > 1 ? $"{a.Name}  ({a.Parts.Count})" : a.Name; r.Load = double.IsNaN(a.Cpu) ? 0 : a.Cpu; r.Bytes = a.Memory; r.Cpu = U.N(a.Cpu, "%", a.Cpu >= 9.95 ? "0" : "0.0"); r.Memory = U.Gb(a.Memory); r.Gpu = double.IsNaN(a.Gpu) ? "–" : U.N(a.Gpu, "%"); var rule = e.RuleFor(a.Path); r.Badge = rule is { Percent: > 0, Covered: > 0 } ? $"≤ {rule.Percent}%" : "";
                }
                if (!order) return; var sorted = (sort switch { "memory" => rows.OrderByDescending(r => r.Bytes), "name" => rows.OrderBy(r => r.Name, StringComparer.CurrentCultureIgnoreCase), _ => rows.OrderByDescending(r => Math.Round(r.Load, 1)).ThenByDescending(r => r.App.Window).ThenByDescending(r => r.Bytes) }).ToList();
                for (int i = 0; i < sorted.Count; i++) { int at = rows.IndexOf(sorted[i]); if (at != i) rows.Move(at, i); }
            }
            find.TextChanged += (_, _) => { filter = find.Text.Trim(); Hint(); Fill(true); };
            list.SelectionChanged += (_, _) => { if (list.SelectedItem is AppRow r) { chosen = r.Path; (detail.Content, live) = Detail(r.App); } };
            var order = U.Segments("Sort by", new (string, bool, Action)[] { ("CPU", sort == "cpu", () => { sort = "cpu"; Fill(true); }), ("Memory", sort == "memory", () => { sort = "memory"; Fill(true); }), ("Name", sort == "name", () => { sort = "name"; Fill(true); }) });
            refresh = () => { Fill(n++ % 5 == 0 && !list.IsMouseOver && !list.IsKeyboardFocusWithin); if (chosen != null) { if (list.SelectedItem == null && rows.FirstOrDefault(r => r.Path == chosen) is { } again) list.SelectedItem = again; live?.Invoke(e.Table.Find(chosen)); } };
            detail.Content = U.Card(U.V(6, U.T("Choose an app", 15, "Text", true), U.T("Give it a share of the processor, or get a message when it uses too much memory. All processes of an app count together.", 13.5, "Text2")));
            TextBlock Head(string t) { var x = U.T(t, 12.5, "Text2"); x.TextAlignment = TextAlignment.Right; return x; }
            var heads = U.Cols("*,62,78,58", 0, U.T("App", 12.5, "Text2"), Head("CPU"), Head("Memory"), Head("GPU")); heads.Margin = new Thickness(8, 10, 26, 4);
            var left = new DockPanel { Margin = new Thickness(24, 14, 6, 12) }; var top = U.Cols("*,Auto", 12, U.T("Apps", 26, "Text", true), search); DockPanel.SetDock(top, Dock.Top); DockPanel.SetDock(order, Dock.Top); order.Margin = new Thickness(0, 14, 0, 0); DockPanel.SetDock(heads, Dock.Top); left.Children.Add(top); left.Children.Add(order); left.Children.Add(heads); left.Children.Add(list);
            var g = new Grid(); g.ColumnDefinitions.Add(new ColumnDefinition()); g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(300) }); var side = new ScrollViewer { Content = detail, Margin = new Thickness(8, 66, 20, 12), VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Focusable = false }; Grid.SetColumn(side, 1); g.Children.Add(left); g.Children.Add(side); return g;
        }
        (UIElement, Action<App>) Detail(App a)
        {
            string path = a.Path; var rule = e.RuleFor(path); var use = U.T("", 13.5, "Text2"); void Use(App now) => use.Text = now == null ? "Not running." : $"CPU {U.N(now.Cpu, "%", "0.0")}   Memory {U.Gb(now.Memory)}" + (now.GpuMemory > 0 ? $"   Video memory {U.Gb(now.GpuMemory)}" : "");
            if (a.Blocked != null) return (U.Card(U.V(8, U.T(a.Name, 16, "Text", true), use, U.T(a.Blocked, 13.5, "Text2"))), Use);
            var state = U.T("", 13, "Text2"); var share = U.T("", 20, "AccentText", true); int cores = Environment.ProcessorCount; double value = rule is { Percent: > 0 } ? rule.Percent : 50; void Share() => share.Text = $"{value:0}%";
            var slide = U.Slide("CPU limit in percent", 5, 95, value, 1, v => { value = v; Share(); }); Share(); var apply = U.Btn("Limit CPU", null, "BtnAccent"); var free = U.Btn("Release", () => Do(() => e.Limit(path, 0), null)); apply.Click += (_, _) => { int v = (int)value; Do(() => e.Limit(path, v), null, apply); };
            var keep = U.Toggle("Every time this app runs", "Otherwise it ends with the app.", rule?.Keep == true, on => Do(() => { e.KeepRule(path, on); return null; }, null));
            var gb = U.Styled(new TextBox { Text = (rule is { AlertMb: > 0 } ? rule.AlertMb / 1024.0 : Math.Max(1, Math.Round(a.Memory / 1073741824.0 * 1.5, 1))).ToString("0.#"), Width = 76 }, "Field"); U.Named(gb, "Memory alert in gigabytes");
            CheckBox alert = null; void Alert() { bool on = alert.IsChecked == true; if (!double.TryParse(gb.Text, out double x) || x < .1 || x > 4096) { if (on) { alert.IsChecked = false; Note("Type a size in GB, for example 4.", true); } return; } Do(() => { e.Alert(path, on ? (long)(x * 1024) : 0); return null; }, null); } alert = U.Toggle("Memory alert", null, rule is { AlertMb: > 0 }, _ => Alert()); gb.LostKeyboardFocus += (_, _) => { if (alert.IsChecked == true) Alert(); };
            void Live(App now)
            {
                Use(now); if (now == null) { apply.IsEnabled = false; return; }
                var r = e.RuleFor(path); bool on = r is { Percent: > 0, Covered: > 0 }; free.IsEnabled = on; apply.IsEnabled = !on || r.Percent != (int)value; apply.Content = on ? "Change" : "Limit CPU";
                state.Text = !on ? r?.Problem ?? $"A share of all {cores} logical processors together. The app gets slower while it needs more." : r.Covered == r.Total ? $"On. At most {r.Percent}%" + (r.Total == 1 ? "." : $" for all {r.Total} processes.") : $"On for {r.Covered} of {r.Total} processes. {r.Problem} Close and reopen the app with “Every time this app runs” on, and new processes join from the start.";
            }
            return (U.V(12, U.Card(U.V(10, U.T(a.Name, 16, "Text", true), use, U.Cols("*,Auto", 8, U.T("CPU limit", 14, "Text", true), share), slide, U.H(8, apply, free), state, keep)), U.Card(U.V(8, alert, U.H(8, gb, U.T("GB, all processes together", 13, "Text2")), U.T("A message, nothing else. The app keeps its memory.", 12.5, "Text2")))), Live);
        }

        // ---- performance
        UIElement Performance()
        {
            var about = U.T("", 13.5, "Text2"); var radios = new Dictionary<string, RadioButton>(); bool quiet = false;
            foreach (var p in Profile.All)
            {
                var b = U.Styled(new RadioButton { GroupName = "profile", Margin = new Thickness(p == Profile.All[0] ? 0 : 4, 0, p == Profile.All[4] ? 0 : 4, 0), Content = U.V(5, AtLeft(U.Icon(p.Glyph, 20, "AccentText")), U.T(p.Name, 14, "Text", true), U.T(p.Summary, 12.5, "Text2")) }, "Choice"); U.Named(b, p.Name + ". " + p.Summary);
                var pick = p; b.Checked += (_, _) => { if (!quiet) Do(() => e.SetProfile(pick), null); }; radios[p.Id] = b;
            }
            var cards = U.Cols("*,*,*,*,*", 0, radios.Values.ToArray<UIElement>());
            double max = e.Custom ? e.Profile.CpuMax : 100; var number = U.T($"{max:0}%", 20, "AccentText", true); var slide = U.Slide("Maximum processor speed in percent", 20, 100, max, 1, v => { max = v; number.Text = $"{v:0}%"; }); bool off = e.Custom && e.Profile.Boost == 0; var boost = U.Toggle("Processor boost off", "No speeds above the base speed. Usually the biggest step to a cooler, quieter PC.", off, on => off = on);
            var apply = U.Btn("Apply", null, "BtnAccent"); apply.Click += (_, _) => { int m = (int)max; bool o = off; Do(() => e.SetCpu(m, o), null, apply); };
            var result = U.T("Runs all cores for about seven seconds, twice with the setting and twice without it, and compares the work done.", 13, "Text2"); var test = U.Btn("Check the effect", null); test.Click += async (_, _) =>
            {
                test.IsEnabled = false; result.Text = "Measuring. Please don’t start anything heavy."; var x = await Task.Run(() => { try { return e.TryOut(); } catch (Exception q) when (q is InvalidOperationException or Win32Exception or TimeoutException) { return null; } }); test.IsEnabled = true; if (x == null) { result.Text = "There is nothing to compare right now."; return; }
                string mhz = double.IsNaN(x.MhzWith) || double.IsNaN(x.MhzWithout) ? "" : $" Processor speed {x.MhzWith / 1000:0.0} GHz instead of {x.MhzWithout / 1000:0.0} GHz."; result.Text = x.Clear ? $"Measured here: {Math.Abs(x.Change):0}% {(x.Change > 0 ? "less" : "more")} work per second with this setting.{mhz}" : $"No clear effect on this PC ({x.Change:0}% difference).{mhz} The maker’s firmware, the Windows power mode or a virtual machine can overrule it.";
            };
            var gpus = U.V(10); foreach (var g in e.Gpus.All) gpus.Children.Add(GpuCard(g)); if (e.Gpus.All.Count == 0) gpus.Children.Add(U.Card(U.V(4, U.T("GPU power limit", 15, "Text", true), U.T("Windows reports no graphics hardware on this PC.", 13.5, "Text2"))));
            refresh = () => { quiet = true; foreach (var r in radios) { bool on = !e.Custom && e.Profile.Id == r.Key; if (r.Value.IsChecked != on) r.Value.IsChecked = on; } quiet = false; about.Text = e.Custom ? $"Your own limit is on: at most {e.Profile.CpuMax}%" + (e.Profile.Boost == 0 ? ", boost off." : ".") : e.Profile.Detail; test.Visibility = result.Visibility = PowerPlan.Changed ? Visibility.Visible : Visibility.Collapsed; };
            return Scroll("Performance", null, cards, about, U.Cols("Auto,*", 14, test, result), U.Card(U.V(10, U.Cols("*,Auto", 8, U.V(2, U.T("Your own limit for the whole processor", 15, "Text", true), U.T("The highest speed, in percent of the base speed. Windows may round it to a step the processor knows.", 13, "Text2")), number), slide, boost, AtLeft(apply))), gpus);
        }
        static UIElement AtLeft(FrameworkElement x) { x.HorizontalAlignment = HorizontalAlignment.Left; return x; }
        UIElement GpuCard(Gpu g)
        {
            var c = Report.Checks(e).SkipWhile(x => x.Area != g.Name).FirstOrDefault(x => x.Area == "GPU power limit"); if (g.Nv is not { Usual: > 0 } n || n.Min >= n.Usual) return U.Card(U.V(4, U.T("GPU power limit", 15, "Text", true), U.T(g.Name + ". " + c?.Text, 13.5, "Text2")));
            double w = (e.GpuLimit.On ? e.GpuLimit.Milliwatts : n.Limit) / 1000.0; var number = U.T($"{w:0} W", 20, "AccentText", true); var slide = U.Slide("GPU power limit in watts", Math.Ceiling(n.Min / 1000.0), Math.Floor(n.Usual / 1000.0), w, 1, v => { w = v; number.Text = $"{v:0} W"; });
            var apply = U.Btn("Apply", null, "BtnAccent"); apply.Click += (_, _) => { int mw = (int)(w * 1000); Do(() => e.GpuLimit.Set(n.Uuid, mw), "The driver confirmed the limit.", apply); }; var free = U.Btn("Release", () => Do(() => e.GpuLimit.Release(), "The earlier limit is back."));
            return U.Card(U.V(10, U.Cols("*,Auto", 8, U.V(2, U.T("GPU power limit", 15, "Text", true), U.T($"{g.Name}. Normal limit {n.Usual / 1000.0:0} W. Lower means less heat and noise, and lower frame rates or slower AI. Windows asks for administrator rights. This control has not been tried on a real card by the project yet.", 13, "Text2")), number), slide, U.H(8, apply, free)));
        }

        // ---- battery and cooling
        UIElement BatteryPage()
        {
            var box = new ContentControl { Focusable = false }; string before = null;
            refresh = () =>
            {
                var b = e.Now.Battery; string now = b == null ? "none" : $"{b.Percent}{b.Watts:0.0}{b.PluggedIn}{b.Charging}"; if (now == before) return; before = now; if (b == null) { box.Content = U.Card(U.V(4, U.T("No battery", 15, "Text", true), U.T("This PC runs on mains power.", 13.5, "Text2"))); return; }
                UIElement Line(string a, string v) => U.Cols("190,*", 12, U.T(a, 13.5, "Text2"), U.T(v, 13.5)); string power = double.IsNaN(b.Watts) || Math.Abs(b.Watts) < .05 ? b.PluggedIn ? "Plugged in, not charging" : "–" : b.Watts > 0 ? $"Charging with {b.Watts:0.0} W" : $"Using {-b.Watts:0.0} W from the battery";
                box.Content = U.Card(U.V(8, U.T(U.N(b.Percent, "%"), 30, "Good", true), Line("Now", power), Line("Capacity left", double.IsNaN(b.Health) ? "Not reported by this battery" : $"{b.Health:0}% of new ({b.Full / 1000.0:0.0} of {b.Design / 1000.0:0.0} Wh)"), Line("Charge cycles", b.Cycles > 0 ? b.Cycles.ToString("N0") : "Not reported by this battery"), Line("Voltage", U.N(b.Volts, " V", "0.0"))));
            };
            var why = Report.Checks(e).Where(c => c.Area is "Charge limit" or "Fan control").Select(c => (UIElement)U.Card(U.V(4, U.T(c.Area, 15, "Text", true), U.T(c.Text, 13.5, "Text2")))); var fans = e.Gpus.All.Where(g => !double.IsNaN(g.FanRpm) || !double.IsNaN(g.FanShare)).Select(g => (UIElement)U.Card(U.V(4, U.T("Graphics fan", 15, "Text", true), U.T($"{g.Name}: " + (double.IsNaN(g.FanRpm) ? U.N(g.FanShare, "%") : U.N(g.FanRpm, " rpm")), 13.5, "Text2"))));
            return Scroll("Battery and cooling", null, new UIElement[] { box }.Concat(fans).Concat(why).ToArray());
        }

        // ---- this PC
        static UIElement Aside(TextBlock t) { t.Margin = new Thickness(16, 0, 0, 0); return t; }
        UIElement ThisPc()
        {
            var all = U.V(0); foreach (var c in Report.Checks(e))
            {
                var (glyph, brush, word) = c.State == Support.Works ? ("\uE73E", "Good", "Control") : c.State == Support.ReadOnly ? ("\uE7B3", "AccentText", "Reading") : ("\uE711", "Text2", "Not available"); var i = U.Icon(glyph, 15, brush); i.VerticalAlignment = VerticalAlignment.Top; i.Margin = new Thickness(0, 3, 0, 0);
                var row = U.Cols("26,*,Auto", 0, i, U.V(1, U.T(c.Area, 14, "Text", true), U.T(c.Text, 13, "Text2")), Aside(U.T(word, 12.5, brush))); row.Margin = new Thickness(0, 9, 0, 9); all.Children.Add(row);
            }
            var copy = U.Btn("Copy report", () => { try { Clipboard.SetText(Report.Text(e)); Note("Copied. It contains no names, serial numbers or file paths.", false); } catch (COMException) { Note("Another program is using the clipboard. Try again.", true); } });
            return Scroll("This PC", copy, U.Card(U.V(2, U.T(Report.Windows, 15, "Text", true), U.T($"{Engine.CpuName}, {Environment.ProcessorCount} logical processors, {U.Gb(e.Now.MemoryTotal)} memory", 13.5, "Text2"))), U.Card(all));
        }

        // ---- settings
        UIElement SettingsPage()
        {
            var s = e.Settings; string theme = s["theme"]; UIElement Row(string t, string d, UIElement x) => U.Cols("*,Auto", 16, U.V(2, U.T(t), U.T(d, 12.5, "Text2")), x); void Open(string url) => Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
            var look = U.Segments("Appearance", new (string, bool, Action)[] { ("Windows", theme is "" or "system", () => shell.SetTheme("system")), ("Light", theme == "light", () => shell.SetTheme("light")), ("Dark", theme == "dark", () => shell.SetTheme("dark")) });
            var check = update == null ? U.Btn("Check now", () => shell.LookForUpdate(true)) : U.Btn("See version " + update, () => Open(Updates.Page + update), "BtnAccent");
            return Scroll("Settings", null, U.Card(Row("Appearance", "Follows Windows unless you choose.", look)),
                U.Card(U.V(12, U.Toggle("Start with Windows", "Opens in the tray when you sign in.", Startup.On, on => { try { Startup.On = on; } catch (UnauthorizedAccessException) { Note("Windows didn’t allow this change.", true); } }), U.Toggle("Use the last profile again at the start", "Off: PerfLimiter always starts with everything unchanged.", s.Is("profile.keep"), on => s.Set("profile.keep", on)), U.Toggle("Quit when the window is closed", "Off: it keeps running next to the clock, so that limits stay on.", s.Is("close.quits"), on => s.Set("close.quits", on)))),
                U.Card(U.V(12, U.Toggle("Look for updates once a day", "Asks GitHub for the list of versions. Nothing about your PC is sent and nothing is downloaded by itself.", s.Is("updates"), on => s.Set("updates", on)), Row("PerfLimiter " + Program.Version, "Free and open source, MIT license. This build is unsigned.", check))),
                U.H(8, U.Btn("Source code", () => Open("https://github.com/" + Updates.Repo + "/tree/windows")), U.Btn("Report a problem", () => Open("https://github.com/" + Updates.Repo + "/issues/new"))));
        }
    }
}
