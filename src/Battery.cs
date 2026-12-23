// Battery facts from the battery driver itself.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace PerfLimiter
{
    internal sealed class BatteryState
    {
        internal double Percent = double.NaN, Watts = double.NaN, Volts = double.NaN, Health = double.NaN;     // Watts: plus while charging, minus while discharging
        internal long Design, Full, Remaining; internal int Cycles; internal bool PluggedIn, Charging, Discharging; internal int Count;
    }
    internal static class Battery
    {
        [StructLayout(LayoutKind.Sequential)] struct Interface { internal int Size; internal Guid Class; internal int Flags; internal IntPtr Reserved; }
        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr SetupDiGetClassDevs(ref Guid c, string e, IntPtr w, uint flags);
        [DllImport("setupapi.dll", SetLastError = true)] static extern bool SetupDiEnumDeviceInterfaces(IntPtr set, IntPtr info, ref Guid c, uint i, ref Interface d);
        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool SetupDiGetDeviceInterfaceDetail(IntPtr set, ref Interface d, IntPtr detail, int size, out int needed, IntPtr info);
        [DllImport("setupapi.dll")] static extern bool SetupDiDestroyDeviceInfoList(IntPtr set);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr sec, uint how, uint flags, IntPtr t);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool DeviceIoControl(SafeFileHandle h, uint code, byte[] input, int inSize, byte[] output, int outSize, out int got, IntPtr o);
        [StructLayout(LayoutKind.Sequential)] struct SystemPower { internal byte Ac, Flag, Percent, Saver; internal int Seconds, FullSeconds; }
        [DllImport("kernel32.dll")] static extern bool GetSystemPowerStatus(out SystemPower s);

        internal static bool PluggedIn => GetSystemPowerStatus(out var s) && s.Ac == 1;

        /// Null: this PC has no battery.
        internal static BatteryState Read()
        {
            if (!GetSystemPowerStatus(out var s) || s.Flag == 255 || (s.Flag & 128) != 0) return null;
            var b = new BatteryState { PluggedIn = s.Ac == 1 }; if (s.Percent <= 100) b.Percent = s.Percent;
            double watts = 0; bool rate = false;
            foreach (string path in Paths())
            {
                using var h = CreateFile(path, 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
                var tag = new byte[4];
                if (h.IsInvalid || !DeviceIoControl(h, 0x294040, new byte[4], 4, tag, 4, out _, IntPtr.Zero) || BitConverter.ToInt32(tag, 0) == 0) continue;
                var ask = new byte[12]; Buffer.BlockCopy(tag, 0, ask, 0, 4); var info = new byte[36];
                if (!DeviceIoControl(h, 0x294044, ask, 12, info, 36, out _, IntPtr.Zero)) continue;
                uint can = BitConverter.ToUInt32(info, 0);
                if ((can & 0x80000000) == 0 || (can & 0x20000000) != 0) continue;             // a UPS or backup cell
                b.Count++; bool relative = (can & 0x40000000) != 0;
                long design = BitConverter.ToUInt32(info, 12), full = BitConverter.ToUInt32(info, 16);
                b.Design += design; b.Full += full; b.Cycles = Math.Max(b.Cycles, BitConverter.ToInt32(info, 32));
                var wait = new byte[20]; Buffer.BlockCopy(tag, 0, wait, 0, 4); var st = new byte[16];
                if (!DeviceIoControl(h, 0x29404c, wait, 20, st, 16, out _, IntPtr.Zero)) continue;
                uint state = BitConverter.ToUInt32(st, 0), left = BitConverter.ToUInt32(st, 4), mv = BitConverter.ToUInt32(st, 8); int mw = BitConverter.ToInt32(st, 12);
                b.Charging |= (state & 4) != 0; b.Discharging |= (state & 2) != 0;
                if (left != 0xffffffff) b.Remaining += left;
                if (mv is > 0 and < 100000) b.Volts = mv / 1000.0;
                if (!relative && mw != int.MinValue) { watts += mw / 1000.0; rate = true; }
                if (relative) b.Design = b.Full = 0;                                          // no unit, so no health in mWh
            }
            if (rate) b.Watts = watts;
            if (b.Design > 0 && b.Full > 0) b.Health = Math.Min(100, 100.0 * b.Full / b.Design);
            return b;
        }
        static List<string> Paths()
        {
            var list = new List<string>(); var c = new Guid("72631e54-78a4-11d0-bcf7-00aa00b7b32a"); IntPtr set = SetupDiGetClassDevs(ref c, null, IntPtr.Zero, 0x12);
            if (set == new IntPtr(-1)) return list;
            try
            {
                for (uint i = 0; i < 8; i++)
                {
                    var d = new Interface { Size = Marshal.SizeOf(typeof(Interface)) };
                    if (!SetupDiEnumDeviceInterfaces(set, IntPtr.Zero, ref c, i, ref d)) break;
                    SetupDiGetDeviceInterfaceDetail(set, ref d, IntPtr.Zero, 0, out int size, IntPtr.Zero);
                    if (size is < 8 or > 8192) continue;
                    IntPtr p = Marshal.AllocHGlobal(size);
                    try { Marshal.WriteInt32(p, 8); if (SetupDiGetDeviceInterfaceDetail(set, ref d, p, size, out _, IntPtr.Zero)) list.Add(Marshal.PtrToStringUni(IntPtr.Add(p, 4))); }
                    finally { Marshal.FreeHGlobal(p); }
                }
            }
            finally { SetupDiDestroyDeviceInfoList(set); }
            return list;
        }
    }
}
