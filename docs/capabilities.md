# What PerfLimiter can and cannot do

One table for the app, the website, the README and the command-line tool. If another page says
something different, this page is right and the other page is a bug.

"Checked on" means a real run on that hardware. Everything else is untested there, even where
the app offers the control.

## Controls

| Control | What it really does | How PerfLimiter knows it worked | Checked on | Limits you should know |
|---|---|---|---|---|
| **GPU power** | Sets the GPU driver's own power target in watts. The GPU lowers its clock to stay under it. | Reads the target back from the driver after every write. | Mac16,5 (M4 Max), macOS 27.3 | An undocumented driver property; a macOS update can remove it. On a Mac whose driver refuses it, the GPU slider is hidden and the GPU is shown read-only. The percentage is a share of a calibrated full-load power, not of speed. |
| **CPU %** | **Approximate.** A CPU-time budget: apps over their share are paused and resumed many times a second. There is no CPU clock or power cap a third-party app can set on Apple Silicon. | Measures total CPU use; it follows the slider. | Mac16,5, macOS 27.3 | Throttled apps stutter instead of running slower. At 10–20 % the whole Mac feels very slow. System processes and apps on the exclusion list are never paused. |
| **Efficiency cores** | Gives the throttled apps background priority, which keeps them on the efficiency cores. Only at low CPU levels, only for those apps. | Not read back per app. | Mac16,5, macOS 27.3 | It is a scheduling hint to macOS, not a hard rule. Cores cannot be switched off (the kernel refuses). |
| **Low Power Mode** | Switches the macOS energy mode (`pmset powermode`) for the current power source. One step, system-wide. | Reads the mode back. | Mac16,5, macOS 27.3 | If you change the mode yourself while PerfLimiter is on, PerfLimiter keeps your choice and does not put its own back. |
| **Fan speed** | **Auto (macOS) until you choose Custom.** Custom holds every fan at a fixed speed inside the range the Mac reports: one speed for all, or one per fan. It is its own control and works with or without the CPU and GPU limits. Fans are always held together, never one alone. | Reads each fan's mode and target back; watches temperature every few seconds while holding. | Mac16,5, macOS 27.3 (2 fans, 1350–5777 RPM), on the real fans: one speed, per-fan speeds, speed changes, range clamping, Auto, Off, expired authorization, helper restart, app quit and app crash. The temperature hand-backs and sleep/wake are tested with a simulated controller only. | Uses undocumented controller keys. Taking the fans takes about 10 s; a new speed is reached in 2–3 s. Handed back to macOS on Auto, Quit, crash, sleep, a hot chip, macOS thermal pressure, or when the temperature cannot be read; afterwards the fans stay on Auto until you choose Custom again. A low fixed speed makes the Mac run hotter. No temperature number is safe for every Mac. Which fan is left and which is right is not reported by this Mac. |
| **GPU memory** | Changes how much of the shared memory the GPU may use (a ceiling, not a reservation). Auto until you choose Custom. **It does not make memory faster.** | Reads the setting back. Settings → Check also starts a new program and asks what it gets. | Mac16,5 (48 GB), macOS 27.3 | An undocumented kernel setting. Only programs started after the change see it. If a model really fills a very large share, other apps can run short. See [ai-models.md](ai-models.md). |
| **Overclock** | macOS High Power Mode where the Mac offers it (otherwise Low Power Mode off), and if you want the fans at full speed and a higher GPU memory limit. **It does not raise Apple's top clocks or the memory speed.** | Energy mode, fan speed and memory limit are each read back. | Mac16,5, macOS 27.3 | Helps under long, heavy load, not in short bursts. See [overclock.md](overclock.md). |
| **Extra brightness** | Lets ordinary windows on an XDR screen use up to 1.6 times the normal signal, within the headroom macOS reports. | Reads the colour table and the headroom back. The light itself was not measured with a meter. | Mac16,5, macOS 27.3 | More heat and power, HDR highlights clip, not compatible with f.lux. |
| **Display brightness ceiling** | **Experimental.** Lowers the built-in display to a ceiling; never raises it. | Reads brightness back. | Mac16,5, macOS 27.3 | Built-in display only. Any brightness change after that, yours or automatic, makes PerfLimiter let go. External displays are not changed. |
| **Optimize** | Eases the controls you ticked as the battery runs down. Off until you start it. | Each control it moves is checked as above. | Mac16,5, with a simulated battery level only | It does not predict battery life and promises no number of extra minutes. |
| **Neural Engine** | **Nothing.** macOS has no control for it. | — | — | Power is read; "activity" is an estimate from that power. |
| **Battery** | **Nothing is changed.** Health facts are read; the 70 % reminder is a notification. | — | Mac16,5 | PerfLimiter does not stop charging, set a charge limit, discharge or calibrate the battery. |
| **Memory, external GPUs, external displays, power accessories** | **Nothing.** Listed on the Hardware page, read-only. | — | Built-in hardware of Mac16,5 only | No external GPU or display has been tested. |

## One app at a time (unreleased)

In the source code, **not in the current download**. The feasibility study, the measurements and what is untested are in
[per-app-resources.md](per-app-resources.md).

| Control | What it really does | How PerfLimiter knows it worked | Checked on | Limits you should know |
|---|---|---|---|---|
| **CPU time for one app** | **Approximate.** An upper budget of CPU time for an app and the helpers inside its bundle, held by short pauses. Independent of **Limit performance** and of other apps. | Measures the group's CPU time and shows it next to the budget. | Mac16,5, macOS 27.3, on throwaway test apps, **without the installed helper** | Tight budgets cause stutter, long loads and broken audio. It reserves no core and sets no clock. Apps of macOS, Terminal, iTerm2 and Activity Monitor are protected. |
| **Memory alert for one app** | **A warning, nothing else.** It frees no memory and stops nothing. | Compares the app's memory with your number. | Mac16,5, macOS 27.3 | macOS gives other programs no safe way to cap an app's memory. |
| **GPU for one app** | **Nothing is limited.** GPU time is shown where the driver reports it. | – | Mac16,5, macOS 27.3 | An estimate from an undocumented counter. The GPU slider always covers the whole Mac. |

## Words the app uses for the state of a control

| Word | Meaning |
|---|---|
| **Requested** | The value you (or Optimize) asked for. |
| **Applied and verified** | The value PerfLimiter wrote **and then read back** from the Mac. A value that could not be read back is not shown as applied. |
| **Original** | What the Mac had before PerfLimiter touched it. This is what Off puts back. |
| **Managed by macOS** | PerfLimiter is not changing this control. |
| **You changed it — left alone** | You, or another app, changed the setting while PerfLimiter was on. PerfLimiter keeps your value and no longer manages that control. |
| **Restore pending** | Putting the original back failed or could not be confirmed. The app shows Retry and "Leave it as it is"; the helper also retries by itself. |
| **≈** in front of a number | An estimate, not a measurement (CPU power on Macs where macOS does not report it; Neural Engine activity). |
| **—** | The Mac does not report this value. |

## Readings

| Reading | Source | Kind |
|---|---|---|
| CPU use, per core | macOS kernel counters | Measured |
| GPU use | GPU driver statistics | Measured |
| GPU, Neural Engine power | macOS energy counters | Measured |
| CPU power | Apple's `powermetrics` through the helper; without the helper, chip power minus GPU and Neural Engine | Measured with the helper, **estimated** (≈) without |
| Chip temperature | Temperature sensors of the chip (average and hottest) | Measured; "—" when no sensor answers |
| Whole-Mac power, fan speed | System management controller | Measured, where the Mac has them |
| Neural Engine activity | Neural Engine power divided by its highest seen power | **Estimated** |
| Battery health | macOS battery data | As reported by macOS |
| CPU and memory per app (unreleased) | macOS process accounting, added up over the app's own processes | Measured; "≥" when a part could not be read |
| GPU time per app (unreleased) | GPU driver's counter per process | **Estimated**; "–" when not reported |

## Compatibility

| Mac | Status |
|---|---|
| MacBook Pro M4 Max (Mac16,5), macOS 27.3 | Every control above was run on this Mac. |
| Other Apple Silicon Macs (M1–M5), macOS 14 or later | **Not tested.** The app adapts to what the Mac reports and hides controls the hardware refuses, but no result has been measured on them. Names and controllers that differ on Ultra, M5 and M5 Pro/Max are handled from what other open-source monitors document, and tested with simulated Macs only. **Settings → Check** tests every control on your Mac in about a minute. |
| Intel Macs | Not supported. |

## Not tested at all, on any Mac

Sleep and wake with limits on · a real restart with "resume after restart" on · the hot-chip fan
hand-back on a truly hot chip (only simulated) · external displays and GPUs · more than one user
logged in at once · app budgets with the installed helper, across sleep, or on real apps (unreleased).

## What PerfLimiter itself costs

See `scripts/measure-overhead.sh` and the measurements in the changelog. CPU-power readings come
from Apple's `powermetrics`, which the helper runs while the app is open; its cost is counted
separately there.
