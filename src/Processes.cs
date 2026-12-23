// All processes with one call to Windows, grouped into apps by their program file.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace PerfLimiter
{
    // A process number can be used again. Together with the start time it names one process.
    internal struct Proc
    {
        internal int Id, Parent, Session; internal long Born, Cpu, Memory; internal string Image;
        internal (int, long) Key => (Id, Born);
    }

    internal static class Processes
    {
        [DllImport("ntdll.dll")] static extern uint NtQuerySystemInformation(int kind, IntPtr buffer, int size, out int needed);
        [DllImport("kernel32.dll", SetLastError = true)] static extern SafeFileHandle OpenProcess(uint rights, bool inherit, int id);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool IsProcessCritical(SafeFileHandle h, out bool critical);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetProcessTimes(SafeFileHandle h, out long start, out long end, out long kernel, out long user);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool QueryFullProcessImageName(SafeFileHandle h, int flags, StringBuilder name, ref int size);
        [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(SafeFileHandle h, uint access, out SafeFileHandle token);
        [DllImport("advapi32.dll", SetLastError = true)] static extern bool GetTokenInformation(SafeFileHandle token, int kind, out int value, int size, out int needed);
        delegate bool EachWindow(IntPtr h, IntPtr data);
        [DllImport("user32.dll")] static extern bool EnumWindows(EachWindow f, IntPtr data);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
        [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr h);
        [DllImport("user32.dll")] static extern int GetWindowThreadProcessId(IntPtr h, out int id);

        internal static readonly int OwnId, OwnSession;
        internal static readonly string OwnPath;
        static Processes() { using var me = Process.GetCurrentProcess(); OwnId = me.Id; OwnSession = me.SessionId; OwnPath = me.MainModule.FileName; }

        // Parts of Windows and its desktop. Slowing them slows everything.
        static readonly HashSet<string> Shell = new(StringComparer.OrdinalIgnoreCase) { "explorer", "dwm", "winlogon", "csrss", "sihost", "taskmgr", "searchhost", "searchapp",
            "startmenuexperiencehost", "shellexperiencehost", "applicationframehost", "runtimebroker", "systemsettings", "lockapp", "securityhealthsystray", "fontdrvhost",
            "textinputhost", "taskhostw", "conhost", "ctfmon", "consent", "logonui", "audiodg", "smartscreen", "userinit", "dllhost", "rdpclip", "svchost" };
        internal static bool IsShell(string file) => Shell.Contains(Path.GetFileNameWithoutExtension(file));

        static IntPtr buffer; static int room = 1 << 19;
        internal static List<Proc> Read()
        {
            lock (Shell)
            {
                for (int i = 0; i < 6; i++)
                {
                    if (buffer == IntPtr.Zero) buffer = Marshal.AllocHGlobal(room);
                    uint status = NtQuerySystemInformation(5, buffer, room, out int needed);
                    if (status == 0) break;
                    Marshal.FreeHGlobal(buffer); buffer = IntPtr.Zero;
                    if (status != 0xC0000004 || i == 5) return new List<Proc>();
                    room = Math.Max(room * 2, needed + (1 << 16));
                }
                var list = new List<Proc>(256);
                for (IntPtr p = buffer; ;)
                {
                    // SYSTEM_PROCESS_INFORMATION, 64-bit
                    int length = Marshal.ReadInt16(p, 56) & 0xffff; IntPtr text = Marshal.ReadIntPtr(p, 64);
                    list.Add(new Proc
                    {
                        Memory = Marshal.ReadInt64(p, 8), Born = Marshal.ReadInt64(p, 32), Cpu = Marshal.ReadInt64(p, 40) + Marshal.ReadInt64(p, 48),
                        Image = text == IntPtr.Zero ? "" : Marshal.PtrToStringUni(text, length / 2),
                        Id = (int)Marshal.ReadInt64(p, 80), Parent = (int)Marshal.ReadInt64(p, 88), Session = Marshal.ReadInt32(p, 100)
                    });
                    int next = Marshal.ReadInt32(p); if (next == 0) return list;
                    p = IntPtr.Add(p, next);
                }
            }
        }

        internal static string PathOf(int id)
        {
            using var h = OpenProcess(0x1000, false, id);
            if (h.IsInvalid) return null;
            var b = new StringBuilder(1024); int n = b.Capacity;
            return QueryFullProcessImageName(h, 0, b, ref n) ? b.ToString() : null;
        }
        internal static HashSet<int> WithWindow()
        {
            var ids = new HashSet<int>();
            EnumWindows((h, _) => { if (IsWindowVisible(h) && GetWindowTextLength(h) > 0) { GetWindowThreadProcessId(h, out int id); ids.Add(id); } return true; }, IntPtr.Zero);
            return ids;
        }

#if TESTS
        // Build machines run everything elevated. Only the tests may limit an elevated process, and only their own workers in this folder.
        internal static string Workers;
#endif
        /// A handle with the rights a CPU limit needs, after checking that this is still the same process and may be limited.
        internal static SafeFileHandle OpenForLimit(Proc p)
        {
            var h = OpenProcess(0x1000 | 0x100 | 1, false, p.Id);      // query, set quota and terminate; Windows wants the last two for a job
            try
            {
                if (h.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
                if (!GetProcessTimes(h, out long born, out _, out _, out _) || born != p.Born) throw new InvalidOperationException("The app has changed.");
                if (p.Id == OwnId || !IsProcessCritical(h, out bool critical) || critical || !OpenProcessToken(h, 8, out var token)) throw new InvalidOperationException("Windows protects this app.");
                using (token)
                using (var owner = new WindowsIdentity(token.DangerousGetHandle()))
                using (var me = WindowsIdentity.GetCurrent())
                {
                    if (owner.User != me.User) throw new InvalidOperationException("This app belongs to another account.");
                    bool elevated = !GetTokenInformation(token, 20, out int e, 4, out _) || e != 0;
#if TESTS
                    if (Workers != null && PathOf(p.Id) is { } w && w.StartsWith(Workers, StringComparison.OrdinalIgnoreCase)) elevated = false;
#endif
                    if (elevated) throw new InvalidOperationException("This app runs as administrator.");
                }
                return h;
            }
            catch { h.Dispose(); throw; }
        }
    }

    internal sealed class App
    {
        internal string Path, Name; internal readonly List<Proc> Parts = new();
        internal double Cpu = double.NaN, Gpu = double.NaN; internal long Memory, GpuMemory; internal bool Window;
        internal string Blocked;           // why it can't be limited, or null
    }

    internal sealed class AppTable
    {
        readonly Dictionary<(int, long), string> paths = new();
        readonly Dictionary<string, string> names = new(StringComparer.OrdinalIgnoreCase);
        Dictionary<(int, long), long> before = new(); long stamp;
        internal List<App> Apps { get; private set; } = new();
        internal App Find(string path) => Apps.Find(a => string.Equals(a.Path, path, StringComparison.OrdinalIgnoreCase));

        internal void Update(Dictionary<int, double> gpu, Dictionary<int, long> gpuMemory)
        {
            long now = Stopwatch.GetTimestamp(); double seconds = stamp == 0 ? 0 : (now - stamp) / (double)Stopwatch.Frequency; stamp = now;
            var all = Processes.Read(); var windows = Processes.WithWindow();
            var apps = new Dictionary<string, App>(StringComparer.OrdinalIgnoreCase); var times = new Dictionary<(int, long), long>(all.Count);
            foreach (var p in all)
            {
                if (p.Session != Processes.OwnSession || p.Id <= 4) continue;
                times[p.Key] = p.Cpu;
                if (!paths.TryGetValue(p.Key, out string path)) paths[p.Key] = path = Processes.PathOf(p.Id);
                string key = path ?? p.Image;
                if (!apps.TryGetValue(key, out var a))
                    apps[key] = a = new App { Path = key, Name = NameOf(key), Blocked = path == null ? "Windows protects this app." : Processes.IsShell(path) || InWindows(path) ? "Part of Windows. Slowing it can slow everything." :
                        string.Equals(path, Processes.OwnPath, StringComparison.OrdinalIgnoreCase) ? "This is PerfLimiter itself." : null };
                a.Parts.Add(p); a.Memory += p.Memory; a.Window |= windows.Contains(p.Id);
                if (seconds > 0)
                {
                    if (double.IsNaN(a.Cpu)) a.Cpu = 0;
                    // A process that has just started used all of its time since the last look.
                    long old = before.TryGetValue(p.Key, out long t) ? t : 0;
                    a.Cpu += Math.Max(0, p.Cpu - old) / 1e7 / seconds / Environment.ProcessorCount * 100;
                }
                if (gpu != null) { if (double.IsNaN(a.Gpu)) a.Gpu = 0; if (gpu.TryGetValue(p.Id, out double g)) a.Gpu = Math.Min(100, a.Gpu + g); }
                if (gpuMemory != null && gpuMemory.TryGetValue(p.Id, out long m)) a.GpuMemory += m;
            }
            foreach (var a in apps.Values) if (a.Cpu > 100) a.Cpu = 100;
            before = times;
            foreach (var gone in paths.Keys.Where(k => !times.ContainsKey(k)).ToList()) paths.Remove(gone);
            Apps = apps.Values.ToList();
        }
        static readonly string Windir = Environment.GetFolderPath(Environment.SpecialFolder.Windows) + "\\";
        static bool InWindows(string path) => path.StartsWith(Windir + "System32\\", StringComparison.OrdinalIgnoreCase) && !IsTool(path) || path.StartsWith(Windir + "SystemApps\\", StringComparison.OrdinalIgnoreCase);
        static bool IsTool(string path) => System.IO.Path.GetFileNameWithoutExtension(path).ToLowerInvariant() is "notepad" or "mspaint" or "calc" or "cmd" or "robocopy" or "tar";
        string NameOf(string path)
        {
            if (names.TryGetValue(path, out string n)) return n;
            string file = System.IO.Path.GetFileNameWithoutExtension(path); if (string.Equals(path, Processes.OwnPath, StringComparison.OrdinalIgnoreCase)) return names[path] = "PerfLimiter";
            try { if (path.Contains("\\") && FileVersionInfo.GetVersionInfo(path).FileDescription is { } d && d.Trim().Length is > 1 and < 60) file = d.Trim(); }
            catch (FileNotFoundException) { }
            return names[path] = file;
        }
    }
}
