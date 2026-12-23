# PerfLimiter for Windows

See what your PC is doing, limit one app or the whole processor, and put everything back with one click. Free, open source, one small file. It lives next to the clock.

**Version 0.2.0-preview.1 is an unsigned preview.** It passed its automated tests on virtual machines with Windows 11, Windows Server 2025 and Windows Server 2022. It has not been tried on Windows 10 or on physical PCs yet. [What is tested and what isn’t](docs/COMPATIBILITY.md).

[Download](https://github.com/OpenIteration/PerfLimiter/releases/tag/windows-0.2.0-preview.1) · [Website](https://perflimiter-windows.silkentuna256.chatgpt.site/) · [Report a problem](https://github.com/OpenIteration/PerfLimiter/issues/new)

![The overview on Windows 11](docs/images/overview.png)

This branch is the Windows app. The [Mac app](https://github.com/OpenIteration/PerfLimiter/tree/main) is a separate program with its own code, builds and releases. The two branches are never merged.

## What it does

- **Watch:** CPU use and speed, graphics load and video memory, memory, battery. Temperature, power and fan speed where the PC reports them. Graphs for two minutes or one hour.
- **Limit one app:** a share from 5 to 95% for all processes of the app together. It can apply every time the app runs.
- **Limit the whole processor:** a maximum speed, and processor boost on or off. “Check the effect” measures the difference on your PC.
- **Profiles:** Balanced, Gaming, Local AI, Quiet, Power saving.
- **NVIDIA power limit:** between the card’s minimum and its normal limit, never above. So far tested only with a simulated card.
- **Battery:** health, charging power and capacity, if the battery reports them.
- **This PC:** a list of what works on this computer, and the reason if something doesn’t.

It never overclocks, controls no fans, sets no charge limit and installs no driver. Those need parts that differ for every maker. The app names your maker’s own tool instead.

## Install

Windows 11, or Windows 10 version 1903 and later, 64-bit Intel or AMD. Nothing else is needed.

- **Installer:** `PerfLimiter-Windows-0.2.0-preview.1-x64-Setup.exe` installs for you only and needs no administrator rights. Uninstall it in Windows Settings.
- **Portable:** extract `PerfLimiter-Windows-0.2.0-preview.1-x64.zip` and open `PerfLimiter.exe`. To remove it, quit, then delete the file and the folder `%LOCALAPPDATA%\PerfLimiter`.

The files have no publisher signature, because a certificate costs money. SmartScreen may warn you. Leave your Windows protections on. Check the download in PowerShell and compare the result with the `.sha256` file next to it:

```powershell
Get-FileHash .\PerfLimiter-Windows-0.2.0-preview.1-x64-Setup.exe
```

## How it puts things back

| What | How | When it ends |
| --- | --- | --- |
| Limit for one app | [Windows job object](https://learn.microsoft.com/windows/win32/api/winnt/ns-winnt-jobobject_cpu_rate_control_information) | Release, quit, or the app closes |
| Profiles, whole processor | Windows power plan | Release or quit |
| Keep awake (Local AI) | Windows power request | Release, quit, or a crash |
| NVIDIA power limit | NVIDIA’s driver library, in a separate administrator process | Release, quit, or a crash |

The original values are written to disk before the first change. While anything is changed, a second small process waits. If PerfLimiter crashes, it puts everything back. If both are gone, for example after a power cut, Windows runs the restore at your next sign-in. A setting that you or another program changed in the meantime is left alone.

Windows keeps an app in its job until the app closes. After a release the job has no limit and no effect.

## Privacy

No account, no tracking. The only network request is the update check. It is off until you switch it on, asks GitHub for the public list of versions once a day, and downloads nothing. Settings are in `%LOCALAPPDATA%\PerfLimiter`.

## Build

You need Windows and the [.NET SDK](https://dotnet.microsoft.com/download) 8 or later. There are no other dependencies.

```powershell
.\build.ps1            # out\PerfLimiter.exe
.\check.ps1            # all tests: about a minute of load, and the power plan changes for some seconds
.\check.ps1 -Package   # also the ZIP, the installer (Inno Setup 6) and the checksums. Installs and uninstalls PerfLimiter.
```

[How it is tested](docs/TESTING.md) · [Website source](site) · [MIT license](LICENSE)
