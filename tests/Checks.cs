using System;
using System.Diagnostics;
using System.Threading;

namespace PerfLimiter
{
    internal static class Checks
    {
        static void Require(bool ok,string name)
        {
            if (!ok) throw new Exception("FAIL " + name);
            Console.WriteLine("PASS " + name);
        }
        [STAThread]
        static int Main(string[] args)
        {
            if (args.Length == 1 && args[0] == "--worker") { Thread.Sleep(30000); return 0; }
            if (args.Length == 4 && args[0]=="--watch") return Limit.Watch(args);
            if (args.Length == 1 && args[0]=="--busy") return Integration.Work();
            if (args.Length == 2 && args[0]=="--owner") return Integration.Own(args[1]);
            Integration.Run();
            UserInterface.Run();
            Console.WriteLine(Environment.OSVersion + " / " + Environment.ProcessorCount + " logical CPUs");
            using (Process self = Process.GetCurrentProcess())
            using (Process child = Process.Start(new ProcessStartInfo(self.MainModule.FileName, "--worker") { UseShellExecute=false }))
            try {
                using (var job = new RateJob()) {
                    bool rejected = false;
                    try { job.Set(101); } catch(ArgumentOutOfRangeException) { rejected=true; }
                    Require(rejected,"invalid rate rejected");
                    job.Attach(child.Handle);
                    Require(job.Contains(child.Handle) && !job.Contains(self.Handle),"only test worker attached");
                    job.Set(25);
                    Require(job.Read() == 25,"25 percent hard cap confirmed by Windows");
                    using (var other = new RateJob(job.Name)) {
                        other.Set(50);
                        Require(job.Read() == 50,"second handle can update cap");
                        other.Set(0);
                        Require(job.Read() == 0,"rate control disabled");
                    }
                }
                Require(!child.HasExited,"worker remains running after release");
            } finally { if (!child.HasExited) child.Kill(); child.WaitForExit(); }
            return 0;
        }
    }
}
