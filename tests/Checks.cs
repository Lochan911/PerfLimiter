// Checks.exe            everything      Checks.exe logic | limits | power | leaks | ui     one part
// Loads run only in worker processes started here. The power plan of this PC is changed for some seconds and put back.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using Microsoft.Win32;

namespace PerfLimiter.Tests
{
    internal static class Checks
    {
        static int passed, failed;
        internal static void Is(bool ok, string name, object got = null) { if (ok) passed++; else failed++; Console.WriteLine((ok ? "  ok    " : "  FAIL  ") + name + (got == null ? "" : "  [" + got + "]")); }
        internal static void Info(string s) => Console.WriteLine("  info  " + s);
        internal static bool Until(Func<bool> f, int ms = 6000) { var w = Stopwatch.StartNew(); while (w.ElapsedMilliseconds < ms) { if (f()) return true; Thread.Sleep(60); } return f(); }

        [STAThread]
        static int Main(string[] a)
        {
            string how = a.Length > 0 ? a[0] : "";
            if (how is "--guard" or "--restore" or "--gpu-agent") return Program.Main(a);
            if (how == "--busy") return Busy(a.Length > 1 ? int.Parse(a[1]) : Environment.ProcessorCount);
            if (how == "--parent") { using var c = Start(Processes.OwnPath, "--busy 1"); Thread.Sleep(90000); return 0; }
            if (how == "--own-limit") { Processes.Workers = a[2]; using var e = new Engine(); e.Sample(); Thread.Sleep(300); e.Sample(); Console.WriteLine(e.Limit(a[1], 15) ?? "on"); Thread.Sleep(60000); return 0; }
            if (how == "--own-power") { using var e = new Engine(); Console.WriteLine((e.SetProfile(Profile.Find("saver")) ?? "on") + " " + e.Guard.Id); Thread.Sleep(60000); return 0; }
            var parts = new (string, Action)[] { ("logic", Logic.Run), ("power", Power.Run), ("limits", Limits.Run), ("leaks", Limits.Leaks), ("ui", Interface.Run) };
            foreach (var (name, run) in parts)
                if (how.Length == 0 || a.Contains(name)) { Console.WriteLine(name); var w = Stopwatch.StartNew(); try { run(); } catch (Exception e) { Is(false, name + " stopped: " + e); } Console.WriteLine($"        {w.Elapsed.TotalSeconds:0.0} s"); }
            Console.WriteLine($"{passed} passed, {failed} failed"); return failed == 0 ? 0 : 1;
        }
        static int Busy(int threads) { for (int i = 0; i < threads; i++) new Thread(() => { while (true) Thread.SpinWait(20000); }) { IsBackground = true }.Start(); Thread.Sleep(90000); return 0; }
        internal static Process Start(string file, string args, bool read = false) => Process.Start(new ProcessStartInfo(file, args) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = read });
        internal static void Stop(params Process[] all) { foreach (var p in all) try { if (!p.HasExited) { p.Kill(); p.WaitForExit(4000); } } catch (InvalidOperationException) { } }
        /// A copy of this program under another name, so that it counts as an app of its own.
        internal static string Worker(string name) { string dir = Path.Combine(Data.Folder, "workers"); Directory.CreateDirectory(dir); string f = Path.Combine(dir, name + ".exe"); File.Copy(Processes.OwnPath, f, true); Processes.Workers = dir; return f; }
        internal static double Use(string path, int ms = 2000)
        {
            Dictionary<(int, long), long> Look() => Processes.Read().Where(p => string.Equals(Processes.PathOf(p.Id), path, StringComparison.OrdinalIgnoreCase)).ToDictionary(p => p.Key, p => p.Cpu);
            var a = Look(); var w = Stopwatch.StartNew(); Thread.Sleep(ms); var b = Look(); return b.Sum(x => x.Value - (a.TryGetValue(x.Key, out long o) ? o : 0)) / 1e5 / w.Elapsed.TotalSeconds / Environment.ProcessorCount;
        }
    }

    internal static class Logic
    {
        sealed class Card : INv
        {
            internal int Limit = 300000, Reject; internal readonly List<int> Writes = new();
            public List<NvState> Read() => new() { new NvState { Uuid = "GPU-1", Limit = Limit, Usual = 300000, Min = 100000, Max = 360000, Watts = 120, Temperature = 55 }, new NvState { Uuid = "GPU-laptop" } };
            public string SetLimit(string u, int mw) { Writes.Add(mw); if (Reject > 0) { Reject--; return "refused"; } Limit = mw; return null; }
            public void Dispose() { }
        }
        static string Talk(Card c, params string[] lines) { var w = new StringWriter { NewLine = "\n" }; GpuAgent.Serve(new StringReader(string.Join("\n", lines)), w, c); return w.ToString().Trim().Replace("\n", " / "); }

        internal static void Run()
        {
            var (a, p) = Gpus.Busy(new KeyValuePair<string, double>[] { new("pid_100_luid_0x00000000_0x0000C5D7_phys_0_eng_0_engtype_3D", 30), new("pid_200_luid_0x00000000_0x0000C5D7_phys_0_eng_0_engtype_3D", 50), new("pid_100_luid_0x00000000_0x0000C5D7_phys_0_eng_1_engtype_Copy", 45), new("pid_100_luid_0x00000000_0x0000AAAA_phys_0_eng_0_engtype_3D", 5), new("odd", 9) });
            Checks.Is(a["luid_0x00000000_0x0000C5D7"] == 80 && a["luid_0x00000000_0x0000AAAA"] == 5 && a.Count == 2, "GPU: parts of one engine add up, different engines don't"); Checks.Is(p[100] == 45 && p[200] == 50, "GPU: busiest engine of each process");
            Checks.Is(Gpus.LuidName(0, 0xC5D7) == "luid_0x00000000_0x0000C5D7", "GPU: adapter name as in the counters");

            const string json = "[{\"tag_name\":\"v9.9.9\"},{\"tag_name\":\"windows-0.2.0\",\"draft\":true},{\"tag_name\":\"windows-0.1.0-preview.1\"},{\"tag_name\":\"windows-0.2.0-preview.3\"},{\"tag_name\":\"windows-0.2.0-preview.2\"},{\"tag_name\":\"windows-1.0&x\"}]";
            Checks.Is(Updates.Newer("0.2.0-preview.1", json) == "0.2.0-preview.3", "update: newest Windows version; Mac versions, drafts and odd names are ignored"); Checks.Is(Updates.Newer("0.2.0", json) == null && Updates.Compare("0.10.0", "0.9.9") > 0, "update: a final version is newer than its previews");

            try { Checks.Is(Updates.Newer("0.0.1") != null, "update: GitHub's real list is understood"); } catch (System.Net.WebException e) { Checks.Info("SKIPPED: GitHub's real list. " + e.Message); }
            if (!Startup.On) { Startup.On = true; bool on = Startup.On; Startup.On = false; Checks.Is(on && !Startup.On, "start with Windows: on and off again"); }

            Checks.Is(Rule.Parse("30|2048|C:\\a = b\\x.exe") is { Percent: 30, AlertMb: 2048, Path: "C:\\a = b\\x.exe" }, "saved rule"); foreach (string bad in new[] { "", "x", "3|0|C:\\a.exe", "99|0|C:\\a.exe", "-5|0|C:\\a.exe", "50|-1|C:\\a.exe", "50|0|", "50|0|C:\\a|b.exe", "50|0|C:\\a\u0001.exe" }) Checks.Is(Rule.Parse(bad) == null, "damaged rule is ignored: \"" + bad + "\"");
            Data.Write("settings.txt", new[] { "theme=dark", "future=1", "app=40|0|C:\\x.exe", "app=broken", "=", "junk" }); var s = new Settings(); s.Set("updates", true); s = new Settings(); Checks.Is(s["theme"] == "dark" && s.Is("future") && s.Is("updates") && s.Rules.Count == 2, "settings survive, unknown ones are kept"); Data.Delete("settings.txt");

            var h = new History(); for (int i = 0; i < 4000; i++) h.Add(i, i % 100 == 0 ? double.NaN : 50); Checks.Is(h.Get(false).Length is > 120 and < 130 && h.Get(true).Length is > 355 and < 365, "history: two minutes in detail, one hour in steps", h.Get(false).Length + "/" + h.Get(true).Length);

            Engine.Effect E(params double[] v) { var x = new Engine.Effect(); x.With.Add((v[0], v[1])); x.Without.Add((v[2], v[3])); x.With.Add((v[4], v[5])); x.Without.Add((v[6], v[7])); return x; }
            Checks.Is(E(60, 1800, 100, 3000, 61, 1800, 101, 3000).Clear && E(60, double.NaN, 100, double.NaN, 61, double.NaN, 101, double.NaN).Clear, "effect check: a real difference is reported");
            Checks.Is(!E(80, 3476, 100, 3473, 84, 3476, 101, 3473).Clear && !E(80, 3000, 100, 3500, 99, 3000, 90, 3500).Clear && !E(97, 3000, 100, 3500, 97, 3000, 100, 3500).Clear, "effect check: noise, an unchanged processor speed and tiny differences are not");

            // The NVIDIA part against a simulated card. No real card is involved.
            var c = new Card(); Checks.Is(Talk(c, "set GPU-1 200000") == "ok" && c.Limit == 300000 && c.Writes.SequenceEqual(new[] { 200000, 300000 }), "simulated card: limit set, and back when the app is gone");
            c = new Card(); Checks.Is(Talk(c, "set GPU-1 310000", "set GPU-1 99999", "set GPU-1 -5", "set GPU-2 200000", "set GPU-laptop 90000", "rm x", "").Split('/').All(x => x.Trim().StartsWith("no ")) && c.Writes.Count == 0, "simulated card: nothing above normal, below the range or unknown is ever written");
            c = new Card { Limit = 250000 }; Checks.Is(Talk(c, "set GPU-1 200000", "set GPU-1 150000", "restore") == "ok / ok / ok" && c.Limit == 250000, "simulated card: back to the person's own earlier limit");
            c = new Card { Reject = 1 }; Checks.Is(Talk(c, "set GPU-1 200000").StartsWith("no refused") && c.Limit == 300000, "simulated card: a refusal is reported and changes nothing");
            var o = new Card(); using (var pipe = new Steps("set GPU-1 200000", () => o.Limit = 220000)) GpuAgent.Serve(pipe, new StringWriter(), o); Checks.Is(o.Limit == 220000, "simulated card: a later change by another tool stays");
            Checks.Is(GpuAgent.Main("..\\evil") == 2, "administrator part refuses a strange pipe name");
        }
        sealed class Steps : TextReader { string first; readonly Action then; internal Steps(string f, Action t) { first = f; then = t; } public override string ReadLine() { if (first != null) { var f = first; first = null; return f; } then(); return null; } }
    }

    internal static class Power
    {
        static readonly (Guid, bool)[] Watched = (from g in new[] { PowerPlan.MaxState, PowerPlan.MaxState1, PowerPlan.MinState, PowerPlan.MinState1, PowerPlan.Boost, PowerPlan.Preference, PowerPlan.Preference1 } from ac in new[] { true, false } select (g, ac)).ToArray();
        static string All() { var s = PowerPlan.Active(); return s + " " + string.Join(",", Watched.Select(w => PowerPlan.Read(s, w.Item1, w.Item2)?.ToString() ?? "-")); }
        static bool Once() { using var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\RunOnce"); return k?.GetValue("PerfLimiter.Restore") != null; }
        static string Cmd(string f, string a) { using var p = Checks.Start(f, a, true); string s = p.StandardOutput.ReadToEnd(); p.WaitForExit(); return s; }

        internal static void Run()
        {
            string before = All(); Checks.Info("plan " + before); var scheme = PowerPlan.Active();
            if (PowerPlan.Read(scheme, PowerPlan.MaxState, true) == null) { Checks.Info("SKIPPED: this machine's plan has no processor settings"); return; }
            using (var e = new Engine())
            {
                Checks.Is(e.SetCpu(55, true) == null && PowerPlan.Read(scheme, PowerPlan.MaxState, true) == 55 && PowerPlan.Read(scheme, PowerPlan.MaxState, false) == 55 && PowerPlan.Read(scheme, PowerPlan.Boost, true) is 0 or null, "limit for the whole processor is in the Windows plan");
                Checks.Is(PowerPlan.Read(scheme, PowerPlan.MinState, true) <= 55, "the minimum never stands above the maximum", PowerPlan.Read(scheme, PowerPlan.MinState, true));
                string cfg = Cmd("powercfg.exe", "/query SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX"); Checks.Is(cfg.Contains("0x00000037"), "Windows' own powercfg shows the same value"); Checks.Is(e.Guard.Alive && Once(), "recovery process runs, and a restore waits for the next sign-in");
                foreach (var p in Profile.All) { Checks.Is(e.SetProfile(p) == null, "profile " + p.Name); if (p.Id == "ai") { string q = Cmd("powercfg.exe", "/requests"); Checks.Is(q.IndexOf("Checks.exe", StringComparison.OrdinalIgnoreCase) >= 0, "Local AI keeps the PC awake, as Windows itself lists"); } }
                Checks.Is(e.SetProfile(Profile.All[0]) == null && All() == before && !Once() && !PowerPlan.Changed && !e.Guard.Alive, "Balanced: every value is back, nothing is left running", All() == before ? null : All());
                Checks.Is(Cmd("powercfg.exe", "/requests").IndexOf("Checks.exe", StringComparison.OrdinalIgnoreCase) < 0, "the PC may sleep again");

                e.SetCpu(70, false); Cmd("powercfg.exe", "/setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 88"); for (int i = 0; i < 6; i++) e.Sample(); Checks.Is(PowerPlan.Read(scheme, PowerPlan.MaxState, true) == 88 && e.Profile == Profile.All[0] && !PowerPlan.Changed, "a change by somebody else wins");
                int was = int.Parse(before.Split(' ')[1].Split(',')[0]); Cmd("powercfg.exe", "/setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX " + was); Checks.Is(All() == before, "and the rest is back to normal", All());

                e.SetCpu(40, true); var x = e.TryOut(); Checks.Is(x != null && PowerPlan.Read(scheme, PowerPlan.MaxState, true) == 40, "the effect check ends with the limit still on"); Checks.Info($"effect of 40% without boost here: {x.Change:0.0}% less work, {x.MhzWith:0} instead of {x.MhzWithout:0} MHz" + (x.Clear ? "" : "  (no clear effect: virtual machines usually hide it)"));
            }
            Checks.Is(All() == before, "closing puts the plan back", All());

            using (var owner = Checks.Start(Processes.OwnPath, "--own-power", true))
            { string said = owner.StandardOutput.ReadLine(); Checks.Is(said.StartsWith("on") && All() != before, "second copy changed the plan"); Checks.Stop(owner); Checks.Is(Checks.Until(() => All() == before && !PowerPlan.Changed), "after a crash the recovery process puts it back", All()); }
            using (var owner = Checks.Start(Processes.OwnPath, "--own-power", true))
            {
                string said = owner.StandardOutput.ReadLine(); using (var g = Process.GetProcessById(int.Parse(said.Split(' ')[1]))) { g.Kill(); g.WaitForExit(); } Checks.Stop(owner); Thread.Sleep(600); Checks.Is(All() != before && Once(), "both processes killed, as in a power cut: the change is still there and on record");
                using var r = Checks.Start(Processes.OwnPath, "--restore"); r.WaitForExit(); Checks.Is(r.ExitCode == 0 && All() == before && !Once(), "the restore at the next sign-in puts it back", All());
            }
        }
    }

    internal static class Limits
    {
        internal static void Run()
        {
            string app = Checks.Worker("LoadOne"), other = Checks.Worker("LoadTwo"); int n = Environment.ProcessorCount; Processes.Workers = null;
            var a = Checks.Start(app, "--busy " + n); var b = Checks.Start(app, "--parent"); Thread.Sleep(700);
            using var e = new Engine(); var told = new List<string>(); e.Told += (t, m, _) => told.Add(t + ": " + m); e.Sample(); Thread.Sleep(500); e.Sample();
            try
            {
                Checks.Is(e.Table.Find(app)?.Parts.Count >= 3, "all processes of one program file are one app", e.Table.Find(app)?.Parts.Count); Checks.Is(e.Now.Cpu > 50, "processor load is measured", e.Now.Cpu);
                string admin = e.Limit(app, 20); Checks.Is(admin?.Contains("administrator") == true && e.RuleFor(app) is null or { Percent: 0 }, "an elevated app is refused with the reason", admin);
                Processes.Workers = Path.GetDirectoryName(app); Checks.Is(e.Limit(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"), 20) != null && e.Limit(Processes.OwnPath, 20) != null && e.Limit("C:\\not\\there.exe", 20) != null, "Windows, PerfLimiter itself and closed apps are refused");
                double free = Checks.Use(app); string bad = e.Limit(app, 20); Thread.Sleep(300); double limited = Checks.Use(app); var r = e.RuleFor(app); Checks.Is(bad == null && r.Covered == r.Total && r.Total >= 3, "limit covers every process", bad ?? r.Covered + " of " + r.Total);
                Checks.Is(e.Limit(app, 45) == null, "limit can be changed"); Thread.Sleep(300); double more = Checks.Use(app); using var late = Checks.Start(app, "--busy " + n); Thread.Sleep(200); e.Sample(); Thread.Sleep(300); double withLate = Checks.Use(app); Checks.Is(e.RuleFor(app).Total >= 4 && e.RuleFor(app).Covered == e.RuleFor(app).Total, "a process started later joins the same limit");
                Checks.Is(e.Limit(app, 0) == null, "release"); Thread.Sleep(300); double after = Checks.Use(app); Checks.Info($"CPU of the app: free {free:0.0}%, limit 20: {limited:0.0}%, limit 45: {more:0.0}%, with a late process {withLate:0.0}%, released {after:0.0}%");
                Checks.Is(free > 70 && limited is > 10 and < 26 && more is > 30 and < 52 && withLate < 52 && after > 70, "the app really gets this share, and all of it back"); Checks.Is(!late.HasExited && !a.HasExited, "nothing was closed"); Checks.Stop(late);

                Checks.Is(e.Limit(app, 20) == null && e.Guard.Alive, "limit on again"); int id = e.Guard.Id; using (var g = Process.GetProcessById(id)) { g.Kill(); g.WaitForExit(); } e.Sample(); Checks.Is(e.Guard.Alive && e.Guard.Id != id && e.RuleFor(app).Percent == 20, "a lost recovery process is replaced, the limit stays"); 
                e.Alert(app, 1); e.Sample(); e.Sample(); Checks.Is(told.Count(t => t.Contains("memory")) == 1, "memory alert comes once", string.Join(" / ", told)); e.Alert(app, 0);
                e.KeepRule(app, true); Checks.Is(new Settings().Rules.Count == 1, "a kept rule is saved"); Checks.Stop(a, b); foreach (var p in Process.GetProcessesByName("LoadOne")) Checks.Stop(p); Thread.Sleep(200); e.Sample(); Checks.Is(e.ActiveRules().Length == 0, "no limit without the app");
                using (var again = Checks.Start(app, "--busy " + n)) { Thread.Sleep(300); e.Sample(); Thread.Sleep(300); Checks.Is(e.ActiveRules().Length == 1 && Checks.Use(app, 1200) < 27, "a kept limit applies when the app starts again"); Checks.Is(e.ReleaseAll() == null && !e.Changed && new Settings().Rules.Count == 0 && !e.Guard.Alive, "release everything"); Checks.Stop(again); }

                using var w = Checks.Start(other, "--busy " + n); Thread.Sleep(400); using var owner = Checks.Start(Processes.OwnPath, "--own-limit \"" + other + "\" \"" + Path.GetDirectoryName(app) + "\"", true); string said = owner.StandardOutput.ReadLine(); Thread.Sleep(300);
                double held = Checks.Use(other, 1500); Checks.Stop(owner); Thread.Sleep(500); double back = Checks.Use(other, 1500); Checks.Is(said == "on" && held < 22 && back > 60 && !w.HasExited, "after a crash the app is free again within half a second", $"{said}, {held:0.0}% then {back:0.0}%"); Checks.Stop(w);
            }
            finally { Checks.Stop(a, b); foreach (string s in new[] { "LoadOne", "LoadTwo" }) foreach (var p in Process.GetProcessesByName(s)) Checks.Stop(p); }
        }
        internal static void Leaks()
        {
            using var e = new Engine(); using var me = Process.GetCurrentProcess(); for (int i = 0; i < 40; i++) { e.Sample(); Thread.Sleep(5); }
            long Private() { GC.Collect(); GC.WaitForPendingFinalizers(); GC.Collect(); me.Refresh(); return me.PrivateMemorySize64; }
            long m = Private(); int h = me.HandleCount; var w = Stopwatch.StartNew(); var c = me.TotalProcessorTime; for (int i = 0; i < 600; i++) e.Sample(); double each = w.Elapsed.TotalMilliseconds / 600; me.Refresh(); double cpu = (me.TotalProcessorTime - c).TotalMilliseconds / 600; long grown = Private() - m; me.Refresh(); int more = me.HandleCount - h;
            Checks.Info($"one reading takes {each:0.0} ms, {cpu:0.0} ms of processor time"); Checks.Is(grown < 6 << 20 && more < 20, "600 readings leave no memory or handles behind", $"{grown / 1024} KB, {more} handles");
            Thread.Sleep(1000); e.Sample(); Checks.Is(!double.IsNaN(e.Now.Cpu), "processor use after a second"); Checks.Info("\n" + Report.Text(e)); Checks.Is(!Report.Text(e).Contains(Environment.UserName) && !Report.Text(e).Contains(Environment.MachineName), "the report names neither the person nor the PC");
        }
    }
}
