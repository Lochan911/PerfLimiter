**Unsigned Windows x64 preview** for Intel and AMD PCs. Targets Windows 10 and 11 with .NET Framework 4.8 or later.

Download **PerfLimiter-Windows-0.1.0-preview.1-x64.zip** and the matching SHA-256 file. Verify the checksum, extract the ZIP, and open PerfLimiter.exe as a standard user. Leave Windows protections enabled. If you cannot confirm the source, do not run it.

- Monitor CPU, RAM, battery or AC power, and GPU engine activity when available.
- Select a desktop process and set a 5–95% CPU group cap. New children may share it. Existing sibling processes stay separate. Lower caps can slow work.
- Set a working set alert. Minimize to keep monitoring in the tray. Release the limit or close to quit.
- Job membership can last until the selected app exits. Restart that app and its children if both PerfLimiter and its recovery process stop unexpectedly.
- No fan, GPU power, overclocking or charging controls.

Tested automatically on Windows Server 2025, including load and crash recovery tests. Physical Windows 10 and 11 PCs remain unverified. See [instructions and source](https://github.com/OpenIteration/PerfLimiter/tree/windows) for details. [Mac downloads remain separate](https://github.com/OpenIteration/PerfLimiter/releases/latest).
