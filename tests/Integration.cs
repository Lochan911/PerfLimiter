using System;
using System.Diagnostics;
using System.Threading;
using System.Security.Principal;
using System.Collections.Generic;

namespace PerfLimiter
{
    internal static class Integration
    {
        static void Assert(bool ok,string name)
        {
            if (!ok) throw new Exception("FAIL " + name);
            Console.WriteLine("PASS " + name);
        }
        internal static int Work()
        {
            for(int i=0;i<Math.Min(16,Environment.ProcessorCount);i++) {
                var t = new Thread(new ThreadStart(delegate {
                    var time = Stopwatch.StartNew();
                    while (time.ElapsedMilliseconds < 60000) Thread.SpinWait(30000);
                }));
                t.IsBackground = true; t.Start();
            }
            Thread.Sleep(60000); return 0;
        }
        static double Measure(Process child)
        {
            Thread.Sleep(350);
            var start = child.TotalProcessorTime;
            var watch=Stopwatch.StartNew();
            Thread.Sleep(2300);
            var delta = child.TotalProcessorTime - start;
            return 100.0*delta.TotalMilliseconds/watch.Elapsed.TotalMilliseconds/Environment.ProcessorCount;
        }
        internal static int Own(string id)
        {
            using (var child = Process.GetProcessById(Int32.Parse(id))) {
                var limit=new Limit();
                limit.ApplyWorker(new DesktopApp(child),20,child);
                Console.WriteLine(limit.JobName); Console.Out.Flush();
                Thread.Sleep(30000);
                limit.Dispose();
            }
            return 0;
        }
        internal static void Run()
        {
            var map=new Dictionary<string,double>();
            Gpu.Add(map,"pid_100_luid_5_phys_0_eng_1",30);
            Gpu.Add(map,"pid_200_luid_5_phys_0_eng_1",50);
            Gpu.Add(map,"pid_100_luid_5_phys_0_eng_2",45);
            Assert(map.Count == 2 && map["luid_5_phys_0_eng_1"] == 80,"GPU engine aggregation");
            using (var monitor=new Monitor()) {
                monitor.Tick(); Thread.Sleep(500); monitor.Tick();
                Assert(monitor.Cpu>=0 && monitor.Cpu<=100 && monitor.Ram>0 && monitor.Ram<=100,"Windows CPU and RAM sampling");
                Console.WriteLine("GPU engine utilization (-1 means unavailable) "+monitor.GpuLoad);
            }
            using(var me=Process.GetCurrentProcess())
            using(var child=Process.Start(new ProcessStartInfo(me.MainModule.FileName,"--busy") {UseShellExecute=false,CreateNoWindow=true}))
            try {
                var app=new DesktopApp(child);
                bool elevated = new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator);
                bool denied = false;
                try { using (var h = app.Open()) { Assert(!h.IsInvalid,"valid test worker handle"); } }
                catch (InvalidOperationException) { denied=true; }
                Assert(elevated==denied,"production elevation check");
                double baseline=Measure(child);
                using (var leased=new Limit()) {
                    leased.ApplyWorker(app,20,child);
                    double limited=Measure(child);
                    leased.Release();
                    double restored=Measure(child);
                    Console.WriteLine("CPU percent baseline / limited / released: {0:F1} / {1:F1} / {2:F1}",baseline,limited,restored);
                    Assert(limited <= 32 && baseline > limited+10 && restored > limited+10,"CPU use falls and recovers under load");
                    leased.ApplyWorker(app,35,child);
                    using (var check=new RateJob(leased.JobName)) {
                        Assert(check.Read()==35 && leased.Healthy,"new rate uses live recovery process");
                        using (var guard=Process.GetProcessById(leased.GuardId)) {guard.Kill();guard.WaitForExit();}
                        Assert(!leased.Healthy,"loss of recovery process detectable");
                        leased.Release();
                        Assert(check.Read()==0,"owner can clear limit without recovery process");
                    }
                }
                using (var owner=Process.Start(new ProcessStartInfo(me.MainModule.FileName,"--owner "+child.Id) { UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true }))
                try {
                    string name=owner.StandardOutput.ReadLine();
                    Assert(name!=null && name.StartsWith(@"Local\PerfLimiter-"),"recovery process ready");
                    using (var check=new RateJob(name)) {
                        Assert(check.Read()==20,"temporary owner applied a cap");
                        owner.Kill();owner.WaitForExit();
                        for(int i=0;i<60 && check.Read()!=0;i++) Thread.Sleep(100);
                        Assert(check.Read()==0 && !child.HasExited,"guard restored CPU after abrupt owner exit");
                    }
                } finally { if (!owner.HasExited) owner.Kill();owner.WaitForExit(); }
            } finally { if (!child.HasExited) child.Kill(); child.WaitForExit(); }
        }
    }
}
