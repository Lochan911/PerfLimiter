using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace PerfLimiter
{
    internal sealed class Monitor : IDisposable
    {
        [StructLayout(LayoutKind.Sequential)]
        struct Memory
        {
            internal uint Size, Percent;
            internal ulong Physical, Free, Page, FreePage, Virtual, FreeVirtual, Extended;
        }
        [DllImport("kernel32.dll")]
        static extern bool GetSystemTimes(out long idle,out long kernel,out long user);
        [DllImport("kernel32.dll")]
        static extern bool GlobalMemoryStatusEx(ref Memory m);
        long lastIdle, lastBusy;
        readonly Gpu engines = new Gpu();
        internal double Cpu = -1, Ram = -1, GpuLoad = -1;
        internal string Power = "Checking power", MemoryText = "";
        internal void Tick()
        {
            long idle,k,u;
            Cpu = -1;
            if (GetSystemTimes(out idle,out k,out u)) {
                long elapsed = k+u-lastBusy;
                if (lastBusy > 0 && elapsed > 0 && idle >= lastIdle) Cpu = Math.Min(100,Math.Max(0,100.0*(elapsed-(idle-lastIdle))/elapsed));
                lastBusy = k+u; lastIdle = idle;
            }
            var m = new Memory { Size = (uint)Marshal.SizeOf(typeof(Memory)) };
            if (GlobalMemoryStatusEx(ref m) && m.Physical > 0) {
                Ram = 100.0*(m.Physical-m.Free)/m.Physical;
                MemoryText = String.Format("{0:0.0} of {1:0.#} GB RAM",(m.Physical-m.Free)/1073741824.0,m.Physical/1073741824.0);
            } else { Ram = -1; MemoryText = "RAM unavailable"; }
            GpuLoad = engines.Read();
            var p = SystemInformation.PowerStatus;
            bool battery = p.BatteryChargeStatus != BatteryChargeStatus.Unknown &&
                 (p.BatteryChargeStatus & BatteryChargeStatus.NoSystemBattery) == 0;
            Power = battery && p.BatteryLifePercent >= 0 && p.BatteryLifePercent <= 1 ?
                "Battery "+Math.Round(p.BatteryLifePercent*100)+"%"+(p.PowerLineStatus == PowerLineStatus.Online ? " / AC" : "") :
                p.PowerLineStatus == PowerLineStatus.Online ? "AC power" : "No battery data";
        }
        public void Dispose() { engines.Dispose(); }
    }

    // The busiest engine across adapters. Add together only instances belonging
    // to the same adapter and engine, never percentages from unrelated engines.
    internal sealed class Gpu : IDisposable
    {
        [DllImport("pdh.dll",CharSet=CharSet.Unicode)]
        static extern uint PdhOpenQuery(string file,IntPtr data,out IntPtr query);
        [DllImport("pdh.dll",CharSet=CharSet.Unicode)]
        static extern uint PdhAddEnglishCounter(IntPtr query,string path,IntPtr data,out IntPtr counter);
        [DllImport("pdh.dll")]
        static extern uint PdhCollectQueryData(IntPtr query);
        [DllImport("pdh.dll",CharSet=CharSet.Unicode)]
        static extern uint PdhGetFormattedCounterArray(IntPtr counter,uint format,ref uint bytes,out uint count,IntPtr output);
        [DllImport("pdh.dll")]
        static extern uint PdhCloseQuery(IntPtr query);
        [StructLayout(LayoutKind.Sequential)]
        struct Item { internal IntPtr Name; internal uint Status; internal double Value; }
        IntPtr query, counter;
        int delay;
        internal static void Add(Dictionary<string,double> map,string instance,double value)
        {
            if (String.IsNullOrEmpty(instance) || value < 0 || Double.IsNaN(value) || Double.IsInfinity(value)) return;
            int pos = instance.IndexOf("luid_",StringComparison.OrdinalIgnoreCase);
            if (pos < 0) return;
            string id = instance.Substring(pos).Split('#')[0];
            double old;
            map.TryGetValue(id,out old);
            map[id] = Math.Min(100,old+value);
        }
        internal double Read()
        {
            if (delay > 0) { delay--; return -1; }
            try {
                if (query == IntPtr.Zero) {
                    if (PdhOpenQuery(null,IntPtr.Zero,out query) != 0 ||
                        PdhAddEnglishCounter(query,@"\GPU Engine(*)\Utilization Percentage",IntPtr.Zero,out counter) != 0) {
                        Dispose(); delay=30; return -1;
                    }
                    PdhCollectQueryData(query);
                    return -1;
                }
                if (PdhCollectQueryData(query) != 0) { Dispose(); delay=15; return -1; }
                uint size=0, count;
                const uint FormatDouble = 0x200;
                uint status = PdhGetFormattedCounterArray(counter,FormatDouble,ref size,out count,IntPtr.Zero);
                if (status != 0x800007D2 || size < 1 || size > 16*1024*1024) return -1;
                IntPtr ptr = Marshal.AllocHGlobal((int)size);
                try {
                    int stride = Marshal.SizeOf(typeof(Item));
                    if (PdhGetFormattedCounterArray(counter,FormatDouble,ref size,out count,ptr) != 0 || count > size/stride) return -1;
                    var map = new Dictionary<string,double>(StringComparer.OrdinalIgnoreCase);
                    for (int i=0; i<count; i++) {
                        var v=(Item)Marshal.PtrToStructure(IntPtr.Add(ptr,i*stride),typeof(Item));
                        if (v.Status <= 1) Add(map,Marshal.PtrToStringUni(v.Name),v.Value);
                    }
                    double busy=-1;
                    foreach (double v in map.Values) busy=Math.Max(busy,v);
                    return busy;
                } finally { Marshal.FreeHGlobal(ptr); }
            } catch (DllNotFoundException) { delay=60; return -1; }
              catch (EntryPointNotFoundException) { delay=60; return -1; }
        }
        public void Dispose() { if (query != IntPtr.Zero) PdhCloseQuery(query); query=IntPtr.Zero; }
    }
}
