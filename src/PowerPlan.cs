// The processor part of the active Windows power plan, through the documented power functions.
//
// These settings stay in Windows until somebody changes them, also after a crash or a power cut. So the
// original values are written to disk before the first change, and three things can put them back: the app,
// the recovery process, and the next start (Windows runs "--restore" once at the next sign-in).
// A value that somebody else changed in the meantime is left alone: the newest choice wins.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using Microsoft.Win32;

namespace PerfLimiter
{
    internal struct Want { internal Guid Setting; internal int Value; internal bool PluggedInOnly; }

    internal sealed class PowerPlan
    {
        internal static readonly Guid
            Processor = new("54533251-82be-4824-96c1-47b60b740d00"),
            MaxState = new("bc5038f7-23e0-4960-96da-33abaf5935ec"), MaxState1 = new("bc5038f7-23e0-4960-96da-33abaf5935ed"),
            MinState = new("893dee8e-2bef-41e0-89c6-b55d0929964c"), MinState1 = new("893dee8e-2bef-41e0-89c6-b55d0929964d"),
            Boost = new("be337238-0d82-4146-a960-4f3749d470c7"),
            Preference = new("36687f9e-e3a5-4dbf-b1dc-15eb381c6863"), Preference1 = new("36687f9e-e3a5-4dbf-b1dc-15eb381c6864");
        internal static string NameOf(Guid s) => s == MaxState ? "Maximum processor state" : s == MaxState1 ? "Maximum processor state (performance cores)"
            : s == MinState ? "Minimum processor state" : s == MinState1 ? "Minimum processor state (performance cores)" : s == Boost ? "Processor boost mode"
            : s == Preference ? "Energy performance preference" : s == Preference1 ? "Energy performance preference (performance cores)" : s.ToString();

        [DllImport("powrprof.dll")] static extern uint PowerGetActiveScheme(IntPtr root, out IntPtr scheme);
        [DllImport("powrprof.dll")] static extern uint PowerSetActiveScheme(IntPtr root, ref Guid scheme);
        [DllImport("powrprof.dll")] static extern uint PowerReadACValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, out uint value);
        [DllImport("powrprof.dll")] static extern uint PowerReadDCValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, out uint value);
        [DllImport("powrprof.dll")] static extern uint PowerWriteACValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, uint value);
        [DllImport("powrprof.dll")] static extern uint PowerWriteDCValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, uint value);
        [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr p);

        const string Journal = "restore.txt", OnceKey = @"Software\Microsoft\Windows\CurrentVersion\RunOnce", OnceName = "PerfLimiter.Restore";

        sealed class Entry
        {
            internal Guid Scheme, Setting; internal bool Ac; internal uint Original, Applied, Prior;
            public override string ToString() => string.Join("|", Scheme, Setting, Ac ? "ac" : "dc", Original, Applied, Prior);
            internal static Entry Parse(string line)
            {
                var p = line.Split('|');
                return p.Length == 6 && Guid.TryParse(p[0], out var s) && Guid.TryParse(p[1], out var t) && uint.TryParse(p[3], out var o) && uint.TryParse(p[4], out var a) && uint.TryParse(p[5], out var b)
                    ? new Entry { Scheme = s, Setting = t, Ac = p[2] == "ac", Original = o, Applied = a, Prior = b } : null;
            }
        }

        internal static Guid Active()
        {
            uint e = PowerGetActiveScheme(IntPtr.Zero, out IntPtr p);
            if (e != 0) throw new Win32Exception((int)e);
            try { return (Guid)Marshal.PtrToStructure(p, typeof(Guid)); } finally { LocalFree(p); }
        }
        internal static int? Read(Guid scheme, Guid setting, bool ac)
        {
            Guid sub = Processor;
            uint e = ac ? PowerReadACValueIndex(IntPtr.Zero, ref scheme, ref sub, ref setting, out uint v) : PowerReadDCValueIndex(IntPtr.Zero, ref scheme, ref sub, ref setting, out v);
            return e == 0 ? (int)v : null;
        }
        static uint Write(Guid scheme, Guid setting, bool ac, uint v)
        {
            Guid sub = Processor;
            return ac ? PowerWriteACValueIndex(IntPtr.Zero, ref scheme, ref sub, ref setting, v) : PowerWriteDCValueIndex(IntPtr.Zero, ref scheme, ref sub, ref setting, v);
        }

        static List<Entry> Load() => Data.Read(Journal).Select(Entry.Parse).Where(e => e != null).ToList();
        static void Store(List<Entry> all)
        {
            if (all.Count > 0) { Data.Write(Journal, all.Select(e => e.ToString())); Once(true); }
            else { Data.Delete(Journal); Once(false); }
        }
        static void Once(bool on)
        {
            using var k = Registry.CurrentUser.CreateSubKey(OnceKey);
            if (k == null) return;
            if (!on) { k.DeleteValue(OnceName, false); return; }
            using var me = Process.GetCurrentProcess();
            k.SetValue(OnceName, "\"" + me.MainModule.FileName + "\" --restore");
        }
        static T Locked<T>(Func<T> work)
        {
            using var m = new Mutex(false, @"Local\PerfLimiter.PowerPlan");
            bool mine = false;
            try
            {
                try { mine = m.WaitOne(8000); } catch (AbandonedMutexException) { mine = true; }
                if (!mine) throw new TimeoutException("Another PerfLimiter process is changing the power plan.");
                return work();
            }
            finally { if (mine) m.ReleaseMutex(); }
        }

        internal static bool Changed => Data.Exists(Journal);
        /// The plan these changes belong to, or null without changes.
        internal static Guid? ChangedScheme() { var j = Load(); return j.Count == 0 ? null : j[0].Scheme; }

        /// Makes exactly these changes and takes back earlier ones that are no longer wanted. Everything is undone if Windows refuses a part.
        internal static void Set(IReadOnlyCollection<Want> wants) => Locked(() =>
        {
            Guid scheme = Active();
            var all = Load();
            var target = new Dictionary<(Guid, bool), uint>();
            foreach (var w in wants)
                foreach (bool ac in w.PluggedInOnly ? new[] { true } : new[] { true, false })
                    if (Read(scheme, w.Setting, ac) != null) target[(w.Setting, ac)] = (uint)w.Value;     // an absent setting means this PC has no such cores
            // A minimum above the new maximum would undo it.
            foreach (var (max, min) in new[] { (MaxState, MinState), (MaxState1, MinState1) })
                foreach (bool ac in new[] { true, false })
                    if (target.TryGetValue((max, ac), out uint m) && Original(all, scheme, min, ac) is int now && now > m) target[(min, ac)] = m;
            if (target.Count == 0 && wants.Count > 0) throw new InvalidOperationException("This Windows power plan has no such processor setting.");

            Undo(all, e => e.Scheme != scheme || !target.ContainsKey((e.Setting, e.Ac)));
            foreach (var t in target)
            {
                var e = all.Find(x => x.Scheme == scheme && x.Setting == t.Key.Item1 && x.Ac == t.Key.Item2);
                if (e == null) all.Add(e = new Entry { Scheme = scheme, Setting = t.Key.Item1, Ac = t.Key.Item2, Original = (uint)Read(scheme, t.Key.Item1, t.Key.Item2).Value, Applied = t.Value, Prior = t.Value });
                else { e.Prior = e.Applied; e.Applied = t.Value; }
            }
            Store(all);
            string refused = null;
            foreach (var e in all)
            {
                uint r = Write(e.Scheme, e.Setting, e.Ac, e.Applied);
                if (r != 0) { refused = NameOf(e.Setting) + ": " + new Win32Exception((int)r).Message; break; }
                if (Read(e.Scheme, e.Setting, e.Ac) != (int)e.Applied) { refused = NameOf(e.Setting) + ": Windows kept another value."; break; }
            }
            if (all.Count > 0 && refused == null) { uint r = PowerSetActiveScheme(IntPtr.Zero, ref scheme); if (r != 0) refused = new Win32Exception((int)r).Message; }
            if (refused != null) { Undo(all, _ => true); Store(all); throw new InvalidOperationException(refused); }
            return 0;
        });

        static int? Original(List<Entry> all, Guid scheme, Guid setting, bool ac) =>
            all.Find(x => x.Scheme == scheme && x.Setting == setting && x.Ac == ac) is { } e ? (int)e.Original : Read(scheme, setting, ac);

        static void Undo(List<Entry> all, Predicate<Entry> which)
        {
            var schemes = new HashSet<Guid>();
            foreach (var e in all.FindAll(which))
            {
                int? now = Read(e.Scheme, e.Setting, e.Ac);
                bool ours = now == (int)e.Applied || now == (int)e.Prior;
                if (now == null || !ours || now == (int)e.Original) { all.Remove(e); schemes.Add(e.Scheme); continue; }       // plan deleted, changed by somebody else, or already right
                if (Write(e.Scheme, e.Setting, e.Ac, e.Original) == 0 && Read(e.Scheme, e.Setting, e.Ac) == (int)e.Original) { all.Remove(e); schemes.Add(e.Scheme); }
            }
            // Windows only takes over changed values when the plan is activated again. Never switch to another plan here.
            Guid active = Active();
            if (schemes.Contains(active)) PowerSetActiveScheme(IntPtr.Zero, ref active);
        }

        /// Puts every original value back. False: Windows refused some, and they stay on record for the next try.
        internal static bool Restore() => !Changed || Locked(() => { var all = Load(); Undo(all, _ => true); Store(all); return all.Count == 0; });

        /// True while Windows still has the values that were set.
        internal static bool Holds() => Load().All(e => Read(e.Scheme, e.Setting, e.Ac) == (int)e.Applied);
    }

    // Keeps the PC awake while the app runs with this on. Windows forgets it by itself when the process ends.
    internal static class Awake
    {
        [DllImport("kernel32.dll")] static extern uint SetThreadExecutionState(uint flags);
        static Thread holder; static ManualResetEvent stop;
        internal static bool On => holder != null;
        internal static void Set(bool on)
        {
            if (on == On) return;
            if (!on) { stop.Set(); holder.Join(2000); holder = null; stop.Dispose(); return; }
            var s = stop = new ManualResetEvent(false);
            holder = new Thread(() => { SetThreadExecutionState(0x80000001); s.WaitOne(); SetThreadExecutionState(0x80000000); }) { IsBackground = true, Name = "Keep awake" };
            holder.Start();
        }
    }
}
