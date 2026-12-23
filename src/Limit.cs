using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Threading;
using Microsoft.Win32.SafeHandles;

namespace PerfLimiter
{
    // A PID on its own can be reused. Always check the creation time on the handle
    // we will actually pass to Windows and keep that process alive as an object.
    internal sealed class DesktopApp
    {
        internal readonly int Id;
        internal readonly long Born;
        internal readonly string Name;
        internal static readonly int OwnId = Process.GetCurrentProcess().Id;
        static readonly int Session = Process.GetCurrentProcess().SessionId;
        static readonly string[] Shell = { "explorer", "dwm", "winlogon", "csrss", "sihost", "taskmgr",
            "searchhost", "startmenuexperiencehost", "shellexperiencehost", "applicationframehost",
            "runtimebroker", "systemsettings", "lockapp", "securityhealthsystray", "fontdrvhost",
            "textinputhost", "taskhostw", "perflimiter", "conhost", "ctfmon" };

        internal DesktopApp(Process p)
        {
            if (p.Id == OwnId || p.SessionId != Session || p.Id <= 4) throw new InvalidOperationException("Unavailable process.");
            Id = p.Id;
            Born = p.StartTime.ToUniversalTime().ToFileTimeUtc();
            Name = p.ProcessName;
            if (Array.Exists(Shell,s => s.Equals(Name,StringComparison.OrdinalIgnoreCase)))
                throw new InvalidOperationException("Windows shell or protected app.");
        }
        public override string ToString() { return Name + ".exe    /    PID " + Id; }
        internal bool Matches(Process p) { return p.Id == Id && !p.HasExited && p.StartTime.ToUniversalTime().ToFileTimeUtc() == Born; }
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern SafeFileHandle OpenProcess(uint rights, bool inherit, int id);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool IsProcessCritical(SafeFileHandle h, out bool critical);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool GetProcessTimes(SafeFileHandle h, out long start, out long end, out long kernel, out long user);
        [DllImport("advapi32.dll", SetLastError=true)]
        static extern bool OpenProcessToken(SafeFileHandle h, uint access, out SafeFileHandle token);
        [DllImport("advapi32.dll", SetLastError=true)]
        static extern bool GetTokenInformation(SafeFileHandle token, int kind, out int elevated, int size, out int needed);

        internal SafeFileHandle Open()
        {
            // PROCESS_QUERY_LIMITED_INFORMATION, SET_QUOTA and TERMINATE (both required for assignment).
            SafeFileHandle h = OpenProcess(0x1000 | 0x100 | 1,false,Id);
            try {
                if (h.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
                long time, end, k, u;
                bool critical;
                SafeFileHandle token;
                if (!GetProcessTimes(h,out time,out end,out k,out u) || time != Born || end != 0)
                    throw new InvalidOperationException("The app changed. Refresh the list and select it again.");
                if (!IsProcessCritical(h,out critical) || critical || !OpenProcessToken(h,8,out token))
                    throw new InvalidOperationException("This app is protected.");
                using (token) using (var owner = new WindowsIdentity(token.DangerousGetHandle()))
                using (var me = WindowsIdentity.GetCurrent()) {
                    int elevated, size;
                    if (owner.User != me.User || !GetTokenInformation(token,20,out elevated,4,out size) || elevated != 0)
                        throw new InvalidOperationException("Choose a non-elevated app from your own account.");
                }
                return h;
            } catch { h.Dispose(); throw; }
        }
    }

    // A second instance waits on the original process. A job can outlive its
    // last open handle while it has members, so closing that handle is not a reset.
    internal sealed class Limit : IDisposable
    {
        RateJob job;
        Process guard;
        EventWaitHandle stop;
        DesktopApp target;
        internal int Percent { get; private set; }
        internal bool Healthy { get { return Percent == 0 || (guard != null && !guard.HasExited); } }
        internal string JobName { get { return job == null ? null : job.Name; } }
        internal int GuardId { get { return guard.Id; } }

        internal static int Watch(string[] args)
        {
            if (args.Length != 4 || !System.Text.RegularExpressions.Regex.IsMatch(args[3],@"^Local\\PerfLimiter-[0-9a-f]{32}$")) return 2;
            try {
                using (var owner = Process.GetProcessById(int.Parse(args[1])))
                using (var self = Process.GetCurrentProcess())
                using (var job = new RateJob(args[3]))
                using (var ready = EventWaitHandle.OpenExisting(args[3]+"-ready"))
                using (var stop = EventWaitHandle.OpenExisting(args[3]+"-stop")) {
                    if (owner.StartTime.ToUniversalTime().ToFileTimeUtc() != long.Parse(args[2]) ||
                        !String.Equals(owner.MainModule.FileName,self.MainModule.FileName,StringComparison.OrdinalIgnoreCase)) return 2;
                    ready.Set();
                    while (!stop.WaitOne(250)) {
                        if (!owner.HasExited) continue;
                        for (int i=0; i<6; i++) {
                            try { job.Set(0); return 0; } catch { Thread.Sleep(250); }
                        }
                        return 3;
                    }
                    return 0;
                }
            } catch { return 1; }
        }

        void Arm()
        {
            if (guard != null && !guard.HasExited) return;
            StopGuard();
            using (var self = Process.GetCurrentProcess())
            using (var ready = new EventWaitHandle(false, EventResetMode.ManualReset, job.Name+"-ready")) {
                stop = new EventWaitHandle(false, EventResetMode.ManualReset, job.Name+"-stop");
                string args = "--watch " + self.Id + " " + self.StartTime.ToUniversalTime().ToFileTimeUtc() + " " + job.Name;
                guard = Process.Start(new ProcessStartInfo(self.MainModule.FileName,args) { UseShellExecute=false, CreateNoWindow=true });
                if (!ready.WaitOne(5000) || guard.HasExited) {
                    StopGuard();
                    throw new InvalidOperationException("The recovery process could not start. No new limit was applied.");
                }
            }
        }
        void StopGuard()
        {
            if (stop != null) stop.Set();
            if (guard != null) { guard.WaitForExit(1500); guard.Dispose(); guard=null; }
            if (stop != null) { stop.Dispose(); stop=null; }
        }

        internal void Apply(DesktopApp app,int value)
        {
            using (var process = app.Open()) ApplyVerified(app,value,process);
        }
#if TESTS
        // CI runners start elevated. Only tests may supply an already-open handle
        // to their own disposable worker after testing the production rejection.
        internal void ApplyWorker(DesktopApp app,int value,Process worker)
        {
            if (!app.Matches(worker) || worker.MainModule.FileName != Process.GetCurrentProcess().MainModule.FileName)
                throw new InvalidOperationException("Expected the test worker.");
            using(var handle=new SafeFileHandle(worker.Handle,false)) ApplyVerified(app,value,handle);
        }
#endif
        void ApplyVerified(DesktopApp app,int value,SafeFileHandle process)
        {
            if (value < 5 || value > 95) throw new ArgumentOutOfRangeException("value");
            if (target != null && (target.Id != app.Id || target.Born != app.Born)) Dispose();
            bool fresh = job == null;
            if (fresh) { job = new RateJob(); target = app; }
            try {
                Arm();
                if (fresh) job.Attach(process.DangerousGetHandle());
                if (!job.Contains(process.DangerousGetHandle()) || guard.HasExited)
                    throw new InvalidOperationException("Windows could not attach this app safely.");
                Percent = value; // even a failed readback must go through the release path
                job.Set(value);
                if (guard.HasExited) throw new InvalidOperationException("The recovery process stopped.");
            } catch { Dispose(); throw; }
        }
        internal void Release()
        {
            if (job != null && Percent != 0) job.Set(0);
            Percent = 0;
            StopGuard();
        }
        public void Dispose()
        {
            Release();
            if (job != null) job.Dispose();
            job = null;
            target = null;
        }
    }
}
