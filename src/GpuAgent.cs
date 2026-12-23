// The NVIDIA power limit needs administrator rights. Only this small part gets them: a second copy of the program that
// knows two commands. It accepts nothing above the card's normal limit, and puts the earlier limit back when the app
// asks, ends or crashes. The driver also forgets the limit when the PC restarts.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.IO.Pipes;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text.RegularExpressions;
using System.Threading.Tasks;

namespace PerfLimiter
{
    internal static class GpuAgent
    {
        internal static int Main(string pipe)
        {
            if (!Regex.IsMatch(pipe, "^PerfLimiter-[0-9a-f]{32}$")) return 2;
            using var nv = Nvml.Open();
            using var p = new NamedPipeClientStream(".", pipe, PipeDirection.InOut, PipeOptions.None, TokenImpersonationLevel.Identification);
            try { p.Connect(8000); } catch (Exception e) when (e is TimeoutException or IOException or UnauthorizedAccessException) { return 1; }
            using var r = new StreamReader(p); using var w = new StreamWriter(p) { AutoFlush = true };
            return Serve(r, w, nv);
        }

        internal static int Serve(TextReader r, TextWriter w, INv nv)
        {
            var before = new Dictionary<string, (int Old, int Ours)>();
            string Restore()
            {
                string bad = null;
                foreach (var b in new Dictionary<string, (int Old, int Ours)>(before))
                {
                    var now = nv.Read().Find(x => x.Uuid == b.Key);
                    // Another tool changed it since: that choice stays.
                    if (now != null && now.Limit == b.Value.Ours && now.Limit != b.Value.Old && nv.SetLimit(b.Key, b.Value.Old) is { } e) bad = e; else before.Remove(b.Key);
                }
                return bad;
            }
            string Do(string line)
            {
                if (nv == null) return "The NVIDIA driver library is not available.";
                if (line == "restore") return Restore();
                var p = line.Split(' ');
                if (p.Length != 3 || p[0] != "set" || !int.TryParse(p[2], NumberStyles.None, CultureInfo.InvariantCulture, out int mw)) return "Unknown command.";
                var s = nv.Read().Find(x => x.Uuid == p[1]);
                if (s == null || s.Usual == 0) return "This card has no adjustable power limit.";
                if (mw < s.Min || mw > Math.Min(s.Usual, s.Max)) return "Outside the range the driver allows.";
                int old = before.TryGetValue(p[1], out var b) ? b.Old : s.Limit;
                before[p[1]] = (old, mw);
                string bad = nv.SetLimit(p[1], mw);
                if (bad == null && nv.Read().Find(x => x.Uuid == p[1])?.Limit != mw) bad = "The driver kept another limit.";
                if (bad != null) { before[p[1]] = (old, nv.Read().Find(x => x.Uuid == p[1])?.Limit ?? mw); Restore(); }
                return bad;
            }
            try { while (r.ReadLine() is { } line) { string bad = Do(line); w.WriteLine(bad == null ? "ok" : "no " + bad); w.Flush(); } }
            catch (IOException) { }
            return nv == null || Restore() == null ? 0 : 3;
        }
    }

    // The app's side of it.
    internal sealed class GpuLimit : IDisposable
    {
        NamedPipeServerStream pipe; StreamReader reader; StreamWriter writer;
        internal string Uuid { get; private set; } internal int Milliwatts { get; private set; }
        internal bool On => Milliwatts > 0;

        /// Null when done, otherwise the reason. Windows asks for administrator rights the first time.
        internal string Set(string uuid, int milliwatts)
        {
            if (pipe == null && Start() is { } no) return no;
            if (Ask("set " + uuid + " " + milliwatts.ToString(CultureInfo.InvariantCulture)) is { } bad) return bad;
            Uuid = uuid; Milliwatts = milliwatts; return null;
        }
        string Start()
        {
            string name = "PerfLimiter-" + Guid.NewGuid().ToString("N");
            var who = new PipeSecurity();
            using (var me = WindowsIdentity.GetCurrent()) who.AddAccessRule(new PipeAccessRule(me.User, PipeAccessRights.FullControl, AccessControlType.Allow));
            pipe = new NamedPipeServerStream(name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous, 1024, 1024, who);
            try
            {
                using var agent = Process.Start(new ProcessStartInfo(Processes.OwnPath, "--gpu-agent " + name) { UseShellExecute = true, Verb = "runas", WindowStyle = ProcessWindowStyle.Hidden });
                var wait = pipe.WaitForConnectionAsync();
                if (!wait.Wait(12000)) { Close(); return "The administrator part did not start."; }
            }
            catch (Win32Exception e) { Close(); return e.NativeErrorCode == 1223 ? "You declined the administrator request. Nothing was changed." : e.Message; }
            catch (AggregateException) { Close(); return "The administrator part did not start."; }
            reader = new StreamReader(pipe); writer = new StreamWriter(pipe) { AutoFlush = true };
            return null;
        }
        string Ask(string line)
        {
            try
            {
                writer.WriteLine(line); var a = Task.Run(() => reader.ReadLine());
                if (a.Wait(8000) && a.Result != null) return a.Result == "ok" ? null : a.Result.StartsWith("no ", StringComparison.Ordinal) ? a.Result.Substring(3) : "Unclear answer.";
            }
            catch (IOException) { } catch (AggregateException) { } catch (ObjectDisposedException) { }
            Close(); return "The administrator part ended. It puts the earlier limit back by itself.";
        }
        internal string Release()
        {
            if (pipe == null) return null;
            string bad = Ask("restore"); if (bad == null) Close();
            return bad;
        }
        void Close() { Milliwatts = 0; Uuid = null; pipe?.Dispose(); pipe = null; }
        public void Dispose() { Release(); Close(); }
    }
}
