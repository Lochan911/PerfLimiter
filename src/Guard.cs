// The recovery process: a second copy of this program without a window. It runs only while something is changed.
//
// It holds its own handle to every CPU limit. The owner talks to it through a pipe. When the pipe closes without
// "end", the owner has died: the guard switches every limit off and puts the power plan back.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace PerfLimiter
{
    internal sealed class Guard : IDisposable
    {
        Process child; readonly HashSet<string> jobs = new();
        internal bool Alive { get { try { return child != null && !child.HasExited; } catch (InvalidOperationException) { return false; } } }
        internal int Id => Alive ? child.Id : 0;

        /// Starts the guard if needed and tells it about this limit. A limit may only be set after this has returned.
        internal void Protect(string job = null)
        {
            if (!Alive) Start();
            if (job != null && jobs.Add(job)) try { Ask("job " + job); } catch { jobs.Remove(job); throw; }
        }
        void Start()
        {
            Drop();
            child = Process.Start(new ProcessStartInfo(Processes.OwnPath, "--guard") { UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true });
            Ask("hello");
            foreach (string j in jobs) Ask("job " + j);
        }
        void Ask(string line)
        {
            try
            {
                child.StandardInput.WriteLine(line); child.StandardInput.Flush();
                var answer = Task.Run(() => child.StandardOutput.ReadLine());
                if (answer.Wait(6000) && answer.Result == "ok") return;
            }
            catch (IOException) { }
            catch (AggregateException) { }
            Drop();
            throw new InvalidOperationException("The recovery process could not start, so nothing was changed.");
        }
        void Drop()
        {
            if (child == null) return;
            try { if (!child.HasExited) child.Kill(); } catch (InvalidOperationException) { } catch (System.ComponentModel.Win32Exception) { }
            child.Dispose(); child = null;
        }
        /// Everything is back to normal: the guard may go.
        internal void End()
        {
            jobs.Clear();
            if (Alive) try { child.StandardInput.WriteLine("end"); child.StandardInput.Close(); child.WaitForExit(2000); } catch (IOException) { }
            Drop();
        }
        public void Dispose() => End();

        // ---- the guard itself
        internal static int Run()
        {
            var held = new List<RateJob>();
            // .NET starts this pipe with a byte order mark when the console or all of Windows uses UTF-8. This reader takes it off.
            using var orders = new StreamReader(Console.OpenStandardInput(), new System.Text.UTF8Encoding(false), true);
            while (orders.ReadLine() is { } line)
            {
                if (line == "end") return 0;
                bool ok = line == "hello";
                if (line.StartsWith("job ", StringComparison.Ordinal) && Regex.IsMatch(line, @"^job Local\\PerfLimiter-[0-9a-f]{32}$"))
                    try { held.Add(new RateJob(line.Substring(4))); ok = true; } catch (System.ComponentModel.Win32Exception) { }
                Console.Out.WriteLine(ok ? "ok" : "no"); Console.Out.Flush();
            }
            bool clear = false;
            for (int i = 0; i < 8 && !clear; i++)
            {
                if (i > 0) Thread.Sleep(250);
                clear = true;
                foreach (var j in held) try { j.Set(0); } catch (Exception) { clear = false; }
                try { clear &= PowerPlan.Restore(); } catch (Exception) { clear = false; }
            }
            return clear ? 0 : 3;
        }
    }
}
