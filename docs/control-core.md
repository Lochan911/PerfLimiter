# How PerfLimiter changes — and gives back — your settings

Status: development branch `feature/control-core`. Not released. Version 1.1.0 does not contain this.

## The promise

After **Off**, nothing PerfLimiter wrote is still in force, except items it explicitly lists
as "Restore pending". A setting you changed yourself is never overwritten.

## How it is kept

One component, the *coordinator* (`Sources/PerfLimiterCore`), is the only code allowed to
change a setting. The menu, the settings window, `plctl`, wake-from-sleep and helper restarts
all go through it.

1. **Sessions.** Turning PerfLimiter on opens a session with a number. Off ends it. A request
   that carries an old number is ignored; a write that was already on its way when you
   pressed Off is undone the moment it lands.
2. **The original is read once**, before the first write, and kept until the control is released.
3. **Written down first.** A record (what it was, what is wanted) is saved before the hardware
   is touched, so a crash can be repaired at the next start.
4. **Read back.** A change counts only after a fresh, independent read shows it.
5. **Ownership before restore.** If the value no longer equals what PerfLimiter wrote, you (or
   something else) changed it: it is left alone and the app says so.
6. **No silent all-clear.** A restore that cannot be verified stays listed as pending, with
   Retry and "Leave it as it is".

## Controls on this branch

| Control | Kind | How | Original captured as |
|---|---|---|---|
| GPU power cap | experimental | AGX driver power target (undocumented) | "managed by macOS" |
| Energy mode, power adapter | direct | `pmset -c powermode` | 0 / 1 / 2 as found |
| Energy mode, battery | direct | `pmset -b powermode` | 0 / 1 / 2 as found |
| Display brightness ceiling | experimental | DisplayServices (undocumented) | brightness in % |
| CPU time budget | approximate | pause/resume of heavy apps, self-expiring via watchdog | — (nothing persistent) |

Behaviour that changed from 1.1.0:

- Low Power Mode is no longer forced back on if you switch it off yourself.
- Off no longer overwrites an energy mode you chose while PerfLimiter was on.
- Quitting the app always restores ("Quit & restore"). Limits no longer outlive the app.
- Limits come back after a restart only if you switch on **Resume limits after a normal
  restart** (off by default), and never after Off, a crash, or an unfinished restore.
- The helper stops managing by itself if no app or CLI checks in (time-limited authorization).

## Limits of what this can promise

- A hard power loss can leave an energy-mode change in place until the helper next starts.
- The GPU driver does not echo the cap back while the GPU is busy (it reports its own moving
  budget), so the cap is verified at write time and then kept alive; "observed GPU watts" is
  the evidence that it holds.
- The brightness control cannot read whether auto-brightness is on. Any later change of
  brightness — yours or automatic — makes PerfLimiter let go rather than guess.
- If both the helper and its watchdog are killed at the same instant, a paused app stays
  paused until the helper is started again by launchd (normally within seconds). No recovery
  time is promised for that case.

## Try it

```bash
scripts/test.sh
```

```bash
.build/release/plctl selftest
```

`plctl brightness-check` runs the "your manual change wins" test on the real built-in display
(it dims by 10 points for a few seconds and puts the brightness back).
