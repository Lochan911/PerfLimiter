// Where the app keeps its few files, and how it writes them.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;

namespace PerfLimiter
{
    internal static class Data
    {
        // Tests point this at a folder of their own.
        internal static readonly string Folder = Environment.GetEnvironmentVariable("PERFLIMITER_DATA") is { Length: > 3 } own ? own
            : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PerfLimiter");
        internal static string File(string name) => Path.Combine(Folder, name);

        // The whole file or none of it, and on the disk before the change it describes is made.
        internal static void Write(string name, IEnumerable<string> lines)
        {
            Directory.CreateDirectory(Folder);
            string path = File(name), next = path + ".new";
            using (var f = new FileStream(next, FileMode.Create, FileAccess.Write, FileShare.None))
            {
                byte[] all = new UTF8Encoding(false).GetBytes(string.Join("\n", lines) + "\n");
                f.Write(all, 0, all.Length); f.Flush(true);
            }
            if (System.IO.File.Exists(path)) System.IO.File.Replace(next, path, null); else System.IO.File.Move(next, path);
        }
        internal static string[] Read(string name)
        {
            try { return System.IO.File.ReadAllLines(File(name)); }
            catch (IOException) { return new string[0]; }
            catch (UnauthorizedAccessException) { return new string[0]; }
        }
        internal static void Delete(string name) { try { System.IO.File.Delete(File(name)); } catch (DirectoryNotFoundException) { } }
        internal static bool Exists(string name) => System.IO.File.Exists(File(name));
    }

    // Plain "name=value" lines. Unknown lines from a newer version are kept.
    internal sealed class Settings
    {
        const string Name = "settings.txt";
        readonly Dictionary<string, string> all = new(StringComparer.Ordinal);
        internal List<string> Rules = new();
        internal Settings()
        {
            foreach (string line in Data.Read(Name))
            {
                int i = line.IndexOf('=');
                if (i <= 0) continue;
                if (line.StartsWith("app=", StringComparison.Ordinal)) Rules.Add(line.Substring(4)); else all[line.Substring(0, i)] = line.Substring(i + 1);
            }
        }
        internal string this[string key] { get => all.TryGetValue(key, out var v) ? v : ""; set { if (this[key] == value) return; all[key] = value; Save(); } }
        internal bool Is(string key, bool usual = false) => this[key] is { Length: > 0 } v ? v == "1" : usual;
        internal void Set(string key, bool on) => this[key] = on ? "1" : "0";
        internal int Number(string key, int usual, int low, int high) =>
            int.TryParse(this[key], NumberStyles.Integer, CultureInfo.InvariantCulture, out int n) ? Math.Max(low, Math.Min(high, n)) : usual;
        internal void Save()
        {
            var lines = new List<string>();
            foreach (var p in all) lines.Add(p.Key + "=" + p.Value);
            foreach (string r in Rules) lines.Add("app=" + r);
            try { Data.Write(Name, lines); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
    }
}
