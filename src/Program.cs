using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

[assembly: ComVisible(false)]

namespace PerfLimiter
{
    internal static class Program
    {
        internal const string WakeName = @"Local\PerfLimiter.Wake.v1", QuitName = @"Local\PerfLimiter.Quit.v1";

        [STAThread]
        internal static int Main(string[] args)
        {
            switch (args.Length == 0 ? "" : args[0])
            {
                case "" or "--tray": return Start(args.Length > 0);
                case "--guard": return Guard.Run();
                case "--gpu-agent" when args.Length == 2: return GpuAgent.Main(args[1]);
                case "--restore": return PowerPlan.Restore() ? 0 : 3;
                case "--quit": return Quit();
                case "--report" when args.Length == 2: File.WriteAllText(args[1], Report.Make()); return 0;
                default: return 2;
            }
        }
        static int Start(bool hidden)
        {
            using var wake = new EventWaitHandle(false, EventResetMode.AutoReset, WakeName, out bool first);
            if (!first) { if (!hidden) wake.Set(); return 0; }
            using var quit = new EventWaitHandle(false, EventResetMode.AutoReset, QuitName);
            return new Ui.Shell(wake, quit, hidden).Go();
        }
        // For the installer: ask a running copy to put everything back and leave.
        static int Quit()
        {
            for (int i = 0; i < 80; i++)
            {
                if (!EventWaitHandle.TryOpenExisting(WakeName, out var wake)) return PowerPlan.Restore() ? 0 : 3;
                wake.Dispose();
                if (i % 10 == 0 && EventWaitHandle.TryOpenExisting(QuitName, out var quit)) using (quit) quit.Set();
                Thread.Sleep(150);
            }
            return 1;
        }
        internal static string Version => FileVersionInfo.GetVersionInfo(Processes.OwnPath).ProductVersion;
    }
}
