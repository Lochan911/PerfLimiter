# Overclock: what the switch does, and what it cannot do

**It is not a true overclock.** Apple Silicon's clock and voltage tables belong to Apple's signed firmware.
We know of no app or macOS setting that raises them, and PerfLimiter does not try. The switch puts a Mac into the
fastest state macOS allows and keeps it cooler, so it can hold its speed for longer under heavy load.

## What it changes

| Step | On Macs that have it | Otherwise |
|---|---|---|
| Energy mode | macOS High Power Mode (`pmset powermode 2`), for power adapter and battery | Low Power Mode is switched off |
| Fans (your choice in the warning) | Held at each fan's own maximum | Macs without a fan: nothing |
| PerfLimiter's own CPU and GPU limits, Optimize | Switched off | Switched off |

PerfLimiter asks the Mac what it offers (`pmset -g cap`, the fan controller, the chip's own frequency table) instead
of using a list of models. `plctl overclock info` prints the answer without changing anything.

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

OUR_RESULT

## Safety

- The warning comes first, every time. Nothing changes before you confirm it.
- Off, Quit, a crash of the app or an expired authorization restore the energy modes and the fans. It never comes
  back by itself, also not after a restart.
- It ends by itself when macOS reports critical thermal pressure.
- Fans at full speed are not handed back because of heat alone (macOS could not cool more). Any lower fixed speed
  still is, at 95 °C. A missing temperature reading always hands the fans back.
- macOS can still slow the chip down to protect it. PerfLimiter does not touch that protection.
