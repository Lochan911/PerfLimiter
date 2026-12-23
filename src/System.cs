// Start with Windows, and looking for a newer version. Both are off until the person switches them on.
using System;
using System.Collections.Generic;
using System.Net;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using Microsoft.Win32;

namespace PerfLimiter
{
    internal static class Startup
    {
        const string Key = @"Software\Microsoft\Windows\CurrentVersion\Run", Allowed = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run", Name = "PerfLimiter";
        static string Command => "\"" + Processes.OwnPath + "\" --tray";
        internal static bool On
        {
            get { using var k = Registry.CurrentUser.OpenSubKey(Key); return string.Equals(k?.GetValue(Name) as string, Command, StringComparison.OrdinalIgnoreCase) && !Off; }
            set { using var k = Registry.CurrentUser.CreateSubKey(Key); if (value) { k.SetValue(Name, Command); using var a = Registry.CurrentUser.OpenSubKey(Allowed, true); a?.DeleteValue(Name, false); } else k.DeleteValue(Name, false); }
        }
        // Switched off in Task Manager or in the Windows settings.
        static bool Off { get { using var a = Registry.CurrentUser.OpenSubKey(Allowed); return a?.GetValue(Name) is byte[] { Length: > 0 } b && (b[0] & 1) == 1; } }
    }

    internal static class Updates
    {
        internal const string Repo = "OpenIteration/PerfLimiter", Page = "https://github.com/" + Repo + "/releases/tag/windows-";
        // One request to GitHub without any detail about this PC. Nothing is ever downloaded or started by itself.
        internal static string Newer(string mine, string json = null)
        {
            if (json == null)
            {
                ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
                using var c = new WebClient(); c.Headers[HttpRequestHeader.UserAgent] = "PerfLimiter-Windows"; c.Headers[HttpRequestHeader.Accept] = "application/vnd.github+json";
                json = c.DownloadString("https://api.github.com/repos/" + Repo + "/releases?per_page=40");
            }
            string best = null;
            foreach (var o in new JavaScriptSerializer { MaxJsonLength = 1 << 23 }.Deserialize<List<Dictionary<string, object>>>(json))
                if (o.TryGetValue("tag_name", out var t) && t is string tag && Regex.Match(tag, @"^windows-(\d{1,4}\.\d{1,4}\.\d{1,4}(-preview\.\d{1,4})?)$") is { Success: true } m && !(o.TryGetValue("draft", out var d) && d is true)
                    && Compare(m.Groups[1].Value, best ?? mine) > 0) best = m.Groups[1].Value;
            return best;
        }
        internal static int Compare(string a, string b)
        {
            (Version V, int P) Parse(string s) { var m = Regex.Match(s, @"^(\d+\.\d+\.\d+)(?:-preview\.(\d+))?"); return m.Success ? (new Version(m.Groups[1].Value), m.Groups[2].Success ? int.Parse(m.Groups[2].Value) : int.MaxValue) : (new Version(0, 0, 0), 0); }
            var x = Parse(a); var y = Parse(b); int c = x.V.CompareTo(y.V); return c != 0 ? c : x.P.CompareTo(y.P);
        }
    }
}
