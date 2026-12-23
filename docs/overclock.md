# Sustained performance: what the switch does, and what it cannot do

This switch was called **Overclock** in earlier versions. `plctl overclock` still works as before.

**It doesn’t overclock anything.** Apple Silicon's clock and voltage tables belong to Apple's signed firmware.
We know of no app or macOS setting that raises them, and PerfLimiter does not try. The switch puts a Mac into the
fastest state macOS allows and keeps it cooler, so it can hold its speed for longer under heavy load.

## What it changes

| Step | On Macs that have it | Otherwise |
|---|---|---|
| Energy mode | macOS High Power Mode (`pmset powermode 2`), for power adapter and battery | Low Power Mode is switched off |
| Fans (an extra, off until you choose it) | Held at each fan's own maximum | Macs without a fan: nothing |
| PerfLimiter's own CPU and GPU limits, Optimize | Switched off | Switched off |
| GPU memory limit (an extra, off until you choose it) | Raised until it ends, for example from 37.4 to 40 GB on a 48 GB Mac | Macs with little memory: not offered |

PerfLimiter asks the Mac what it offers (`pmset -g cap`, the fan controller, the chip's own frequency table) instead
of using a list of models. `plctl performance info` prints the answer without changing anything.

## Which Macs have High Power Mode

According to [Apple](https://support.apple.com/en-us/101613) (page dated November 2026): MacBook Pro 2021 to 2023 with a
Max chip, MacBook Pro 2024 or later with a Pro or Max chip, Mac mini 2024 or later with a Pro chip, and Mac Studio
from 2026. On other Macs with fans, only the fan part can help. On a MacBook Air the switch can only make sure Low
Power Mode is off.

## Top clocks Apple built in

Highest performance-core clock per base chip, from
[Eclectic Light](https://eclecticlight.co/2026/04/13/cpu-core-frequencies-updated-for-all-current-apple-silicon-macs/):
M1 3.2 GHz, M2 3.7, M3 4.1, M4 4.5, M5 4.6 (its "S" cores). Variants differ; the warning shows the value read from your Mac.

## What to expect

The gain is in long, heavy work, not in short bursts. In
[Notebookcheck's test of an M5 Max](https://www.notebookcheck.net/Did-Apple-reduce-the-performance-of-the-M5-Max-via-software-update-Yes-and-no.1376940.0.html)
High Power Mode kept about 98 % of the speed in a 20-minute stress test, Automatic about 87 %, and peak scores were
almost the same. On an older macOS version the same Mac showed no meaningful difference.

### Our own measurement: a small gain, a much cooler chip

MacBook Pro, M4 Max (40-core GPU), macOS 27.3, on the power adapter. Synthetic full load on CPU and GPU together
(`plbench both`), 4 minutes per run with 2.5 minutes of rest between them. Order: normal, Sustained performance with full fans, normal. Averages of minutes 2 to 4:

| | Normal (two runs) | Sustained performance, full fans |
|---|---|---|
| GPU speed (GFLOP/s) | 1949 and 1950 | 1991 (**about 2 % more**) |
| CPU speed (Mops/s) | 5444 and 5399 | 5443 (no difference beyond the spread) |
| Chip temperature | 71 and 72 °C | 60 °C (**about 11 °C less**) |
| Chip power | 100 W and 100 W | 100 W |
| Whole Mac power | 122 W and 122 W | 125 W |

This Mac is already close to its best in normal mode for the first minutes. One Mac, one synthetic test, one run with the switch on: games, AI models,
longer jobs, a warm room or a Mac that cools worse can give another result. If you do not need every last percent or
a cooler chip, you do not need this switch.

## GPU memory is a limit, not a speed

Nothing in macOS changes how fast the memory runs; Apple fixes that. What can change is how much of it the GPU may use:
the undocumented kernel setting `iogpu.wired_limit_mb`, where 0 means macOS decides. PerfLimiter always leaves at least
8 GB (or 15 % where that is more) for macOS and apps, never replaces a value somebody else set, and puts 0 back when
Sustained performance ends. It matters only for work that does not fit otherwise, such as very large AI models. If such a model really
fills the memory, other apps can run short. Since 2.3 GPU memory is also a control of its own, with a size you choose; see [ai-models.md](ai-models.md).
A size you chose there stays when Sustained performance starts and ends. Only programs started after the change see the new limit (checked: a new program saw 40960 MB instead
of 38338), so open the AI app after switching it on.

## Safety

- The warning comes first, every time. Nothing changes before you confirm it.
- Off, Quit, a crash of the app or an expired authorization restore the energy modes and the fans. It never comes
  back by itself, also not after a restart.
- It ends by itself when macOS reports critical thermal pressure.
- Fans at full speed are not handed back because of heat alone (macOS could not cool more). Any lower fixed speed
  still is, at 95 °C. A missing temperature reading always hands the fans back.
- macOS can still slow the chip down to protect it. PerfLimiter does not touch that protection.

# Extra brightness (its own switch)

XDR screens keep part of their brightness for HDR video. With this switch, ordinary windows use up to 1.6 times the
normal signal level, and never more than the headroom macOS reports at that moment. The method is the usual one for such
apps: a 2-point HDR window makes macOS raise the backlight, and a scaled colour table uses it. macOS keeps control of the panel and can
take the brightness back at any time.

- The warning comes first here too: eyes, heat, power, clipped HDR highlights, wrong colours.
- A checkbox, ticked by default, sets the normal brightness to maximum first, through the same undocumented calls the
  brightness keys use. The earlier value comes back afterwards unless it was changed in between.
- It ends by itself when macOS reports serious heat, on sleep, when displays change, and at 20 % battery or less.
- macOS drops the colour table when PerfLimiter ends, also after a crash.
- It does not work together with other apps that change the colour table, such as f.lux.
- It is offered only where the built-in screen reports more than twice its normal brightness as possible.
