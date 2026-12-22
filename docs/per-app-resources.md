# Managing one app: what macOS allows, what PerfLimiter does

**Status: unreleased.** Nothing on this page is in the current download (2.3.0). It describes the source code under
*Unreleased* in the [changelog](../CHANGELOG.md). All measurements were made on one Mac: MacBook Pro M4 Max (Mac16,5,
48 GB, 16 logical processors), macOS 27.3.

## The short version

| You want | What you get | Name in the app |
|---|---|---|
| Less CPU for one app | A real upper budget of CPU time, held approximately by short pauses | **CPU time · Budget** |
| Less memory for one app | A warning. macOS gives other programs no safe way to cap an app's memory | **Memory · Alert only** |
| Less GPU for one app | A reading where the driver reports it. A GPU limit always covers the whole Mac | **GPU activity · Estimate** |

Each app is independent of **Limit performance**, of the fans, GPU memory and Overclock, and of every other app.

## Units

- **Core equivalents** are CPU seconds used per second. 1.5 cores = 150 % CPU (as Activity Monitor counts) = 9.4 % of a Mac with 16 logical processors.
- A budget is an upper limit. It reserves nothing, chooses no kind of core and sets no clock speed. The smallest is 0.1 cores.
- Memory is the *footprint* macOS keeps for each process, the same figure Activity Monitor shows. MB is 1,000,000 bytes.
- GPU is milliseconds of GPU time per second. It isn't shown as a percentage, because the driver books it differently from Metal's own timing (see below).

## Capability matrix

| Feature | Scope | Support | How it was checked | Limits you should know |
|---|---|---|---|---|
| List of running apps, CPU and memory | Your apps and their helpers | Public macOS calls, no administrator rights | A test program with a known load reads 0.998 of 1 core. 300 MB that a program really wrote reads 301.9 MB; the same memory untouched reads 1.8 MB | Programs of other users and of root can't be read. A sum with a missing part is shown with "≥" |
| CPU budget for one app | The app and every helper that runs from inside its own bundle, as one group | Approximate. Needs the helper | Three throwaway apps held at 0.5, 1.0 and 1.5 cores at once; two independent budgets released in both orders | Tight budgets cause stutter, long loads and broken audio. Use can pass the budget for a moment |
| Memory alert | One app | Works without the helper while PerfLimiter runs | State machine with simulated readings, and a throwaway app that really fills memory | It frees nothing. It needs notification permission to reach you outside the menu |
| GPU activity | Processes the driver lists | Estimate from an undocumented driver counter | Compared with Metal's own timing | See "GPU" below. Some apps are never listed; they show "–" |
| GPU limit for one app | – | **Not possible** | No control was found that names one process | Use the GPU slider for the whole Mac |
| Memory limit for one app | – | **Not offered** | macOS refuses it to ordinary programs. The kernel's limit is meant for system services, and going over it ends the process | Use the alert |

## What was tried and rejected

- **The kernel's own CPU percentage** (`proc_rlimit_control`) applies only to the calling process. On another process it answers "Operation not permitted", and the test process went on using a full core.
- **The kernel's memory limit** (`memorystatus_control`) is refused as well. Its purpose is ending processes, so it would lose people's work.
- **"Everything macOS holds the app responsible for" as the boundary.** On the test Mac that list also held programs that aren't part of the app, such as tools it had started from elsewhere. A budget must not reach those, so PerfLimiter counts only the processes that run from inside the app's own bundle, as the same user, and started no earlier than the app.
- **Injecting code, reading other apps' memory, kernel extensions, weakening SIP.** Not used and not needed.

## How the CPU budget works

1. **One scheduler** in the helper serves the Mac-wide limit and all app budgets. Every tenth of a second each group may run for a part of the time and is paused for the rest. Twice a second a planner sets that part from measured use.
2. **Helpers share one budget.** Ten renderers don't get ten budgets. A helper that starts later joins the same group. Two running copies of one app are told apart by who started what; a helper that can't be assigned is counted as unresolved and left alone. Shared macOS services that work for an app aren't counted.
3. **With Limit performance on,** an app keeps its own budget and the Mac-wide slider covers the remaining apps. If the Mac-wide budget is too small for all of them, every group is reduced by the same factor, and the app says "Also limited by Mac budget". A Mac-wide limit never raises an app's budget.
4. **Protected** and only shown: everything that belongs to macOS, Terminal, iTerm2, Activity Monitor, PerfLimiter itself, programs of root and of other users, and the apps on your never-slow-down list. The helper checks this itself and doesn't rely on the app.

## Safety

- **Written down first.** A process is named in `/Library/Application Support/PerfLimiter/throttled.json` (readable by root only) before it can be paused. The file holds process numbers and start times, not app names.
- **Only its own pauses.** PerfLimiter never resumes a process somebody else stopped. A process number that macOS has used again is not touched, because the start time is compared too.
- **A second program watches.** If the helper stops or hangs, the watchdog lets everything run.
- **Rules live in memory only.** They belong to one connection of the person logged in at the screen. They end on **Release**, **Quit & restore**, `plctl off`, when the time is up, when the app quits, or when PerfLimiter hasn't checked in for 15 seconds. They never return by themselves after a crash or a restart of the Mac.
- **Saved settings are only preferences.** *Use at launch* applies them when an app starts while PerfLimiter runs, and only if the app is signed by the same developer. After repeated helper crashes nothing starts by itself.
- **Release doesn't wait.** Ending a budget takes effect at once, even while the helper is busy with a fan.
- At most 16 budgets at a time, each at most 24 hours when a time is set.

## Measurements

Release build, ordinary user, throwaway apps made for this purpose (`scripts/lab/`). The tolerance was fixed before the
first run: the larger of 0.10 cores and 10 % of the budget.

| Test | Result |
|---|---|
| Three apps at once at 0.5, 1.0 and 1.5 cores, each wanting 3; 3 runs of 30 s after 5 s of warm-up | 0.500, 0.998 to 1.000 and 1.498 to 1.500 cores on average. In single seconds 0.47 to 0.54, 0.95 to 1.06 and 1.44 to 1.56 |
| Longest pause in those runs | 103, 82 and 68 ms |
| Work done in those runs, compared with no budget | 14, 30 and 47 % |
| Two budgets, 1.5 and 0.5; either one released first | The released app is back at full speed, the other stays at its budget (0.50 or 1.49) |
| A third app without a budget, meanwhile | 1.41 cores before and during, longest gap below 1 ms |
| Helpers join and leave at a budget of 1.0: 2, 5, then 3 workers | 1.02, 0.93, 1.03 cores |
| Ten small helpers at a budget of 1.0 | 1.00 cores |
| An idle app with a budget | Not slowed down |
| The limiter is killed while apps are paused (6 times) | Everything runs again after at most 4 ms |
| The limiter hangs (3 times) | Everything runs again after at most 1.56 s |
| The app disappears / stays silent | Released after 2 ms / 15.1 s |
| Release while the helper is busy for 4 s, as when it sets a fan | Released after 2 ms |
| Memory alert at 200 MB for 5 s; two helpers write 150 MB each | Reads 306 MB, warns once 5.0 s after the crossing and once more in a second round; memory stays at 306 MB and the app keeps running |

The CPU figures come from the test apps' own counters, not from PerfLimiter.

**The installed app with the installed root helper** (`scripts/lab/installed.py`, one run each, MacBook Pro M4 Max, macOS 27.3).
The app's own functions were called in the order a person would use them, on the same kind of throwaway apps:

| Test | Result |
|---|---|
| Budget of 1.5 cores on the first app | 1.53 cores |
| 0.5 cores on a second app as well | 1.52 and 0.50 cores |
| First app released | It returns to full speed, the second stays at 0.50 |
| Budget of 1.0 core with a time limit of 10 seconds | 1.02 cores, then it ends and the app says why |
| Memory alert at 200 MB | Shown in the app at 318 MB. macOS didn't show a notification, because they are switched off for PerfLimiter on this Mac |
| A third app without a budget, throughout | 0.44 to 0.45 cores |
| App killed, app quit, `plctl off`, each with two budgets held | Both apps back at full speed in the check that follows within 4 s, nothing left paused |
| **Limit performance** at CPU 10 % and GPU 30 % for 55 s, while two apps hold budgets of 0.5 and a third wants 4 cores | Before: 0.50, 0.50 and 4.0 cores. During: 0.33, 0.13 and 0.55, together below the Mac-wide 1.6 cores. After: full speed at once |

Most of these are averages over 5 to 21 seconds, so less exact than the table above. At CPU 10 % apps run on the efficiency cores
only, and one worker once waited 0.67 seconds: expect strong stutter at such a low level. The GPU power target was set to 21 W and
given back; it was not tested with a GPU load in this run.

**GPU reading against Metal's own timing.** One program using part of the GPU: 0.82 to 0.89 of Metal's figure. One
program filling it: 1.06. Two programs, each busy half of the time: 0.76 to 0.79. Two programs that both want the whole
GPU: 0.45 to 0.51, because Metal's timing then includes waiting for the other program. That's why the app says
"estimate" and shows no percentage.

**What it costs** (one or two runs of 45 seconds each, version 2.3.0 compared with this code; share of one core):

| | 2.3.0 | This code |
|---|---:|---:|
| Menu closed | 0.11 % | 0.04 to 0.07 % |
| Menu open | 1.67 % | 2.2 to 3.0 % |
| Apps window | – | 2.3 to 2.7 % |
| Apps window, one app chosen | – | 2.0 % |

This is the app alone, without the helper's own work while a budget is held.

## Not tested

- **Limit performance** with this helper at other levels, for longer, or with a GPU load.
- A crash or hang of the installed root helper itself. Those runs used the same code as an ordinary user.
- The delivery of a memory alert as a macOS notification.
- Sleep and wake, and switching between two logged-in users, with a budget on. Both have automatic tests with simulated events only.
- Efficiency-core confinement by the Mac-wide limit together with app budgets, on real apps.
- Any other Mac model or macOS version.
- A budget on Chrome or another real app. Real apps were only read, never paused, during development.

## Repeat the measurements

```bash
scripts/test.sh
```

```bash
swift build -c release
python3 scripts/lab/apps.py all
```

The lab makes its own small apps, limits only those, and works without the helper. It takes about ten minutes and
uses up to nine cores.

With PerfLimiter and its new helper installed, the app closed and Mac limits off, `python3 scripts/lab/installed.py steps`
(also `kill`, `quit`, `plctl`) runs the app's own self-test on the same small apps. `python3 scripts/lab/macwide.py` also switches
**Limit performance** on with the saved levels and slows the whole Mac for about a minute.
