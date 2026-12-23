// Graphics adapters: names and memory from DXGI; load and memory use from the counters Task Manager shows;
// temperature, fan and power share from the display driver through Windows; watts from NVIDIA's own library.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;

namespace PerfLimiter
{
    internal sealed class Gpu
    {
        internal string Name, Luid; internal uint Vendor, Device; internal long DedicatedTotal, SharedTotal; internal uint LuidLow; internal int LuidHigh;
        internal int Bus = -1;
        internal double Load = double.NaN, Temperature = double.NaN, FanRpm = double.NaN, FanShare = double.NaN, PowerShare = double.NaN, Watts = double.NaN, Clock = double.NaN;
        internal long DedicatedUsed = -1, SharedUsed = -1;
        internal NvState Nv;               // null: not an NVIDIA GPU, or its driver library is absent
        internal string Maker => Vendor switch { 0x10DE => "NVIDIA", 0x1002 or 0x1022 => "AMD", 0x8086 => "Intel", 0x5143 or 0x4D4F4351 => "Qualcomm", 0x1414 => "Microsoft", _ => "Unknown maker" };
        internal bool Integrated => DedicatedTotal < 1L << 30 && Vendor is 0x8086 or 0x1002;
    }
    internal sealed class NvState { internal string Uuid; internal int Bus; internal double Temperature = double.NaN, Watts = double.NaN, FanShare = double.NaN, Clock = double.NaN; internal int Limit, Usual, Min, Max; /* milliwatts, 0 = not supported */ }

    internal sealed class Gpus : IDisposable
    {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct Desc { [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] internal string Name; internal uint Vendor, Device, SubSys, Revision; internal UIntPtr Video, System, Shared; internal uint Low; internal int High; internal uint Flags; }
        [ComImport, Guid("29038f61-3839-4626-91fd-086879011a05"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IAdapter1
        {
            void SetPrivateData(); void SetPrivateDataInterface(); void GetPrivateData(); void GetParent(); void EnumOutputs(); void GetDesc(); void CheckInterfaceSupport();
            [PreserveSig] int GetDesc1(out Desc d);
        }
        [ComImport, Guid("770aae78-f26f-4dba-a829-253c83d1b387"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IFactory1
        {
            void SetPrivateData(); void SetPrivateDataInterface(); void GetPrivateData(); void GetParent(); void EnumAdapters(); void MakeWindowAssociation(); void GetWindowAssociation(); void CreateSwapChain(); void CreateSoftwareAdapter();
            [PreserveSig] int EnumAdapters1(uint i, out IAdapter1 a);
        }
        [DllImport("dxgi.dll")] static extern int CreateDXGIFactory1(ref Guid id, [MarshalAs(UnmanagedType.Interface)] out IFactory1 f);

        [StructLayout(LayoutKind.Sequential)] struct OpenLuid { internal uint Low; internal int High; internal uint Adapter; }
        [StructLayout(LayoutKind.Sequential)] struct Query { internal uint Adapter; internal int Kind; internal IntPtr Data; internal int Size; }
        [StructLayout(LayoutKind.Sequential)] struct Perf { internal uint Index; internal ulong Memory, MemoryMax, MemoryMaxOc, Bandwidth, Pcie; internal uint Fan, Power, Temperature; internal byte State; }
        [StructLayout(LayoutKind.Sequential)] struct Address { internal uint Bus, Device, Function; }
        [DllImport("gdi32.dll")] static extern int D3DKMTOpenAdapterFromLuid(ref OpenLuid o);
        [DllImport("gdi32.dll")] static extern int D3DKMTQueryAdapterInfo(ref Query q);
        [DllImport("gdi32.dll")] static extern int D3DKMTCloseAdapter(ref uint a);

        internal static List<Gpu> Find()
        {
            var list = new List<Gpu>(); Guid id = typeof(IFactory1).GUID; IFactory1 f = null;
            try
            {
                if (CreateDXGIFactory1(ref id, out f) < 0 || f == null) return list;
                for (uint i = 0; f.EnumAdapters1(i, out var a) >= 0 && a != null; i++)
                {
                    if (a.GetDesc1(out var d) >= 0 && (d.Flags & 2) == 0 && !(d.Vendor == 0x1414 && d.Device == 0x8c))      // no software renderer
                        list.Add(new Gpu { Name = d.Name.Trim(), Vendor = d.Vendor, Device = d.Device, DedicatedTotal = (long)d.Video, SharedTotal = (long)d.Shared, LuidLow = d.Low, LuidHigh = d.High, Luid = LuidName(d.High, d.Low) });
                    Marshal.ReleaseComObject(a);
                }
            }
            catch (DllNotFoundException) { } catch (EntryPointNotFoundException) { } catch (COMException) { }
            finally { if (f != null) Marshal.ReleaseComObject(f); }
            foreach (var g in list) if (Ask(g, 6, new Address(), out var where) && where.Bus < 256) g.Bus = (int)where.Bus;
            return list.GroupBy(g => g.Luid).Select(g => g.First()).ToList();
        }
        internal static string LuidName(int high, uint low) => string.Format(CultureInfo.InvariantCulture, "luid_0x{0:X8}_0x{1:X8}", high, low);

        static bool Ask<T>(Gpu g, int kind, T input, out T answer) where T : struct
        {
            answer = input; var o = new OpenLuid { Low = g.LuidLow, High = g.LuidHigh }; int size = Marshal.SizeOf(typeof(T)); IntPtr p = IntPtr.Zero;
            try
            {
                if (D3DKMTOpenAdapterFromLuid(ref o) != 0) return false;
                try
                {
                    p = Marshal.AllocHGlobal(size); Marshal.StructureToPtr(input, p, false);
                    var q = new Query { Adapter = o.Adapter, Kind = kind, Data = p, Size = size };
                    if (D3DKMTQueryAdapterInfo(ref q) != 0) return false;
                    answer = (T)Marshal.PtrToStructure(p, typeof(T)); return true;
                }
                finally { D3DKMTCloseAdapter(ref o.Adapter); }
            }
            catch (EntryPointNotFoundException) { return false; }
            finally { if (p != IntPtr.Zero) Marshal.FreeHGlobal(p); }
        }

        internal readonly List<Gpu> All = Find();
        internal readonly INv Nv;
        internal Gpus(INv nv) { Nv = nv; }

        // "pid_1234_luid_0x00000000_0x0000C5D7_phys_0_eng_0_engtype_3D". Only parts of one engine may be added up.
        internal static bool Split(string instance, out int pid, out string luid, out string engine)
        {
            pid = 0; luid = engine = null;
            int l = instance.IndexOf("luid_", StringComparison.OrdinalIgnoreCase); if (l < 0) return false;
            string rest = instance.Substring(l); int hash = rest.IndexOf('#'); if (hash > 0) rest = rest.Substring(0, hash);
            var p = rest.Split('_'); if (p.Length < 3) return false;
            luid = "luid_" + p[1].Replace("0X", "0x") + "_" + p[2].Replace("0X", "0x"); engine = rest;
            if (instance.StartsWith("pid_", StringComparison.OrdinalIgnoreCase)) int.TryParse(instance.Substring(4, Math.Max(0, l - 5)), NumberStyles.None, CultureInfo.InvariantCulture, out pid);
            return true;
        }
        /// The busiest engine of every adapter, and of every process.
        internal static (Dictionary<string, double> Adapters, Dictionary<int, double> Processes) Busy(IEnumerable<KeyValuePair<string, double>> engines)
        {
            var whole = new Dictionary<string, (string Luid, double Sum)>(StringComparer.OrdinalIgnoreCase); var own = new Dictionary<(int, string), double>();
            foreach (var e in engines)
            {
                if (e.Value < 0 || !Split(e.Key, out int pid, out string luid, out string engine)) continue;
                whole[engine] = (luid, (whole.TryGetValue(engine, out var w) ? w.Sum : 0) + e.Value);
                if (pid > 0) own[(pid, engine)] = (own.TryGetValue((pid, engine), out double o) ? o : 0) + e.Value;
            }
            var a = new Dictionary<string, double>(StringComparer.OrdinalIgnoreCase); var p = new Dictionary<int, double>();
            foreach (var w in whole.Values) a[w.Luid] = Math.Min(100, Math.Max(a.TryGetValue(w.Luid, out double v) ? v : 0, w.Sum));
            foreach (var o in own) p[o.Key.Item1] = Math.Min(100, Math.Max(p.TryGetValue(o.Key.Item1, out double v) ? v : 0, o.Value));
            return (a, p);
        }
        static long Sum(List<KeyValuePair<string, double>> list, string luid)
        {
            if (list == null) return -1; double s = 0; bool any = false;
            foreach (var v in list) if (Split(v.Key, out _, out string l, out _) && string.Equals(l, luid, StringComparison.OrdinalIgnoreCase)) { s += v.Value; any = true; }
            return any ? (long)s : -1;
        }

        internal void Update(Dictionary<string, double> load, List<KeyValuePair<string, double>> dedicated, List<KeyValuePair<string, double>> shared, bool seen)
        {
            // In a laptop with two graphics chips, asking NVIDIA again and again keeps the big one awake and drains the battery. So only while somebody looks.
            var nv = seen || !All.Any(g => g.Integrated) ? Nv?.Read() : null;
            foreach (var g in All)
            {
                g.Load = load == null ? double.NaN : load.TryGetValue(g.Luid, out double v) ? v : 0;
                g.DedicatedUsed = Sum(dedicated, g.Luid); g.SharedUsed = Sum(shared, g.Luid);
                g.Temperature = g.FanRpm = g.PowerShare = g.FanShare = g.Watts = g.Clock = double.NaN; g.Nv = null;
                if (Ask(g, 62, new Perf(), out var p))
                {
                    // Drivers leave fields they don't fill at zero. Zero degrees or zero power is "no reading", not a measurement.
                    if (p.Temperature is > 0 and < 1500) g.Temperature = p.Temperature / 10.0;
                    if (p.Fan is > 0 and < 20000) g.FanRpm = p.Fan;
                    if (p.Power is > 0 and < 3000) g.PowerShare = p.Power / 10.0;
                }
                if (nv != null && g.Vendor == 0x10DE)
                {
                    var n = nv.Count == 1 && All.Count(x => x.Vendor == 0x10DE) == 1 ? nv[0] : nv.Find(x => x.Bus == g.Bus);
                    if (n != null) { g.Nv = n; g.Watts = n.Watts; g.FanShare = n.FanShare; g.Clock = n.Clock; if (!double.IsNaN(n.Temperature)) g.Temperature = n.Temperature; }
                }
            }
        }
        public void Dispose() => Nv?.Dispose();
    }

    // NVIDIA's management library. It comes with the driver, in System32. Nothing else is ever loaded.
    internal interface INv : IDisposable { List<NvState> Read(); string SetLimit(string uuid, int milliwatts); }

    internal sealed class Nvml : INv
    {
        const string Lib = "nvml.dll"; const DllImportSearchPath Only = DllImportSearchPath.System32;
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
        struct Pci { [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 16)] internal string Legacy; internal uint Domain, Bus, Device, Id, SubSys; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] internal string BusId; }
        [DllImport(Lib), DefaultDllImportSearchPaths(Only)] static extern int nvmlInit_v2();
        [DllImport(Lib), DefaultDllImportSearchPaths(Only)] static extern int nvmlShutdown();
        [DllImport(Lib), DefaultDllImportSearchPaths(Only)] static extern int nvmlDeviceGetCount_v2(out uint n);
        [DllImport(Lib), DefaultDllImportSearchPaths(Only)] static extern int nvmlDeviceGetHandleByIndex_v2(uint i, out IntPtr d);
        [DllImport(Lib, CharSet = CharSet.Ansi), DefaultDllImportSearchPaths(Only)] static extern int nvmlDeviceGetHandleByUUID(string uuid, out IntPtr d);
        [DllImport(Lib, CharSet = CharSet.Ansi), DefaultDllImportSearchPaths(Only)] static extern int nvmlDeviceGetUUID(IntPtr d, StringBuilder uuid, uint size);
        [DllImport(Lib), DefaultDllImportSearchPaths(Only)] static extern int nvmlDeviceGetPciInfo_v3(IntPtr d, out Pci p);
        [DllImport(Lib), DefaultDllImportSearchPaths(Only)] static extern int nvmlDeviceGetTemperature(IntPtr d, int sensor, out uint c);
        [DllImport(Lib), DefaultDllImportSearchPaths(Only)] static extern int nvmlDeviceGetPowerUsage(IntPtr d, out uint mw);
        [DllImport(Lib), DefaultDllImportSearchPaths(Only)] static extern int nvmlDeviceGetFanSpeed(IntPtr d, out uint percent);
        [DllImport(Lib), DefaultDllImportSearchPaths(Only)] static extern int nvmlDeviceGetClockInfo(IntPtr d, int kind, out uint mhz);
        [DllImport(Lib), DefaultDllImportSearchPaths(Only)] static extern int nvmlDeviceGetPowerManagementLimit(IntPtr d, out uint mw);
        [DllImport(Lib), DefaultDllImportSearchPaths(Only)] static extern int nvmlDeviceGetPowerManagementDefaultLimit(IntPtr d, out uint mw);
        [DllImport(Lib), DefaultDllImportSearchPaths(Only)] static extern int nvmlDeviceGetPowerManagementLimitConstraints(IntPtr d, out uint min, out uint max);
        [DllImport(Lib), DefaultDllImportSearchPaths(Only)] static extern int nvmlDeviceSetPowerManagementLimit(IntPtr d, uint mw);

        bool open;
        internal static Nvml Open()
        {
            try { return nvmlInit_v2() == 0 ? new Nvml { open = true } : null; }
            catch (DllNotFoundException) { return null; } catch (EntryPointNotFoundException) { return null; } catch (BadImageFormatException) { return null; }
        }
        static NvState State(IntPtr d)
        {
            var s = new NvState(); var id = new StringBuilder(96);
            if (nvmlDeviceGetUUID(d, id, 96) != 0) return null; s.Uuid = id.ToString();
            s.Bus = nvmlDeviceGetPciInfo_v3(d, out var p) == 0 ? (int)p.Bus : -1;
            if (nvmlDeviceGetTemperature(d, 0, out uint v) == 0) s.Temperature = v;
            if (nvmlDeviceGetPowerUsage(d, out v) == 0) s.Watts = v / 1000.0;
            if (nvmlDeviceGetFanSpeed(d, out v) == 0) s.FanShare = v;
            if (nvmlDeviceGetClockInfo(d, 0, out v) == 0) s.Clock = v;
            if (nvmlDeviceGetPowerManagementLimit(d, out uint now) == 0 && nvmlDeviceGetPowerManagementDefaultLimit(d, out uint usual) == 0 && nvmlDeviceGetPowerManagementLimitConstraints(d, out uint min, out uint max) == 0)
            { s.Limit = (int)now; s.Usual = (int)usual; s.Min = (int)min; s.Max = (int)max; }
            return s;
        }
        public List<NvState> Read()
        {
            var list = new List<NvState>();
            try
            {
                if (!open || nvmlDeviceGetCount_v2(out uint n) != 0) return list;
                for (uint i = 0; i < n; i++) if (nvmlDeviceGetHandleByIndex_v2(i, out var d) == 0 && State(d) is { } s) list.Add(s);
            }
            catch (EntryPointNotFoundException) { }
            return list;
        }
        public string SetLimit(string uuid, int milliwatts)
        {
            if (nvmlDeviceGetHandleByUUID(uuid, out var d) != 0) return "The graphics card is gone.";
            return nvmlDeviceSetPowerManagementLimit(d, (uint)milliwatts) switch
            { 0 => null, 3 => "The NVIDIA driver doesn't allow a power limit on this card.", 4 => "Windows denied administrator rights.", 2 => "The driver rejected this value.", var e => "The NVIDIA driver refused (code " + e + ")." };
        }
        public void Dispose() { if (open) { open = false; nvmlShutdown(); } }
    }
}
