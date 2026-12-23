// The real windows on a real desktop: every page in both looks, the tray panel, keyboard names, and what a click does.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using System.Windows.Media;
using PerfLimiter.Ui;

namespace PerfLimiter.Tests
{
    internal static class Interface
    {
        [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int what, out Box r, int size);
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
        [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
        [StructLayout(LayoutKind.Sequential)] struct Box { internal int L, T, R, B; }
        static readonly string Out = Path.GetFullPath("out/pictures");

        internal static void Run()
        {
            Directory.CreateDirectory(Out); string app = Checks.Worker("ExampleTask"); var load = Checks.Start(app, "--busy 1"); using var wake = new EventWaitHandle(false, EventResetMode.AutoReset); using var quit = new EventWaitHandle(false, EventResetMode.AutoReset);
            var engine = new Engine(); var shell = new Shell(wake, quit, false, engine); Exception wrong = null; var d = shell.App.Dispatcher;
            var t = new Thread(() => { try { Drive(shell, d, app, wake); } catch (Exception e) { wrong = e; } finally { quit.Set(); } }) { IsBackground = true }; t.SetApartmentState(ApartmentState.STA); t.Start();
            int code = shell.Go(); t.Join(3000); Checks.Stop(load); Checks.Is(wrong == null && code == 0, "the interface runs and ends in order", wrong); Checks.Is(!PowerPlan.Changed && !engine.Guard.Alive, "nothing is changed after quitting");
            if (Data.Exists("last-error.txt")) Checks.Is(false, "no error in the interface", string.Join("\n", Data.Read("last-error.txt")));
        }
        static void Drive(Shell s, System.Windows.Threading.Dispatcher d, string app, EventWaitHandle wake)
        {
            MainWindow w = null; Checks.Is(Checks.Until(() => d.Invoke(() => (w = s.App.Windows.OfType<MainWindow>().FirstOrDefault()) is { IsVisible: true })), "window opens"); Thread.Sleep(9000);
            foreach (string look in new[] { "dark", "light" })
            {
                d.Invoke(() => s.SetTheme(look)); foreach (var p in MainWindow.Pages)
                {
                    d.Invoke(() => { w.Go(p.Id); w.Topmost = true; w.Activate(); }); Thread.Sleep(p.Id == "apps" ? 1600 : 900);
                    if (p.Id == "apps") { d.Invoke(() => { var l = Find<ListBox>(w).First(); l.SelectedItem = l.Items.OfType<AppRow>().FirstOrDefault(r => r.Path.Equals(app, StringComparison.OrdinalIgnoreCase)); }); Thread.Sleep(1200); }
                    Shoot(w, d, look + "-" + p.Id); d.Invoke(() => Names(w, p.Id));
                }
            }
            (double W, double H) size = d.Invoke(() => (w.Width, w.Height)); d.Invoke(() => { w.Width = w.MinWidth; w.Height = w.MinHeight; });
            foreach (var p in MainWindow.Pages) { d.Invoke(() => w.Go(p.Id)); Thread.Sleep(900); Shoot(w, d, "small-" + p.Id); d.Invoke(() => { Names(w, "small " + p.Id); Inside(w, "small " + p.Id); }); }
            d.Invoke(() => { w.Width = size.W; w.Height = size.H; });
            // What the buttons do
            d.Invoke(() => { s.SetTheme("dark"); w.Go("apps"); }); Thread.Sleep(1300); d.Invoke(() => { var l = Find<ListBox>(w).First(); l.SelectedItem = l.Items.OfType<AppRow>().First(r => r.Path.Equals(app, StringComparison.OrdinalIgnoreCase)); }); Thread.Sleep(300);
            d.Invoke(() => { Find<Slider>(w).First().Value = 10; Click(w, "Limit CPU"); }); Checks.Is(Checks.Until(() => s.Engine.RuleFor(app) is { Percent: 10, Covered: > 0 }), "Limit CPU limits the chosen app"); Thread.Sleep(5000); Shoot(w, d, "dark-apps-limited");
            d.Invoke(() => w.Go("performance")); Thread.Sleep(500); d.Invoke(() => Find<RadioButton>(w).First(r => r.GroupName == "profile" && System.Windows.Automation.AutomationProperties.GetName(r).StartsWith("Quiet")).IsChecked = true); bool plan = PowerPlan.Read(PowerPlan.Active(), PowerPlan.Boost, true) != null; if (plan) Checks.Is(Checks.Until(() => PowerPlan.Changed && s.Engine.Profile.Id == "quiet"), "choosing Quiet changes the Windows plan"); Thread.Sleep(1500); Shoot(w, d, "dark-performance-quiet");
            d.Invoke(() => w.Go("overview")); Thread.Sleep(1800); Shoot(w, d, "dark-overview-changed"); var area = System.Windows.Forms.Screen.PrimaryScreen.Bounds; Ui.Panel panel = null; d.Invoke(() => { w.Topmost = false; w.WindowState = WindowState.Minimized; panel = s.ShowPanel(new System.Drawing.Point(area.Right - 60, area.Bottom - 10)); }); Thread.Sleep(2500);
            if (d.Invoke(() => panel.IsVisible)) { Shoot(panel, d, "dark-panel"); d.Invoke(() => { var wa = System.Windows.Forms.Screen.PrimaryScreen.WorkingArea; var b = Bounds(panel); Checks.Is(b.L >= wa.Left && b.R <= wa.Right && b.T >= wa.Top && b.B <= wa.Bottom, "tray panel is fully on the screen", $"{b.L},{b.T},{b.R},{b.B}"); panel.Close(); }); } else Checks.Info("tray panel lost the focus before the picture");
            d.Invoke(() => { w.WindowState = WindowState.Normal; w.Go("overview"); }); Thread.Sleep(1300); d.Invoke(() => Click(w, "Release everything")); Checks.Is(Checks.Until(() => !s.Engine.Changed && !PowerPlan.Changed), "Release everything");

            using var me = Process.GetCurrentProcess(); void Tour(int times) { for (int i = 0; i < times; i++) foreach (var p in MainWindow.Pages) d.Invoke(() => { w.Go(p.Id); w.UpdateLayout(); }, System.Windows.Threading.DispatcherPriority.ApplicationIdle); }
            (long, int) Now() { d.Invoke(() => { }, System.Windows.Threading.DispatcherPriority.ApplicationIdle); GC.Collect(); GC.WaitForPendingFinalizers(); GC.Collect(); me.Refresh(); return (me.PrivateMemorySize64 >> 10, me.HandleCount); }
            // The first round fills caches. A leak would go on growing in the second one.
            Tour(4); var a = Now(); Tour(20); var b = Now(); Tour(20); var c = Now(); Checks.Is(c.Item1 - b.Item1 < 10 << 10 && c.Item2 - b.Item2 < 30, "240 page changes leave nothing behind", $"first half {b.Item1 - a.Item1} KB, {b.Item2 - a.Item2} handles; second half {c.Item1 - b.Item1} KB, {c.Item2 - b.Item2} handles");

            d.Invoke(() => w.Close()); Checks.Is(Checks.Until(() => d.Invoke(() => !s.App.Windows.OfType<MainWindow>().Any())) && !s.Engine.Visible, "closing the window leaves it in the tray"); wake.Set(); Checks.Is(Checks.Until(() => d.Invoke(() => s.App.Windows.OfType<MainWindow>().Any(x => x.IsVisible))), "a second start brings the window back"); Thread.Sleep(400);
        }
        static Box Bounds(Window w) { DwmGetWindowAttribute(new WindowInteropHelper(w).Handle, 9, out var b, 16); return b; }
        [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(System.Drawing.Point p);
        [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint what);
        [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
        static bool OnTop(Window w, System.Windows.Threading.Dispatcher d, IntPtr h)
        {
            var b = d.Invoke(() => Bounds(w)); int x = b.R - b.L, y = b.B - b.T; if (w is MainWindow && GetForegroundWindow() != h) return false;
            for (int i = 1; i < 10; i++) for (int j = 1; j < 10; j++) if (GetAncestor(WindowFromPoint(new System.Drawing.Point(b.L + x * i / 10, b.T + y * j / 10)), 2) != h) return false;
            return true;
        }
        // Something of Windows may lie over the app, such as an open Start menu. Such a picture would prove nothing.
        static void InFront(Window w, System.Windows.Threading.Dispatcher d, string name)
        {
            IntPtr h = d.Invoke(() => new WindowInteropHelper(w).Handle); for (int i = 0; i < 6; i++)
            {
                if (OnTop(w, d, h)) { if (i > 0) Thread.Sleep(500); return; }
                if (i % 2 == 0 && w is MainWindow) { keybd_event(0x1B, 0, 0, UIntPtr.Zero); keybd_event(0x1B, 0, 2, UIntPtr.Zero); Thread.Sleep(500); }
                d.Invoke(() => { w.Activate(); SetForegroundWindow(h); }); Thread.Sleep(300);
            }
            Checks.Is(false, "picture " + name + ": the app is in front");
        }
        static void Shoot(Window w, System.Windows.Threading.Dispatcher d, string name)
        {
            var b = d.Invoke(() => { w.UpdateLayout(); return Bounds(w); }); SetCursorPos(b.L + 3, b.B - 3); InFront(w, d, name); Thread.Sleep(150); int x = b.R - b.L, y = b.B - b.T; if (x < 50 || y < 50) { Checks.Is(false, "picture " + name); return; }
            using var p = new Bitmap(x, y); using (var g = Graphics.FromImage(p)) try { g.CopyFromScreen(b.L, b.T, 0, 0, p.Size); } catch (System.ComponentModel.Win32Exception) { Checks.Info("no desktop to photograph"); return; }
            p.Save(Path.Combine(Out, name + ".png"), ImageFormat.Png); var colors = new HashSet<int>(); for (int i = 0; i < x; i += 9) for (int j = 0; j < y; j += 9) colors.Add(p.GetPixel(i, j).ToArgb()); if (colors.Count < 12) Checks.Is(false, "picture " + name + " is empty", colors.Count);
        }
        static IEnumerable<T> Find<T>(DependencyObject o) where T : DependencyObject { for (int i = 0; i < VisualTreeHelper.GetChildrenCount(o); i++) { var c = VisualTreeHelper.GetChild(o, i); if (c is T t) yield return t; foreach (var x in Find<T>(c)) yield return x; } }
        static void Click(Window w, string text) { var b = Find<Button>(w).First(x => x.Content as string == text); if (!b.IsEnabled) throw new InvalidOperationException(text + " is off"); ((System.Windows.Automation.Provider.IInvokeProvider)new ButtonAutomationPeer(b).GetPattern(PatternInterface.Invoke)).Invoke(); }
        // Buttons, switches and fields must not be cut off at the right edge.
        static void Inside(Window w, string page)
        {
            var root = (FrameworkElement)w.Content; var cut = Find<Control>(w).Where(c => c.IsVisible && c.IsTabStop && c.ActualWidth > 0 && c is ButtonBase or Slider or TextBox).Where(c => { var r = c.TransformToAncestor(root).TransformBounds(new Rect(c.RenderSize)); return r.Left < 0 || r.Right > root.ActualWidth + 1; }).Select(c => c.GetType().Name + " " + System.Windows.Automation.AutomationProperties.GetName(c)).ToList();
            Checks.Is(cut.Count == 0, page + ": nothing is cut off at the edge", cut.Count == 0 ? null : string.Join(", ", cut));
        }
        static void Names(Window w, string page)
        {
            var silent = new List<string>(); foreach (var c in Find<Control>(w).Where(c => c.IsVisible && c.Focusable && c.IsTabStop && c is ButtonBase or Slider or TextBox && c is not RepeatButton && c is not Thumb)) if (string.IsNullOrWhiteSpace(UIElementAutomationPeer.CreatePeerForElement(c)?.GetName())) silent.Add(c.GetType().Name);
            Checks.Is(silent.Count == 0, page + ": every control has a name for screen readers", silent.Count == 0 ? null : string.Join(",", silent)); var cut = Find<TextBlock>(w).Where(t => t.IsVisible && (t.ActualWidth < 9 && t.Text.Length > 2 || t.ActualWidth < 24 && t.Text.Length > 5)).Select(t => t.Text).ToList(); Checks.Is(cut.Count == 0, page + ": no text is squeezed", cut.Count == 0 ? null : string.Join(" | ", cut));
        }
    }
}
