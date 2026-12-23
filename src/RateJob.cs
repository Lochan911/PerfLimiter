// Windows CPU rate control, one job for each application group.
// Never set JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE. Releasing a cap must not stop an app.
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace PerfLimiter
{
    internal sealed class RateJob : IDisposable
    {
        const int CpuRateInfo = 15;
        const uint EnableHardCap = 1 | 4;
        [StructLayout(LayoutKind.Sequential)]
        struct Rate { public uint Flags, Value; }
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern SafeFileHandle CreateJobObject(IntPtr security, string name);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern SafeFileHandle OpenJobObject(uint access, bool inherit, string name);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool SetInformationJobObject(SafeFileHandle job, int kind, ref Rate value, uint size);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool QueryInformationJobObject(SafeFileHandle job, int kind, out Rate value, uint size, IntPtr used);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool AssignProcessToJobObject(SafeFileHandle job, IntPtr process);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool IsProcessInJob(IntPtr process, SafeFileHandle job, out bool yes);
        readonly SafeFileHandle handle;
        internal readonly string Name;
        static void Check(bool ok) { if (!ok) throw new Win32Exception(Marshal.GetLastWin32Error()); }
        internal RateJob() : this(null) { }
        internal RateJob(string existing)
        {
            Name = existing ?? @"Local\PerfLimiter-" + Guid.NewGuid().ToString("N");
            handle = existing == null ? CreateJobObject(IntPtr.Zero,Name)
                                      : OpenJobObject(0x02 | 0x04,false,Name);
            Check(!handle.IsInvalid);
        }
        internal void Attach(IntPtr process) { Check(AssignProcessToJobObject(handle, process)); }
        internal bool Contains(IntPtr process)
        {
            bool yes;
            Check(IsProcessInJob(process,handle,out yes));
            return yes;
        }
        // 0 disables CPU rate control. Enabled percentages are hundredths in the Windows API.
        internal void Set(int percent)
        {
            if (percent != 0 && (percent < 5 || percent > 95)) throw new ArgumentOutOfRangeException("percent");
            Rate rate = new Rate { Flags = percent == 0 ? 0 : EnableHardCap, Value = (uint)percent * 100 };
            Check(SetInformationJobObject(handle,CpuRateInfo,ref rate,8));
            if (Read() != percent) throw new InvalidOperationException("Windows did not confirm the CPU limit.");
        }
        internal int Read()
        {
            Rate rate;
            Check(QueryInformationJobObject(handle,CpuRateInfo,out rate,8,IntPtr.Zero));
            if ((rate.Flags & 1) == 0) return 0;
            if ((rate.Flags & 4) == 0 || rate.Value % 100 != 0) throw new InvalidOperationException("Unexpected CPU rate.");
            return (int)rate.Value / 100;
        }
        public void Dispose() { handle.Dispose(); }
    }
}
