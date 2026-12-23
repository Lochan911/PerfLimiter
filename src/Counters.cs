// Windows performance counters (PDH). A counter this PC doesn't have is left out; it never becomes a zero.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace PerfLimiter
{
    internal sealed class Counters : IDisposable
    {
        [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhOpenQuery(string file, IntPtr data, out IntPtr query);
        [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhAddEnglishCounter(IntPtr query, string path, IntPtr data, out IntPtr counter);
        [DllImport("pdh.dll")] static extern uint PdhCollectQueryData(IntPtr query);
        [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhGetFormattedCounterArray(IntPtr counter, uint format, ref uint bytes, out uint count, IntPtr output);
        [DllImport("pdh.dll")] static extern uint PdhCloseQuery(IntPtr query);
        [StructLayout(LayoutKind.Sequential)] struct Item { internal IntPtr Name; internal uint Status; internal double Value; }

        IntPtr query, buffer; uint room; readonly Dictionary<string, IntPtr> counters = new();
        internal Counters(params (string Key, string Path)[] wanted)
        {
            if (PdhOpenQuery(null, IntPtr.Zero, out query) != 0) { query = IntPtr.Zero; return; }
            foreach (var w in wanted) if (PdhAddEnglishCounter(query, w.Path, IntPtr.Zero, out var c) == 0) counters[w.Key] = c;
            PdhCollectQueryData(query);
        }
        internal bool Has(string key) => counters.ContainsKey(key);
        internal bool Collect() => query != IntPtr.Zero && PdhCollectQueryData(query) == 0;

        /// Every instance with its value. Null: no counter or no reading. The same name can come more than once.
        internal List<KeyValuePair<string, double>> Read(string key)
        {
            if (!counters.TryGetValue(key, out var c)) return null;
            for (int i = 0; i < 4; i++)
            {
                uint size = room, format = 0x200 | 0x8000;                        // double, not capped at 100
                uint status = PdhGetFormattedCounterArray(c, format, ref size, out uint count, room == 0 ? IntPtr.Zero : buffer);
                if (status == 0x800007D2) { if (size > 1 << 25) return null; Room(Math.Max(size + 4096, room * 2)); continue; }
                if (status != 0 || room == 0) return null;
                int stride = Marshal.SizeOf(typeof(Item)); var list = new List<KeyValuePair<string, double>>((int)count);
                for (int n = 0; n < count; n++)
                {
                    var v = (Item)Marshal.PtrToStructure(IntPtr.Add(buffer, n * stride), typeof(Item));
                    if (v.Status <= 1 && !double.IsNaN(v.Value) && !double.IsInfinity(v.Value)) list.Add(new(Marshal.PtrToStringUni(v.Name) ?? "", v.Value));
                }
                return list;
            }
            return null;
        }
        void Room(uint size) { if (buffer != IntPtr.Zero) Marshal.FreeHGlobal(buffer); buffer = Marshal.AllocHGlobal((int)size); room = size; }
        public void Dispose()
        {
            if (query != IntPtr.Zero) PdhCloseQuery(query); query = IntPtr.Zero;
            if (buffer != IntPtr.Zero) Marshal.FreeHGlobal(buffer); buffer = IntPtr.Zero; counters.Clear();
        }
    }
}
