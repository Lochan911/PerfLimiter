# How PerfLimiter changes — and gives back — your settings

Status: released in version 2.0.0; fan handling changed in 2.1.0. Version 1.1.0 does not contain this.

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

## Controls

| Control | Kind | How | Original captured as |
|---|---|---|---|
| GPU power cap | experimental | AGX driver power target (undocumented) | "managed by macOS" |
| Energy mode, power adapter | direct | `pmset -c powermode` | 0 / 1 / 2 as found |
| Energy mode, battery | direct | `pmset -b powermode` | 0 / 1 / 2 as found |
| Display brightness ceiling | experimental | DisplayServices (undocumented) | brightness in % |
| Fan speed | direct (undocumented keys; tested on one Mac) | SMC unlock, forced mode and target; needs the helper; held with or without the limits | "managed by macOS" |
| GPU memory limit (its own control; also an extra of Sustained performance) | experimental | kernel setting `iogpu.wired_limit_mb` (undocumented) | MB as found, 0 = macOS decides |
| CPU time budget | approximate | pause/resume of heavy apps, self-expiring via watchdog | — (nothing persistent) |

Behaviour that changed from 1.1.0:

- Low Power Mode is no longer forced back on if you switch it off yourself.
- Off no longer overwrites an energy mode you chose while PerfLimiter was on.
- Quitting the app always restores ("Quit & restore"). Limits no longer outlive the app.
- Limits come back after a restart only if you switch on **Resume limits after a normal
  restart** (off by default), and never after Off, a crash, or an unfinished restore.
- The helper stops managing by itself if no app or CLI checks in (time-limited authorization).

## App budgets

App budgets are not settings of the Mac, so they don't go through the coordinator and have no original value to restore.
They have their own rules, for the same promise:

1. **One scheduler** (`ProcessLimiter`) pauses processes for the Mac-wide limit and for app budgets. Nothing else in the helper pauses anything.
2. **One record** (`HoldKeeper`): a process is written down before it can be paused, only PerfLimiter's own pauses are ended, and a process is recognised by number and start time.
3. **One list of rules** (`AppRuleBook`), in memory only. It belongs to one connection of the person at the screen, has a session number and a revision, and ends 15 seconds after the last sign of life. A list is accepted whole or refused whole.
4. **Limit performance off** ends the Mac-wide limits and leaves app budgets alone; the menu then says "Mac limits off · 2 app budgets". **Quit & restore**, `plctl off`, uninstalling and stopping the helper end both.
5. **Ending never waits.** Release goes straight to the scheduler, also while the helper is setting a fan.

Saved app settings are ordinary preferences of the app and hold no authorization. See [per-app-resources.md](per-app-resources.md).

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

## Battery, Optimize, reminder and history

**Battery page.** Read-only. Charge, maximum capacity, cycle count and the condition macOS
reports are shown as four separate facts. The cycle reference comes from a table bundled with
the app, built from Apple's published pages and matched by exact model identifier; an unlisted
Mac gets no reference number.

**Optimize.** Off until you press Start, with the controls you ticked (none on a fresh
install). It uses the same session and the same writers as manual limits, so Off ends it too.
Its requests are marked automatic: the helper will not take back a control you changed by hand
for an automatic request. Moving a PerfLimiter slider ends Optimize.

**Charge reminder.** "70 % reminder · Charging will continue." It is a notification, not a
charge limit: PerfLimiter does not stop charging, drain the battery or keep the Mac awake. It
notifies once when the charge rises to your level on the power adapter and arms again only
after the charge has dropped five points below it. Without notification permission it appears
only in the menu-bar panel.

**History.** One-second readings are kept in memory for 15 minutes; one summary line per minute
(minimum, mean, maximum and observed seconds) is appended to
`~/Library/Application Support/PerfLimiter/history.jsonl` every five minutes and at quit, and
dropped after the retention period you choose (1, 7 or 30 days; default 7). Time with no
readings — sleep, app closed — stays empty: nothing is interpolated, and watt-hours are added
up over observed seconds only. The file holds measurements and PerfLimiter's own event
sentences; no app names, window titles, addresses or device identifiers. You can export it as
CSV or delete it from the History page.

**Picture-rendering runs are read-only.** When the app is started only to render its pages to
PNG (`PERFLIMITER_SNAPSHOT_DIR`), every call that would change the helper, the display or the
history file is ignored.
