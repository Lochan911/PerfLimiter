// Measures, keeps the limits in place, and puts everything back.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using Microsoft.Win32;

namespace PerfLimiter
{
    internal sealed class Profile
    {
        internal string Id, Name, Glyph, Summary, Detail; internal int CpuMax = 100; internal int? Boost, Preference; internal bool Awake, PluggedInOnly;
        internal static readonly Profile[] All =
        {
            new() { Id = "balanced", Name = "Balanced", Glyph = "\uE9D9", Summary = "Windows decides", Detail = "Changes nothing. Your own Windows power settings apply." },
            new() { Id = "gaming", Name = "Gaming", Glyph = "\uE7FC", Summary = "Quick to full speed", Detail = "While plugged in, asks the processor to raise its speed sooner and hold it longer. This isn’t overclocking: the maker’s limits stay in force.", Boost = 2, Preference = 0, PluggedInOnly = true },
            new() { Id = "ai", Name = "Local AI", Glyph = "\uE99A", Summary = "Long runs, no sleep", Detail = "Keeps the PC awake while PerfLimiter runs, so that a long job isn’t cut off, and prefers speed while plugged in. The screen may still turn off.", Boost = 1, Preference = 20, Awake = true, PluggedInOnly = true },
            new() { Id = "quiet", Name = "Quiet", Glyph = "\uE74F", Summary = "No turbo", Detail = "Switches processor boost off. The processor stays at or below its base speed, which makes less heat, so fans have less to do. Short tasks take longer.", Boost = 0, Preference = 60 },
            new() { Id = "saver", Name = "Power saving", Glyph = "\uE945", Summary = "60% speed, no turbo", Detail = "Boost off and the processor limited to 60% of its base speed. Everything heavy takes noticeably longer.", CpuMax = 60, Boost = 0, Preference = 90 },
        };
        internal static Profile Find(string id) => All.FirstOrDefault(p => p.Id == id);
        internal List<Want> Wants()
        {
            var w = new List<Want>(); void Add(Guid g, int v) => w.Add(new Want { Setting = g, Value = v, PluggedInOnly = PluggedInOnly });
            if (CpuMax < 100) { Add(PowerPlan.MaxState, CpuMax); Add(PowerPlan.MaxState1, CpuMax); }
            if (Boost is int b) Add(PowerPlan.Boost, b);
            if (Preference is int e) { Add(PowerPlan.Preference, e); Add(PowerPlan.Preference1, e); }
            return w;
        }
    }

    // A minute or two in detail, an hour in ten-second steps. In memory only.
    internal sealed class History
    {
        internal struct Point { internal double At, Value; }
        readonly List<Point> fine = new(), coarse = new(); double sum, start = -1; int n;
        internal void Add(double at, double v)
        {
            lock (fine)
            {
                fine.Add(new Point { At = at, Value = v }); fine.RemoveAll(p => p.At < at - 125);
                if (start < 0) start = at;
                if (!double.IsNaN(v)) { sum += v; n++; }
                if (at - start < 10) return;
                coarse.Add(new Point { At = at, Value = n > 0 ? sum / n : double.NaN }); coarse.RemoveAll(p => p.At < at - 3610); sum = n = 0; start = at;
            }
        }
        internal Point[] Get(bool hour) { lock (fine) return (hour ? coarse : fine).ToArray(); }
    }

    // What should happen to one app. Saved only if the person wants it every time.
    internal sealed class Rule
    {
        internal string Path, Name; internal int Percent; internal long AlertMb; internal bool Keep;
        internal RateJob Job; internal int Covered, Total; internal string Problem; internal bool Above; internal readonly HashSet<(int, long)> Refused = new();
        internal string Line => string.Join("|", Percent, AlertMb, Path);
        internal static Rule Parse(string line)
        {
            var p = line.Split(new[] { '|' }, 3);
            return p.Length == 3 && int.TryParse(p[0], out int c) && long.TryParse(p[1], out long m) && p[2].Length > 3 && (c == 0 || c is >= 5 and <= 95) && m is >= 0 and < 1 << 24 && p[2].IndexOfAny(System.IO.Path.GetInvalidPathChars()) < 0
                ? new Rule { Percent = c, AlertMb = m, Path = p[2], Name = System.IO.Path.GetFileNameWithoutExtension(p[2]), Keep = true } : null;
        }
    }

    internal sealed class Reading
    {
        internal double At, Cpu = double.NaN, Mhz = double.NaN, CpuWatts = double.NaN, Zone = double.NaN, Memory = double.NaN; internal string ZoneName;
        internal long MemoryUsed, MemoryTotal, CommitUsed, CommitTotal; internal BatteryState Battery; internal int Processes;
    }

    internal sealed class Engine : IDisposable
    {
        [StructLayout(LayoutKind.Sequential)] struct Mem { internal uint Size, Percent; internal ulong Physical, Free, Page, FreePage, Virtual, FreeVirtual, Extended; }
        [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
        [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx(ref Mem m);

        internal static readonly string CpuName; internal static readonly int BaseMhz;
        static Engine()
        {
            using var k = Registry.LocalMachine.OpenSubKey(@"HARDWARE\DESCRIPTION\System\CentralProcessor\0");
            CpuName = System.Text.RegularExpressions.Regex.Replace(k?.GetValue("ProcessorNameString") as string ?? "Unknown processor", @"\s+", " ").Trim(); BaseMhz = k?.GetValue("~MHz") as int? ?? 0;
        }

        internal readonly Settings Settings = new(); internal readonly Gpus Gpus; internal readonly AppTable Table = new(); internal readonly Guard Guard = new(); internal readonly GpuLimit GpuLimit = new();
        internal readonly History Cpu = new(), Memory = new(), Gpu = new(), Temperature = new(), Power = new(); internal readonly List<Rule> Rules = new();
        internal Reading Now { get; private set; } = new(); internal Profile Profile { get; private set; } = Profile.All[0]; internal bool Custom { get; private set; }
        internal readonly Counters Counters = new(("speed", @"\Processor Information(_Total)\% Processor Performance"), ("engines", @"\GPU Engine(*)\Utilization Percentage"),
            ("dedicated", @"\GPU Adapter Memory(*)\Dedicated Usage"), ("shared", @"\GPU Adapter Memory(*)\Shared Usage"), ("own", @"\GPU Process Memory(*)\Dedicated Usage"),
            ("zone", @"\Thermal Zone Information(*)\High Precision Temperature"), ("meter", @"\Energy Meter(*)\Power"));

        /// On the worker thread, after every reading.
        internal event Action Updated;
        /// A message for the person, and whether it is a problem.
        internal event Action<string, string, bool> Told;
        internal double ZoneLow = double.NaN, ZoneHigh = double.NaN;

        readonly object gate = new(); readonly Timer timer; readonly Stopwatch clock = Stopwatch.StartNew(); long lastIdle, lastAll; int ticks; bool visible = true, closed; long batteryAt = -100000;
        internal readonly string StartNote;

        internal Engine(INv nv = null)
        {
            Gpus = new Gpus(nv ?? Nvml.Open());
            // Values an earlier run could not put back, for example after a power cut.
            try { if (PowerPlan.Changed) StartNote = PowerPlan.Restore() ? "The last run ended early. Your Windows power settings are back to normal." : "Some Windows power settings from the last run could not be put back yet."; }
            catch (Exception e) when (e is IOException or TimeoutException or UnauthorizedAccessException or Win32Exception) { StartNote = "Could not check the power settings of the last run. " + e.Message; }
            foreach (string l in Settings.Rules) if (Rule.Parse(l) is { } r) Rules.Add(r);
            timer = new Timer(_ => Tick(), null, Timeout.Infinite, Timeout.Infinite);
        }
        internal void Start() { Schedule(1); if (Settings.Is("profile.keep") && Profile.Find(Settings["profile"]) is { } p && p != Profile.All[0] && SetProfile(p) is { } bad) Tell(p.Name, "Could not switch this profile on. " + bad, true); }

        // Once a second while somebody is looking. Every three seconds in the tray; every second again while a limit or an alert needs it.
        int Interval => visible || Rules.Any(r => r.Percent > 0) ? 1000 : 3000;
        internal bool Visible { get => visible; set { if (visible == value) return; visible = value; if (value) Schedule(1); } }
        void Schedule(int ms) { try { timer.Change(ms, Timeout.Infinite); } catch (ObjectDisposedException) { } }

        void Tick()
        {
            bool ran = false;
            try { if (Monitor.TryEnter(gate, 0)) try { if (closed) return; ran = true; Sample(); } finally { Monitor.Exit(gate); } }
            catch (Exception e) when (e is Win32Exception or IOException or InvalidOperationException or COMException) { Tell("PerfLimiter", "A reading failed. " + e.Message, true); }
            if (ran) Updated?.Invoke();
            if (!closed) Schedule(Interval);
        }
        internal void Sample()
        {
            lock (gate)
            {
                var r = new Reading { At = clock.Elapsed.TotalSeconds };
                if (GetSystemTimes(out long idle, out long k, out long u))
                {
                    long all = k + u - lastAll; if (lastAll > 0 && all > 0) r.Cpu = Math.Min(100, Math.Max(0, 100.0 * (all - (idle - lastIdle)) / all));
                    lastAll = k + u; lastIdle = idle;
                }
                var m = new Mem { Size = (uint)Marshal.SizeOf(typeof(Mem)) };
                if (GlobalMemoryStatusEx(ref m) && m.Physical > 0)
                { r.MemoryTotal = (long)m.Physical; r.MemoryUsed = (long)(m.Physical - m.Free); r.Memory = 100.0 * r.MemoryUsed / r.MemoryTotal; r.CommitTotal = (long)m.Page; r.CommitUsed = (long)(m.Page - m.FreePage); }
                Dictionary<int, double> busy = null; Dictionary<int, long> own = null; Dictionary<string, double> load = null; List<KeyValuePair<string, double>> dedicated = null, shared = null;
                if (Counters.Collect())
                {
                    if (Counters.Read("speed") is { Count: > 0 } s && BaseMhz > 0 && s[0].Value > 0) r.Mhz = BaseMhz * s[0].Value / 100;
                    if (Counters.Read("engines") is { } e) (load, busy) = PerfLimiter.Gpus.Busy(e);
                    dedicated = Counters.Read("dedicated"); shared = Counters.Read("shared");
                    if (Counters.Read("own") is { } o) { own = new(); foreach (var v in o) if (PerfLimiter.Gpus.Split(v.Key, out int pid, out _, out _) && pid > 0) own[pid] = (own.TryGetValue(pid, out long x) ? x : 0) + (long)v.Value; }
                    if (Counters.Read("zone") is { } z)
                        foreach (var v in z) { double c = v.Value / 10 - 273.15; if (c is > 5 and < 125 && v.Key != "_Total" && !(c <= r.Zone)) { r.Zone = c; r.ZoneName = v.Key.TrimStart('\\'); } }
                    if (Counters.Read("meter") is { } w)
                    { double mw = 0; foreach (var v in w) if (v.Key.IndexOf("Package", StringComparison.OrdinalIgnoreCase) >= 0 && v.Key.EndsWith("_PKG", StringComparison.OrdinalIgnoreCase)) mw += v.Value; if (mw is > 0 and < 2e6) r.CpuWatts = mw / 1000; }
                }
                if (!double.IsNaN(r.Zone)) { ZoneLow = double.IsNaN(ZoneLow) ? r.Zone : Math.Min(ZoneLow, r.Zone); ZoneHigh = double.IsNaN(ZoneHigh) ? r.Zone : Math.Max(ZoneHigh, r.Zone); }
                Gpus.Update(load, dedicated, shared, visible);
                // Asking a battery wakes its controller: every five seconds is enough.
                if (clock.ElapsedMilliseconds - batteryAt >= 5000 || Now.Battery == null && ticks < 2) { batteryAt = clock.ElapsedMilliseconds; r.Battery = Battery.Read(); } else r.Battery = Now.Battery;
                Table.Update(busy, own); r.Processes = Table.Apps.Sum(a => a.Parts.Count);
                Cpu.Add(r.At, r.Cpu); Memory.Add(r.At, r.Memory); Gpu.Add(r.At, Gpus.All.Count == 0 ? double.NaN : Gpus.All.Max(g => double.IsNaN(g.Load) ? -1 : g.Load) is >= 0 and var top ? top : double.NaN);
                Temperature.Add(r.At, Gpus.All.Select(g => g.Temperature).Where(t => !double.IsNaN(t)).DefaultIfEmpty(r.Zone).Max()); Power.Add(r.At, r.CpuWatts);
                Now = r; ticks++;
                Keep();
            }
        }

        // ---- limits for single apps
        internal Rule RuleFor(string path) { lock (gate) return Rules.Find(r => string.Equals(r.Path, path, StringComparison.OrdinalIgnoreCase)); }
        internal Rule[] ActiveRules() { lock (gate) return Rules.Where(r => r.Percent > 0 && r.Covered > 0).ToArray(); }

        /// Null when done, otherwise the reason. 0 percent releases.
        internal string Limit(string path, int percent)
        {
            lock (gate)
            {
                var app = Table.Find(path); var r = Find(path, app?.Name);
                try
                {
                    if (percent == 0) { Release(r); Tidy(); return null; }
                    if (percent is < 5 or > 95) throw new ArgumentOutOfRangeException(nameof(percent));
                    if (app == null) throw new InvalidOperationException("The app isn’t running.");
                    if (app.Blocked != null) throw new InvalidOperationException(app.Blocked);
                    int old = r.Percent; r.Percent = percent; r.Refused.Clear();
                    try { Cover(r, app); if (r.Covered == 0) throw new InvalidOperationException(r.Problem ?? "Windows didn’t accept a limit for this app."); }
                    catch { r.Percent = old; if (old == 0) Release(r); else try { r.Job.Set(old); } catch (Win32Exception) { Release(r); } throw; }
                    Tidy(); return null;
                }
                catch (Exception e) when (e is Win32Exception or InvalidOperationException) { Tidy(); return e.Message; }
            }
        }
        internal void Alert(string path, long mb) { lock (gate) { var r = Find(path, Table.Find(path)?.Name); r.AlertMb = mb; r.Above = false; Tidy(); } }
        internal void KeepRule(string path, bool on) { lock (gate) { Find(path, Table.Find(path)?.Name).Keep = on; Tidy(); } }
        Rule Find(string path, string name)
        {
            var r = Rules.Find(x => string.Equals(x.Path, path, StringComparison.OrdinalIgnoreCase));
            if (r == null) Rules.Add(r = new Rule { Path = path }); if (name != null) r.Name = name; return r;
        }
        void Release(Rule r)
        {
            r.Job?.Set(0); r.Percent = 0; r.Covered = r.Total = 0; r.Problem = null;      // the job itself stays: Windows keeps an app in it until the app ends
        }
        void Tidy()
        {
            foreach (var r in Rules.Where(r => r.Percent == 0 && r.AlertMb == 0 && (r.Job == null || Table.Find(r.Path) == null)).ToList()) { r.Job?.Dispose(); Rules.Remove(r); }
            Settings.Rules = Rules.Where(r => r.Keep && (r.Percent > 0 || r.AlertMb > 0)).Select(r => r.Line).ToList(); Settings.Save();
            if (!NeedsGuard) Guard.End();
        }
        bool NeedsGuard => PowerPlan.Changed || Rules.Any(r => r.Percent > 0 && r.Job != null);

        // Puts every process of the app under one limit. Processes the app starts later join by themselves; ones started another way are picked up here.
        void Cover(Rule r, App app)
        {
            if (r.Job == null) { var j = new RateJob(); try { Guard.Protect(j.Name); } catch { j.Dispose(); throw; } r.Job = j; } else Guard.Protect(r.Job.Name);
            if (r.Job.Read() != r.Percent) r.Job.Set(r.Percent);
            int covered = 0; string problem = null;
            foreach (var p in app.Parts)
            {
                if (r.Refused.Contains(p.Key)) { problem ??= r.Problem; continue; }
                try
                {
                    using var h = Processes.OpenForLimit(p); IntPtr raw = h.DangerousGetHandle();
                    if (!r.Job.Contains(raw)) r.Job.Attach(raw);
                    covered++;
                }
                catch (Win32Exception e) { r.Refused.Add(p.Key); problem = e.NativeErrorCode == 5 ? "Windows doesn’t allow it for this app: it is protected or has limits of its own." : e.Message; }
                catch (InvalidOperationException e) { r.Refused.Add(p.Key); problem = e.Message; }
            }
            r.Covered = covered; r.Total = app.Parts.Count; r.Problem = covered < app.Parts.Count ? problem : null;
        }

        void Keep()
        {
            foreach (var r in Rules.ToList())
            {
                var app = Table.Find(r.Path);
                if (app == null)
                {
                    if (r.Job != null) { r.Job.Dispose(); r.Job = null; r.Covered = r.Total = 0; r.Refused.Clear(); if (!r.Keep) { Tell(r.Name, "The app was closed, so its limit ended.", false); r.Percent = 0; Tidy(); } }
                    r.Above = false; continue;
                }
                r.Name = app.Name;
                if (r.Percent > 0)
                    try { Cover(r, app); }
                    catch (Exception e) when (e is Win32Exception or InvalidOperationException) { r.Problem = e.Message; Release(r); Tell(r.Name, "The CPU limit was taken off. " + e.Message, true); Tidy(); }
                bool above = r.AlertMb > 0 && app.Memory >> 20 >= r.AlertMb;
                if (above && !r.Above) Tell(r.Name, $"Uses {app.Memory / 1073741824.0:0.0} GB of memory, more than your {r.AlertMb / 1024.0:0.#} GB alert.", false);
                r.Above = above && app.Memory >> 20 >= r.AlertMb || r.Above && app.Memory >> 20 >= r.AlertMb * 9 / 10;       // a little lower before it can warn again
            }
            if (ticks % 5 != 0 || Profile == Profile.All[0] && !Custom) return;
            try
            {
                if (PowerPlan.ChangedScheme() is { } s && s != PowerPlan.Active()) { Back(); Tell("Power plan", "You switched the Windows power plan, so PerfLimiter went back to Balanced.", false); }
                else if (PowerPlan.Changed && !PowerPlan.Holds()) { Back(); Tell("Power plan", "Another program changed the processor settings. That choice stays, and PerfLimiter went back to Balanced.", false); }
                else if (PowerPlan.Changed && !Guard.Alive) Guard.Protect();
            }
            catch (Exception e) when (e is Win32Exception or InvalidOperationException or TimeoutException or IOException) { Tell("Power plan", e.Message, true); }
        }
        void Back() { PowerPlan.Restore(); Awake.Set(false); Profile = Profile.All[0]; Custom = false; if (!NeedsGuard) Guard.End(); }

        // ---- profiles and the limit for the whole processor
        internal string SetProfile(Profile p) => Change(p, false);
        /// A maximum for the whole processor in percent of its base speed; boost off is optional.
        internal string SetCpu(int max, bool boostOff) =>
            max >= 100 && !boostOff ? Change(Profile.All[0], false) : Change(new Profile { Id = "custom", Name = "Custom", Glyph = "\uE9E9", CpuMax = Math.Max(20, Math.Min(100, max)), Boost = boostOff ? 0 : null }, true);
        string Change(Profile p, bool custom)
        {
            lock (gate)
            {
                try
                {
                    var wants = p.Wants();
                    if (wants.Count > 0) { Guard.Protect(); PowerPlan.Set(wants); }
                    else if (!PowerPlan.Restore()) return "Windows refused to take some values back. PerfLimiter tries again at the next start.";
                    Awake.Set(p.Awake); Profile = p; Custom = custom; Settings["profile"] = custom ? "" : p.Id;
                    if (!NeedsGuard) Guard.End();
                    return null;
                }
                catch (Exception e) when (e is Win32Exception or InvalidOperationException or TimeoutException or IOException or UnauthorizedAccessException) { if (!NeedsGuard) Guard.End(); return e.Message; }
            }
        }

        internal bool Changed { get { lock (gate) return Profile != Profile.All[0] || GpuLimit.On || Rules.Any(r => r.Percent > 0 && r.Covered > 0); } }
        /// Everything back to normal. Null when done, otherwise what is left.
        internal string ReleaseAll(bool forget = true)
        {
            lock (gate)
            {
                var bad = new List<string>();
                foreach (var r in Rules) try { int p = r.Percent; Release(r); if (!forget && r.Keep) r.Percent = p; } catch (Win32Exception e) { bad.Add(r.Name + ": " + e.Message); }
                try { if (!PowerPlan.Restore()) bad.Add("Some power settings are still changed."); } catch (Exception e) when (e is TimeoutException or IOException or Win32Exception) { bad.Add(e.Message); }
                Awake.Set(false); Profile = Profile.All[0]; Custom = false;
                if (GpuLimit.Release() is { } g) bad.Add("GPU: " + g);
                if (forget) { Settings["profile"] = ""; Tidy(); }
                if (bad.Count == 0) Guard.End();
                return bad.Count == 0 ? null : string.Join(" ", bad);
            }
        }
        void Tell(string title, string text, bool problem) => Told?.Invoke(title, text, problem);
        public void Dispose()
        {
            lock (gate)
            {
                if (closed) return; closed = true; timer.Dispose();
                ReleaseAll(false);       // rules marked "every time" stay in the settings file
                Guard.Dispose(); GpuLimit.Dispose(); Counters.Dispose(); Gpus.Dispose();
                foreach (var r in Rules) r.Job?.Dispose();
            }
        }

        // ---- does it work here? A short load on every core, with the setting and without it.
        internal sealed class Effect
        {
            internal readonly List<(double Speed, double Mhz)> With = new(), Without = new();
            internal double MhzWith => With.Average(x => x.Mhz); internal double MhzWithout => Without.Average(x => x.Mhz);
            internal double Change => 100 * (1 - With.Average(x => x.Speed) / Without.Average(x => x.Speed));
            /// Only a difference well above the difference between equal runs counts, and only if the processor really ran at another speed.
            internal bool Clear
            {
                get
                {
                    double Spread(List<(double Speed, double Mhz)> l) => 100 * (l.Max(x => x.Speed) / l.Min(x => x.Speed) - 1);
                    return Math.Abs(Change) >= 5 && Math.Abs(Change) > 2 * Math.Max(Spread(With), Spread(Without)) && !(Math.Abs(MhzWith / MhzWithout - 1) < .02);
                }
            }
        }
        internal Effect TryOut(int ms = 1200)
        {
            lock (gate)
            {
                var wants = Profile.Wants(); if (wants.Count == 0) return null;
                var e = new Effect();
                try
                {
                    for (int i = 0; i < 2; i++)
                    {
                        if (i > 0) { PowerPlan.Set(wants); Thread.Sleep(300); }
                        e.With.Add(Load(ms)); PowerPlan.Restore(); Thread.Sleep(300); e.Without.Add(Load(ms));
                    }
                }
                finally { Guard.Protect(); PowerPlan.Set(wants); }
                return e;
            }
        }
        static (double Speed, double Mhz) Load(int ms)
        {
            using var c = new Counters(("speed", @"\Processor Information(_Total)\% Processor Performance"));
            long total = 0; var go = new ManualResetEventSlim(); var w = new Stopwatch(); bool stop = false;
            var all = Enumerable.Range(0, Environment.ProcessorCount).Select(_ => { var t = new Thread(() => { go.Wait(); long n = 0; double x = 1.1; while (!Volatile.Read(ref stop)) { for (int i = 0; i < 2000; i++) x = x * 1.0000001 + 1e-9; n++; } GC.KeepAlive(x); Interlocked.Add(ref total, n); }) { IsBackground = true, Priority = ThreadPriority.BelowNormal }; t.Start(); return t; }).ToList();
            go.Set(); Thread.Sleep(250); c.Collect(); w.Start(); Thread.Sleep(ms); c.Collect(); double mhz = c.Read("speed") is { Count: > 0 } s ? BaseMhz * s[0].Value / 100 : double.NaN;
            Volatile.Write(ref stop, true); foreach (var t in all) t.Join(); w.Stop();
            return (total / (w.Elapsed.TotalSeconds + .25), mhz);
        }
    }
}
