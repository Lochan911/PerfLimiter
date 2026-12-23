# Compatibility of PerfLimiter for Windows 0.2.0-preview.1

**Tested** means that the feature ran in the automated tests of this version and its effect was measured or read back. **Simulated** means that only the logic was tested, without the hardware. **Untested** means that the code exists and nobody has tried it on such a PC yet. If you try one, the report on the page This PC is the best thing to [send](https://github.com/OpenIteration/PerfLimiter/issues/new).

## Windows

| System | State |
| --- | --- |
| Windows 11 Enterprise 25H2, build 26200 | Tested on a virtual Arm machine, where Windows runs this x64 program through its emulation |
| Windows Server 2025, build 26100 (same base as Windows 11 24H2) | Tested, virtual machine |
| Windows Server 2022, build 20348 | Tested, virtual machine |
| Windows 11 on a physical Intel or AMD PC | **Untested** |
| Windows 10, version 1903 to 22H2 | **Untested.** Built for it; no test machine was available |
| 32-bit Windows, Windows 10 before 1903 | Not supported |

## Hardware

| Part | What PerfLimiter does | State |
| --- | --- | --- |
| Intel and AMD processors | Use, speed, limit for apps | Tested on virtual Xeon and EPYC machines |
| | Limit for the whole processor, boost off, profiles | Tested that Windows takes and returns every value. **The effect on speed and heat is untested**, because virtual machines ignore these settings. “Check the effect” measures it on your PC |
| Processor power | Read, if Windows reports the energy meter | Untested |
| Processor temperature | Not available without a driver. A thermal zone of the firmware is shown under that name, if there is one | Untested |
| Any graphics card | Load, video memory, temperature, power share, fan speed: whatever its Windows driver reports | Adding up of the counters tested with example values. Untested on a real card |
| NVIDIA | Power in watts, and a power limit from the card’s minimum up to its normal limit, if the driver allows it. Many laptops don’t | **Simulated** |
| AMD Radeon, Intel graphics | Readings only. No power limit in this version | Untested |
| Battery | Charge, power, health, capacity, cycles, if the battery reports them | Untested. PCs without a battery: tested |
| Fans | No control. Windows has no general way, and a wrong write could harm cooling | Not offered |
| Battery charge limit | No control. The app names the maker’s own tool | Not offered |
| Overclocking, voltage, temperature limits | Never touched | Not offered |

## Situations

| Situation | State |
| --- | --- |
| Quit, second start, `--quit` from the installer | Tested |
| PerfLimiter crashes with an app limit or a profile on | Tested: the app limit is gone within half a second, the power plan within a few seconds |
| PerfLimiter and its recovery process both stop, as in a power cut | Tested: restored by the entry for the next sign-in |
| Sign-out, restart, shut down | Tested with the messages Windows sends to every window. No real restart |
| Another program changes the power plan in the meantime | Tested: that choice stays |
| Sleep and wake | **Untested** |
| Several screens, 125% to 200% scaling | **Untested.** Built for it; the test machines have one screen at 100% |
| High contrast themes | **Untested** |
| Games with anti-cheat software | **Untested.** Don’t limit such a game: its anti-cheat may object |
