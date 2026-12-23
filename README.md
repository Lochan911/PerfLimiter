# PerfLimiter for Windows

Windows is developed and built separately on this branch. The default branch remains the [Mac app](https://github.com/OpenIteration/PerfLimiter/tree/main). Do not merge the Windows tree into main.

## Developer checks

On x64 Windows with .NET Framework 4.8, run `powershell -NoProfile -File .\check.ps1` in this folder. This builds with the system C# compiler, then tests Windows Job Object CPU rate controls against a short-lived test worker. No third-party libraries, driver installation or administrator account are required. No external user applications are touched by the tests.
