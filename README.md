# PerfLimiter

[![Build](https://github.com/Lochan911/PerfLimiter/actions/workflows/build.yml/badge.svg)](https://github.com/Lochan911/PerfLimiter/actions/workflows/build.yml)
[![Latest release](https://img.shields.io/github/v/release/Lochan911/PerfLimiter)](https://github.com/Lochan911/PerfLimiter/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014%2B%20·%20Apple%20Silicon-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6-orange)

A menu-bar app for Apple Silicon Macs that limits how hard the CPU and GPU run, from 0 % to
100 % in 10 % steps. It also shows live CPU, GPU and Neural Engine usage, power, clocks,
temperature, memory, fans and battery. One switch, **Limit performance**, turns every limit off
again and hands control back to macOS.

Built and tested on a MacBook Pro M4 Max (16 CPU cores: 12 performance and 4 efficiency;
40-core GPU) running macOS 27.3. Other M-series Macs are supported but have not been measured.

<p align="center">
  <img src="docs/images/popover.png" width="320" alt="PerfLimiter menu-bar window: limit switch, CPU and GPU sliders, live usage and power graphs">
  &nbsp;&nbsp;
  <img src="docs/images/settings-monitor.png" width="460" alt="Monitor tab: detected chip, usage and power history">
</p>
<p align="center"><sub>Real screenshots from an M4 Max with limits off, rendered by the app itself
(<code>PERFLIMITER_SNAPSHOT_DIR=docs/images build/PerfLimiter.app/Contents/MacOS/PerfLimiter</code>).</sub></p>

**Contents:** [Measured results](#measured-results) · [What is real](#what-is-real-and-what-is-approximate) ·
[Install](#install) · [Other M-series Macs](#other-m-series-macs-m1--m5) · [Monitoring](#monitoring) ·
[How the helper works](#how-the-helper-works) · [Uninstall](#uninstall) · [Contributing](#contributing)

## Measured results

Stress load (16-thread CPU loop, Metal matrix multiply). Power figures come from `powermetrics`.

| Setting | CPU busy | CPU speed | GPU power | GPU speed |
|---|---|---|---|---|
| No limit | 100 % | 5,300 Mops/s | 65–69 W | 2,380 GFLOP/s |
| CPU 50 % | 52 % | 2,150 Mops/s | — | — |
| CPU 10 % | 13 % | 120 Mops/s | — | — |
| GPU 50 % | — | — | 35.9 W (cap 35 W) | 1,890 GFLOP/s |
| GPU 10 % | — | — | 7.1 W (cap 7 W) | 640 GFLOP/s |
| Linked 50 % | 49 % | 2,130 Mops/s | 8 W (cap 35 W) | 690 GFLOP/s |
| Turned off | 100 % | 5,470 Mops/s | 52 W | 2,070 GFLOP/s |

The GPU cap holds within about 1 W. After the helper restarts (the same path as a reboot), the
saved limit comes back by itself. Run `scripts/verify.sh` to repeat these tests on your Mac.

## What is real and what is approximate

| Control | Kind | How it works |
|---|---|---|
| **GPU limit** | **Real** | A firmware power target on the GPU driver (`AGXAccelerator` ← `{SetMaxGPUAbsolutePower: true, AbsoluteTarget: mW}`). The GPU lowers its clock to stay at the target. *N %* = *N %* of the calibrated full-load GPU power (default: about 1.7 W per GPU core; **Calibrate** measures it). 0 % = 1 W floor. 100 % = `-1000` (no limit). |
| **CPU: Low Power Mode** | **Real**, single step | `pmset powermode 1` at CPU levels ≤ 50 % (you can change the threshold). It lowers clocks across the whole system. Your previous setting is restored afterwards. |
| **CPU: efficiency cores** | **Real** (only for the throttled apps) | At ≤ 30 % the throttled apps get Darwin background priority, which keeps them on the 4 efficiency cores. |
| **CPU: budget** | **Approximate** | Apple Silicon has no CPU clock or power cap that a third-party app can set. The CPU level is enforced as a CPU-time budget (*N %* of all cores). Apps that use more than their share are paused (SIGSTOP) and resumed (SIGCONT) within every 100 ms slice, the same way `cputhrottle` works. Total CPU usage follows the slider. Throttled apps stutter instead of running at a lower clock. |
| **Neural Engine (NPU)** | **Read-only** | macOS offers no limit for the Neural Engine. Its power and an estimated activity level are shown only. |

Tested and **not possible** on this Mac:
- CPU core offlining (`cpuctl offline`): the kernel refuses it (`processor_exit failed`), even as root.
- The CLPC power-target API (`PerformanceControlKit` `setPowerTarget:toTargetWatts:`): refused even as root. It needs an Apple-only entitlement.

## Requirements

- A Mac with Apple Silicon (M1 or later). Intel Macs are not supported.
- macOS 14 Sonoma or later.
- An administrator account, to install the helper once.

## Install

### Download

1. Download **`PerfLimiter-<version>.dmg`** from the [latest release](../../releases/latest).
2. Open it and drag **PerfLimiter** into **Applications**.
3. PerfLimiter isn't notarized by Apple (that needs a paid developer account), so macOS blocks it
   the first time. Open it once, click **Done**, then go to **System Settings → Privacy & Security**
   and click **Open Anyway**. Or run once:

   ```bash
   xattr -dr com.apple.quarantine /Applications/PerfLimiter.app
   ```

The release also has a `.zip` with the same app. Each file has a `.sha256` next to it, so you can
check a download with `shasum -a 256 -c PerfLimiter-<version>.dmg.sha256`.

### Build from source

Needs the Xcode Command Line Tools (`xcode-select --install`) with Swift 6.

```bash
git clone https://github.com/Lochan911/PerfLimiter.git
cd PerfLimiter
scripts/build-app.sh --install      # builds build/PerfLimiter.app and copies it to /Applications
open /Applications/PerfLimiter.app
```

### First run

Click the gauge icon in the menu bar, then **Install Helper…**. macOS asks for your
administrator password **once**. After that the app never asks again.

`plctl`, a command-line client, is installed to `/usr/local/bin/plctl` along with the helper:

```bash
plctl status                       # what is requested and what is applied
plctl set --cpu 50 --gpu 30        # separate levels
plctl set --link --cpu 40          # one level for everything
plctl off                          # let macOS manage
plctl watch 10 --helper            # live usage / power / clocks / temperature
plctl pm                           # one powermetrics sample, taken by the helper as root
plctl chip                         # what this Mac has and which controls exist
plctl restart                      # restart the helper exactly as a reboot does (limits come back)
```

## Other M-series Macs (M1 – M5)

Nothing is hard-coded to the M4 Max. At launch PerfLimiter reads the chip name, performance and
efficiency core counts (`hw.perflevel0/1`), the GPU core count and driver class (`AGXAccelerator*`),
whether a Neural Engine exists, and which SMC power sensors and fans exist. Then:

- **GPU slider** appears only if the GPU driver accepts a power target; otherwise the GPU is shown read-only.
- **GPU 100 %** starts at about 1.7 W per GPU core (68 W for 40 cores, 14 W for 8 cores). **Calibrate** measures the real value.
- **Neural Engine** card appears only if the Mac has one (read-only).
- **Frequency tables** fall back to the older device-tree key names used by M1/M2.
- **Fans, battery and whole-Mac power** appear only where the Mac has them (a MacBook Air has no fan).

Tested only on an M4 Max (macOS 27.3). On other chips the code adapts, but this has not been measured.

## Monitoring

- **Popover:** CPU, GPU and Neural Engine graphs. Chip temperature and chip power. Memory used and memory pressure. Fan speed. Whole-Mac power. Battery. The busiest apps.
- **Settings → Monitor:** this Mac's details and longer graphs.
- **Menu bar:** can show CPU % or CPU and GPU % while limits are off.

Power sources: GPU and Neural Engine power come from Apple's energy counters (IOReport). Chip and
whole-Mac power come from the SMC sensors `PHPC` and `PSTR`. On macOS 27 the CPU energy counter
reads 0 for every reader, root included. So while the app is open, the helper runs Apple's
`powermetrics` (CPU sampler only, once a second, in 30-sample batches that stop within 30 s after
the app closes) and shows its CPU power. Without the helper, CPU power is an estimate marked "≈"
(chip power − GPU − Neural Engine − the chip's idle level). It is shown only while the GPU is idle,
because under GPU load the chip sensor also counts GPU power-delivery losses (measured: 50 W
estimate vs 24 W real).

## Buy me a beer

Settings → Support (or **Buy me a beer** in the popover) uses the same design as DENBOX-AI:

- **Crypto:** 9 options, BTC by default. It shows the owner's QR code and address, and the supporter pays from their own wallet. A code is shown only if the picture's SHA-256 matches `Resources/donate/wallets.json` **and** Apple's QR detector reads it back as exactly the listed address. "Copied" is shown only after the clipboard is read back and matches.
- **Card, Apple Pay and PayPal:** off until `Resources/donate/payment-links.json` exists with the owner's own Stripe or PayPal link. Only `https://` links on buy.stripe.com, donate.stripe.com, www.paypal.com, paypal.me and www.paypal.me are accepted.
- The app never says a payment succeeded and never asks twice.

## Building with Xcode

The project is a Swift package. The build machine has only the Command Line Tools, so
`scripts/build-app.sh` uses `swift build`. Once Xcode is installed, the same package also
builds with:

```bash
xcodebuild -scheme PerfLimiter-Package -destination 'platform=macOS' -configuration Release build
```

## How the helper works

- `com.perflimiter.helper` is a LaunchDaemon (`/Library/LaunchDaemons/com.perflimiter.helper.plist`)
  that runs as root. The app and `plctl` talk to it over XPC (Mach service
  `com.perflimiter.helper`). It accepts only clients signed with the identifiers
  `com.perflimiter.app` or `com.perflimiter.plctl`.
- Your settings are saved in `/Library/Application Support/PerfLimiter/state.json`. They are
  re-applied **after a restart** (launchd starts the helper at boot) and **after waking from sleep**.
  Before sleep, every paused app is resumed.
- Every 5 s the helper re-applies the GPU cap and Low Power Mode if something else changed them.

### Failsafes (so the Mac is never left throttled)

1. **App crash**: if the app's XPC connection drops without the normal goodbye, the helper
   removes every limit (you can turn this off in Settings ▸ General).
2. **Helper crash or `kill -9`**: before pausing any app, the helper writes its PID to a journal.
   A separate watchdog process waits for the helper to exit and then resumes every journaled
   app. A restarted helper does the same before it does anything else.
3. **Crash loop**: if the helper restarts 4 times within 2 minutes, it enters safe mode and
   releases everything.
4. **SIGTERM** (shutdown, `launchctl bootout`, uninstall): the helper releases every live limit before it exits.
5. System processes, the window server, Finder, Dock and processes owned by root are never paused.

## Turning it off

Switch off **Limit performance** in the menu (or run `plctl off`). This:
- removes the GPU cap (writes `-1000`),
- restores Low Power Mode to the values it had before (per power source),
- resumes every paused app and clears background priority,
- stops the pause/resume loop.

## Uninstall

In the app: **Settings ▸ Helper ▸ Uninstall…** (one admin prompt), then quit the app and
delete `/Applications/PerfLimiter.app`.

Or from Terminal:

```bash
sudo scripts/uninstall.sh            # from the project folder
rm -rf /Applications/PerfLimiter.app
```

The script stops the daemon, which releases everything. It then runs the same restore again
from the saved state, and removes the plist, the helper, `plctl`, the state folder and the logs.

## Verify it yourself

```bash
scripts/verify.sh     # stress loads at 100 / 50 / 10 % for CPU, GPU and linked, then "off"
```

Logs: `/Library/Logs/PerfLimiter-helper.log`.

## Contributing

Bug reports and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) and the
[Code of Conduct](CODE_OF_CONDUCT.md). Results from other M-series Macs are especially useful:
open a [Results from my Mac](../../issues/new?template=mac_results.yml) issue. Questions go to
[Discussions](../../discussions). Report security problems privately as described in
[SECURITY.md](SECURITY.md).

Every push and pull request is built by CI; releases are built and checksummed by the
[Release workflow](.github/workflows/release.yml) from a version tag. See [CHANGELOG.md](CHANGELOG.md).

## Disclaimer

PerfLimiter uses undocumented Apple interfaces (the GPU driver's power target, IOReport, SMC).
A future macOS update may change or remove them; the app then shows the control as unavailable.
It never overclocks and never raises limits above what macOS allows. Use it at your own risk.

## License

[MIT](LICENSE) © 2026 Lochan911
