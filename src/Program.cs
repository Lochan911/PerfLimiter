using System;
using System.Threading;
using System.Windows.Forms;
using System.Reflection;
using System.Runtime.InteropServices;

[assembly: AssemblyTitle("PerfLimiter for Windows")]
[assembly: AssemblyProduct("PerfLimiter")]
[assembly: AssemblyCompany("OpenIteration")]
[assembly: AssemblyDescription("Windows CPU budgets and performance monitor")]
[assembly: AssemblyVersion("0.1.0.0")]
[assembly: AssemblyFileVersion("0.1.0.0")]
[assembly: AssemblyInformationalVersion("0.1.0-preview.1")]
[assembly: ComVisible(false)]

namespace PerfLimiter
{
    internal static class Program
    {
        [STAThread]
        static int Main(string[] args)
        {
            if (args.Length != 0) return args[0]=="--watch" ? Limit.Watch(args) : 2;
            bool first;
            using (var show = new EventWaitHandle(false,EventResetMode.AutoReset,@"Local\PerfLimiter.Wake.v1",out first)) {
                if (!first) { show.Set(); return 0; }
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.SetUnhandledExceptionMode(UnhandledExceptionMode.ThrowException);
                using (var main = new Dashboard(show)) {
                    try { Application.Run(main); }
                    finally { main.Cleanup(); }
                }
                return 0;
            }
        }
    }
}
