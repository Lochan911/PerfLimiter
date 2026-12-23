# PerfLimiter for Windows

A free, portable Windows tray utility for checking resource use and setting a CPU cap on one desktop application group. This is **0.1.0-preview.1**, an unsigned first preview for x64 PCs. The [Mac version](https://github.com/OpenIteration/PerfLimiter/tree/main) is a separate product build. This branch stays independent of main.

[Windows website](https://perflimiter-windows.silkentuna256.chatgpt.site/) · [Windows preview and SHA-256](https://github.com/OpenIteration/PerfLimiter/releases/tag/windows-0.1.0-preview.1) · [Report an issue](https://github.com/OpenIteration/PerfLimiter/issues/new)

## Try it

1. Use a 64-bit Intel or AMD PC with Windows 10 or 11 and .NET Framework 4.8 or later. No driver installation, service or administrator account is required.
2. Download the ZIP and its .sha256 file from the Windows preview above. In PowerShell, run `Get-FileHash .\PerfLimiter-Windows-0.1.0-preview.1-x64.zip -Algorithm SHA256` and compare with the published value. This checks file integrity. The program has no publisher signature. SmartScreen may warn you. Leave Windows protections enabled. If you cannot verify or trust the download, do not run it.
3. Extract the ZIP and open **PerfLimiter.exe**. Monitoring begins with limits off. The dashboard shows CPU, busiest GPU engine when available, RAM and power source. History stays in memory for up to one minute. A missing reading displays as N/A.
4. Open a desktop app and press **Refresh**. Select its process by name and PID. The lower CPU and working set readings belong to that one process. To get a local memory warning, enter a threshold in MB and check **Memory alert**. Windows notification settings can suppress alerts.
5. To limit CPU, choose 5–95% and select **Apply CPU limit**. Confirm the process. **Release limit** removes the cap. Minimize keeps PerfLimiter in the tray. Click the tray gauge to reopen it or right-click for release and quit. Closing the window releases the cap and quits. To uninstall, close it and remove the extracted folder.

## What the limit means

Windows enforces a hard cap on a job object. The percentage refers to CPU capacity available to the group across processors. A single-threaded task may already be below the selected share. A parent job can further restrict available CPU. Short samples can differ from the setting. A lower limit can slow a task.

Only one group can be limited at a time. A newly started child can inherit the group. Already running browser subprocesses and other existing siblings are outside this cap. CPU and RAM figures for the selected process do not include its children. Windows keeps job membership until process exit even after the rate is disabled. This can affect software with its own job policies. Start with a noncritical app. Avoid protected games and anti-cheat software.

PerfLimiter checks process identity and rejects itself, selected shell processes, critical processes, elevated targets and other users. System policy or an existing job may prevent assignment. A separate recovery process runs only while a cap is being prepared or in use. It tries to clear the rate if the app exits unexpectedly. It never ends the target. If both PerfLimiter processes stop together, or Windows refuses a reset, save your work and restart the affected application and its children. No power plan or startup settings are changed.

GPU readings depend on Windows performance counters and the graphics driver. The Windows preview does not set GPU wattage, fan speed, clock speeds, charge limits or GPU memory. No telemetry, account, network access or automatic updater. Windows ARM64 and 32-bit systems are outside this preview.

## Build and test

On x64 Windows with .NET Framework 4.8 use Windows PowerShell to run `.\build.ps1` from the repository root. The portable executable is in `out`. The system C# compiler uses only framework and Windows components.

Run `.\check.ps1` to compile both configurations, exercise rate controls and recovery on disposable child processes, measure CPU use before, during and after limiting, test monitor sampling and render the dashboard. The checks also launch and close the shipping executable, verify single-instance behavior, package the ZIP and calculate its checksum. The CPU fixture briefly uses all available cores on small machines. On an elevated CI runner, tests first confirm rejection of elevated targets, then pass their own worker handle to a test-only entry point. The production executable excludes this entry point.

Automated checks run on a hosted Windows Server 2025 machine. Physical Windows 10/11 PCs, multiple display scales, laptop sleep, individual graphics drivers and specific games still need testing. This release makes no battery-life or frame-rate promises.

[Windows job objects](https://learn.microsoft.com/windows/win32/procthread/job-objects) · [CPU rate controls](https://learn.microsoft.com/windows/win32/api/winnt/ns-winnt-jobobject_cpu_rate_control_information) · [MIT license](LICENSE)
