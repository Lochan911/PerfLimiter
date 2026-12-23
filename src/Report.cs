// What this PC supports, and why something is missing. No names, serial numbers or file paths.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Threading;
using Microsoft.Win32;

namespace PerfLimiter
{
    internal enum Support { Works, ReadOnly, Missing }
    internal sealed class Check { internal string Area, Text; internal Support State; }

    internal static class Report
    {
        internal static string Windows
        {
            get
            {
                using var k = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion");
                string name = k?.GetValue("ProductName") as string ?? "Windows", build = k?.GetValue("CurrentBuildNumber") as string ?? "?";
                if (int.TryParse(build, out int b) && b >= 22000 && name.StartsWith("Windows 10", StringComparison.Ordinal)) name = "Windows 11" + name.Substring(10);      // Windows 11 still calls itself 10 here
                return $"{name} {k?.GetValue("DisplayVersion")} (build {build}.{k?.GetValue("UBR")})";
            }
        }
        internal static List<Check> Checks(Engine e)
        {
            var r = e.Now; var list = new List<Check>(); void Add(string area, Support s, string text) => list.Add(new Check { Area = area, State = s, Text = text });
            Add("CPU use", double.IsNaN(r.Cpu) ? Support.Missing : Support.ReadOnly, "Measured by Windows.");
            Add("CPU speed", double.IsNaN(r.Mhz) ? Support.Missing : Support.ReadOnly, double.IsNaN(r.Mhz) ? "Windows reports no processor speed here." : "Average of all cores, the same source as Task Manager.");
            Add("CPU power", double.IsNaN(r.CpuWatts) ? Support.Missing : Support.ReadOnly, double.IsNaN(r.CpuWatts) ? "This PC has no energy meter that Windows can read. A program would need a driver of its own, and PerfLimiter installs none." : "Processor package, from the energy meter in the processor.");
            Add("CPU temperature", double.IsNaN(r.Zone) ? Support.Missing : Support.ReadOnly, double.IsNaN(r.Zone) ? "Windows offers no processor temperature without a special driver, and this PC reports no thermal zone either."
                : "Not the processor core: a thermal zone the PC’s firmware reports" + (e.ZoneHigh - e.ZoneLow < 0.05 ? ". It hasn’t changed since the start; some PCs report a fixed value." : "."));
            bool plan = false; try { plan = PowerPlan.Read(PowerPlan.Active(), PowerPlan.MaxState, true) != null; } catch (System.ComponentModel.Win32Exception) { }
            Add("CPU limit and profiles", plan ? Support.Works : Support.Missing, plan ? "Through the Windows power plan. “Check the effect” shows what it does on this PC." : "The active power plan has no processor settings.");
            Add("CPU limit for one app", Support.Works, "Through Windows job objects. Apps that run as administrator, belong to Windows or protect themselves are left out.");
            if (e.Gpus.All.Count == 0) Add("Graphics", Support.Missing, "Windows reports no graphics hardware, only a basic display.");
            foreach (var g in e.Gpus.All)
            {
                var have = new List<string>(); var not = new List<string>(); void Has(string n, bool y) => (y ? have : not).Add(n);
                Has("load", !double.IsNaN(g.Load)); Has("memory", g.DedicatedUsed >= 0 || g.SharedUsed >= 0); Has("temperature", !double.IsNaN(g.Temperature)); Has("fan", !double.IsNaN(g.FanRpm) || !double.IsNaN(g.FanShare)); Has("power", !double.IsNaN(g.Watts) || !double.IsNaN(g.PowerShare));
                Add(g.Name, Support.ReadOnly, (have.Count > 0 ? "Reports " + string.Join(", ", have) + ". " : "") + (not.Count > 0 ? "No reading for " + string.Join(", ", not) + "." : ""));
                bool can = g.Nv is { Usual: > 0 } n && n.Min < n.Usual;
                Add("GPU power limit", can ? Support.Works : Support.Missing, can ? $"{g.Nv.Min / 1000.0:0}–{g.Nv.Usual / 1000.0:0} W through the NVIDIA driver. Windows asks for administrator rights." : g.Vendor switch
                {
                    0x10DE => "The NVIDIA driver allows no power limit on this card. That is usual on laptops.",
                    0x1002 or 0x1022 => "Not available in this version. AMD Software: Adrenalin has a power setting for many Radeon cards.",
                    0x8086 => "Intel’s driver offers no power limit that PerfLimiter can use.", _ => "This maker’s driver offers no power limit that PerfLimiter can use."
                });
            }
            Add("Fan control", Support.Missing, "Windows has no general way to control fans. Each maker uses its own, mostly undocumented one, and a wrong write could harm cooling. Use the maker’s tool: " + FanTool() + ".");
            Add("Battery", r.Battery == null ? Support.Missing : Support.ReadOnly, r.Battery == null ? "This PC has no battery." : double.IsNaN(r.Battery.Health) ? "Charge only. This battery doesn’t report its capacity." : "Charge, power and capacity from the battery itself.");
            if (r.Battery != null) Add("Charge limit", Support.Missing, "Windows has no public setting for it. Many makers offer one in their own tool: " + ChargeTool() + ".");
            return list;
        }
        static string Maker { get { using var k = Registry.LocalMachine.OpenSubKey(@"HARDWARE\DESCRIPTION\System\BIOS"); return (k?.GetValue("SystemManufacturer") + " " + k?.GetValue("SystemProductName")).ToLowerInvariant(); } }
        static string Tool(string other) => Maker switch { var m when m.Contains("lenovo") => "Lenovo Vantage", var m when m.Contains("asus") => "MyASUS or Armoury Crate", var m when m.Contains("dell") || m.Contains("alienware") => "Dell Power Manager, MyDell or Alienware Command Center",
            var m when m.Contains("hp") || m.Contains("hewlett") => "HP’s BIOS setup or OMEN Gaming Hub", var m when m.Contains("micro-star") || m.Contains("msi") => "MSI Center", var m when m.Contains("acer") => "Acer Care Center or NitroSense", var m when m.Contains("samsung") => "Samsung Settings",
            var m when m.Contains("surface") => "the Surface app", var m when m.Contains("razer") => "Razer Synapse", var m when m.Contains("lg ") => "LG Control Center", _ => other };
        static string FanTool() => Tool("the one for your mainboard or laptop, or the BIOS setup"); static string ChargeTool() => Tool("the one for your laptop, or the BIOS setup");

        internal static string Text(Engine e)
        {
            var b = new StringBuilder(); b.AppendLine("PerfLimiter " + Program.Version + ", compatibility report").AppendLine(Windows).AppendLine($"{Engine.CpuName}, {Environment.ProcessorCount} logical processors, {e.Now.MemoryTotal / 1073741824.0:0} GB memory").AppendLine();
            foreach (var c in Checks(e)) b.AppendLine($"[{(c.State == Support.Works ? "control" : c.State == Support.ReadOnly ? "reading" : "not available")}] {c.Area}: {c.Text}");
            var r = e.Now; string F(double v, string unit) => double.IsNaN(v) ? "none" : v.ToString("0.#", CultureInfo.InvariantCulture) + " " + unit;
            b.AppendLine().AppendLine($"Now: CPU {F(r.Cpu, "%")}, {F(r.Mhz, "MHz")}, {F(r.CpuWatts, "W")}, zone {F(r.Zone, "°C")}, memory {F(r.Memory, "%")}");
            foreach (var g in e.Gpus.All) b.AppendLine($"GPU {g.Maker} {g.Name}: {F(g.Load, "%")}, {F(g.Temperature, "°C")}, fan {F(g.FanRpm, "rpm")} {F(g.FanShare, "%")}, power {F(g.Watts, "W")} {F(g.PowerShare, "% of its maximum")}, memory {(g.DedicatedUsed < 0 ? "none" : (g.DedicatedUsed >> 20) + " MB")} of {g.DedicatedTotal >> 20} MB");
            return b.ToString();
        }
        internal static string Make() { using var e = new Engine(); for (int i = 0; i < 4; i++) { e.Sample(); Thread.Sleep(700); } return Text(e); }
    }
}
