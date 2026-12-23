# How PerfLimiter for Windows is tested

Every change runs `check.ps1 -Package` on three fresh virtual machines: Windows 11, Windows Server 2025 and Windows Server 2022. The run stops if one check fails. Nothing is skipped quietly: a part that a machine can’t do is printed as `SKIPPED`.

**[Results of this version](https://github.com/OpenIteration/PerfLimiter/actions/runs/RUNID)**: RESULT

## What is measured

- **App limits.** Three processes of one program load all processors. Their real processor time is read from Windows before, during and after the limit.

LIMITS
- **Crash.** The app is killed while a limit and a profile are on. The limited program must be back at full speed, and every value of the power plan must be what it was before. Then both PerfLimiter processes are killed, and the restore for the next sign-in has to do the same.
- **Power plan.** Fourteen values are compared before and after each profile. Windows’ own `powercfg` has to show the same limit.
- **NVIDIA.** A simulated card. Nothing above its normal limit, below its range or for an unknown card may ever be written, and the earlier limit has to come back, also when the app disappears.
- **Leaks.** 600 readings and 240 page changes. Memory and handles must not grow.
- **In the tray.** Processor time over 20 seconds: LOAD.
- **Interface.** The real windows on a real desktop: every page in dark and light, a name for screen readers on every control, no squeezed text, and what the buttons really do. The test takes pictures of it, and only counts one if the app is in front.
- **The shipped file.** The same `PerfLimiter.exe` that is in the ZIP and the installer: start, second start, `--quit`, kill, end of a Windows session.
- **The installer.** Installs for one person, updates over a running copy, uninstalls, and leaves Windows as it was.

## What is not tested

Physical PCs, Windows 10, graphics cards, batteries, sleep, several screens. The [compatibility list](COMPATIBILITY.md) has the details.

## The website

`tests/site.mjs` opens the [website source](../site) in Chrome as a visitor with Windows, a Mac and a phone, and with reduced motion. It checks the 3D instrument, every link and picture, that nothing downloads by itself, and that no request leaves the site.
