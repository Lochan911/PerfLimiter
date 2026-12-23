<p align="center">
  <img src="docs/images/banner.png" width="860" alt="PerfLimiter: Your Mac. Your Performance. Your Control. Menu-bar CPU and GPU limiter for Apple Silicon">
</p>

<p align="center"><b>A free, open-source menu-bar app that limits GPU power (experimental), limits CPU usage approximately
and monitors Apple Silicon performance, with one switch back to macOS. Tested on one Mac: MacBook Pro M4 Max.</b></p>

<p align="center">
  <a href="https://github.com/OpenIteration/PerfLimiter/releases/latest"><img alt="Download for macOS" src="https://img.shields.io/badge/Download_for_macOS-DMG-111?style=for-the-badge&logo=apple"></a>
</p>

<p align="center">
  <a href="https://github.com/OpenIteration/PerfLimiter/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/OpenIteration/PerfLimiter"></a>
  <a href="https://github.com/OpenIteration/PerfLimiter/releases"><img alt="Release file downloads" src="https://img.shields.io/github/downloads/OpenIteration/PerfLimiter/total?label=release%20downloads"></a>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/License-MIT-blue.svg"></a>
  <a href="#buy-me-a-beer"><img alt="Buy me a beer" src="https://img.shields.io/badge/Buy_me_a_beer-🍺-f5a623"></a>
  <a href="https://github.com/OpenIteration/PerfLimiter/actions/workflows/build.yml"><img alt="Build" src="https://github.com/OpenIteration/PerfLimiter/actions/workflows/build.yml/badge.svg"></a>
  <img alt="macOS 14+ on Apple Silicon" src="https://img.shields.io/badge/macOS_14+-Apple_Silicon-lightgrey">
</p>

<p align="center"><a href="https://openiteration.github.io/PerfLimiter/">Website</a> ·
<a href="docs/benchmarks.md">Benchmarks</a> · <a href="#install">Install</a> · <a href="#troubleshooting">Troubleshooting</a> ·
<a href="SECURITY.md">Security</a> · <a href="CHANGELOG.md">Changelog</a></p>

<p align="center">
  <img src="docs/images/demo.gif" width="720" alt="Demo: GPU at full load uses 67 W; with PerfLimiter at 50 % it uses 33 W and keeps 79 % of the speed; one switch hands control back to macOS">
</p>

## What it does

- **Limit GPU power (real, experimental):** set the GPU driver's own firmware power target from 0 % to 100 % in 10 % steps. It works only where the Mac's GPU driver accepts the target, and has been tested on one Mac (M4 Max).
- **Limit CPU usage (approximate):** a CPU-time budget, plus macOS Low Power Mode and efficiency-core confinement at lower levels.
- **One switch back to macOS:** **Limit performance** off gives back everything PerfLimiter changed, and failsafes give the limits back after a crash. A setting you change yourself is never overwritten.
- **Optimize (optional):** turns down the controls you tick (GPU limit, display brightness, Low Power Mode) step by step as the battery runs down. On battery only, and off until you start it.
- **Battery, history and hardware pages:** battery health facts, a 70 % charge reminder (a notification, not a charge limit), up to 7 days of local history, and a list of every device the Mac reports.
- **Fan speed:** Auto (macOS) or Custom: hold the fans at a speed you choose, one for all or one per fan, with or without the CPU and GPU limits. macOS takes the fans back on Quit, a crash, sleep, a hot chip (95 °C), macOS thermal pressure, or when the temperature cannot be read.
- **GPU memory for AI models:** choose how many GB the GPU may use, so a large language model fits completely. **Settings → AI models** estimates whether your model fits and sets the size with one click: [docs/ai-models.md](docs/ai-models.md).
- **Check this Mac:** one button tests every control for real on your Mac, measures the effect and tells you what works and what does not.
- **Sustained performance (optional, explains itself first; called Overclock before):** High Power Mode where macOS offers it. Full fan speed and a higher GPU memory limit for big AI models are extras you can add. It helps a Mac hold its speed under long, heavy load. Short tasks don't get faster: clocks and voltage stay with Apple. Details and sources: [docs/overclock.md](docs/overclock.md).
- **Extra brightness (optional, warns first):** on XDR screens, ordinary windows can use part of the brightness kept for HDR video.
- **Manage one app (new in 2.4.0):** see every running app, give one a CPU-time budget, or get a warning when its memory use rises. Other apps are left alone: [docs/per-app-resources.md](docs/per-app-resources.md).
- **Monitor everything:** CPU, GPU and Neural Engine usage and power, clocks, temperature, chip and whole-Mac power, memory pressure, fans, battery and the busiest apps.
- **Honest about what's real:** the Neural Engine is read-only because macOS has no control for it, and every control says whether it is real or approximate.

## Measured results

MacBook Pro M4 Max (40-core GPU), macOS 27.3, mean of 2 runs. Full method, CPU results and limitations are in
**[docs/benchmarks.md](docs/benchmarks.md)**.

| Workload | Limits off | GPU 50 % | GPU 30 % |
|---|---:|---:|---:|
| **Synthetic GPU load:** GPU power | 67.1 W | 33.4 W (−50 %) | 20.1 W (−70 %) |
| Synthetic GPU load: throughput | 2,382 GFLOP/s | 1,883 (79 % kept) | 1,474 (62 % kept) |
| Synthetic GPU load: work per joule | 35.5 GFLOP/J | 56.4 (+59 %) | 73.3 (+107 %) |
| **Local LLM (35B MoE, 4-bit MLX):** generation | 138.7 tok/s | 136.7 tok/s | 132.9 tok/s (−4 %) |
| Local LLM: chip power | 86.0 W | 81.7 W | 66.2 W (−23 %) |
| Local LLM: tokens per joule | 1.61 | 1.67 | 2.01 (+25 %) |

Synthetic throughput isn't game FPS, and lower power isn't proportionally longer battery life. In these runs average GPU power was
1 to 3 W below the cap under the steady synthetic load, and 1 to 3.5 W above it during the LLM runs. These figures were
measured with version 1.1.0.

<p align="center">
  <img src="docs/images/popover.png" width="300" alt="PerfLimiter menu-bar window: limit switch, CPU and GPU sliders, live usage and power graphs">
  &nbsp;&nbsp;
  <img src="docs/images/settings-monitor.png" width="440" alt="Monitor tab: detected chip, usage and power history">
</p>
<p align="center"><sub>Real screenshots from version 1.1, rendered by the app itself
(<code>PERFLIMITER_SNAPSHOT_DIR=&lt;dir&gt; PerfLimiter.app/Contents/MacOS/PerfLimiter</code>).</sub></p>

## What is real and what is approximate

The full table, with what was checked on which Mac and what each word in the app means, is in [docs/capabilities.md](docs/capabilities.md).

| Control | Kind | How it works |
|---|---|---|
| **GPU limit** | **Real**, experimental | A firmware power target on the GPU driver (`AGXAccelerator` ← `{SetMaxGPUAbsolutePower: true, AbsoluteTarget: mW}`). The GPU lowers its clock to stay at the target. *N %* = *N %* of the calibrated full-load GPU power (default: about 1.7 W per GPU core; **Calibrate** measures it). 0 % = 1 W floor. 100 % = `-1000` (no limit). The driver property is undocumented and has been tested on one Mac (Mac16,5); where the driver does not accept it, the GPU is shown read-only. |
| **CPU: Low Power Mode** | **Real**, single step | `pmset powermode 1` at CPU levels ≤ 50 % (you can change the threshold). It lowers clocks across the whole system. Your previous setting is restored afterwards. |
| **CPU: efficiency cores** | **Real** (only for the throttled apps) | At ≤ 30 % the throttled apps get Darwin background priority, which keeps them on the efficiency cores. |
| **CPU: budget** | **Approximate** | Apple Silicon has no CPU clock or power cap that a third-party app can set. The CPU level is enforced as a CPU-time budget (*N %* of all cores). Apps that use more than their share are paused (SIGSTOP) and resumed (SIGCONT) within every 100 ms slice, the same way `cputhrottle` works. Total CPU usage follows the slider. Throttled apps stutter instead of running at a lower clock. |
| **Fan speed** | **Real**, one Mac tested | A fixed speed per fan through the SMC (unlock, forced mode, target), clamped to the range the Mac reports and read back. It is its own control: **Custom** holds the speed with or without **Limit performance**, and **Auto** gives the fans back. Both fans are always held together. Tested on the real fans of one Mac (Mac16,5): taking the fans takes about 10 s (macOS needs that long to let go), a new speed is reached in 2 to 3 s, the hand-back takes about 3 s. It starts only when the chip temperature can be read and is below 85 °C, and hands the fans back at 95 °C, on macOS thermal pressure, before sleep, on Quit or a crash, or if the temperature can no longer be read; after a hand-back the fans stay on Auto until you choose Custom again (also after a restart). Those temperature rules are tested with a simulated controller, not on a hot chip. The numbers are PerfLimiter's own conservative limits, not a safety guarantee for any Mac. The SMC keys are undocumented; if a Mac's controller refuses, PerfLimiter says so and leaves the fans with macOS. |
| **GPU memory** | **Real**, one Mac tested | The kernel setting `iogpu.wired_limit_mb` (undocumented): a ceiling for the memory the GPU may use, not a reservation and not a speed. Programs started afterwards see it. Given back on Auto, Quit or a crash. |
| **Sustained performance** (was Overclock) | **Real**, one Mac tested | `pmset powermode 2` where `pmset -g cap` lists High Power Mode, otherwise Low Power Mode off; optionally the fans at their own maximum and a higher `iogpu.wired_limit_mb` (undocumented). Clocks and voltages are Apple's and stay as they are. Everything is given back on Off, Quit, a crash or critical heat. |
| **Extra brightness** | **Real**, one Mac tested | HDR content in a tiny window plus a scaled colour table, never above the headroom macOS reports. XDR screens only. |
| **Display brightness ceiling** | **Experimental** | Built-in display only, through Apple's private DisplayServices. Any later brightness change, yours or automatic, makes PerfLimiter let go. |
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
git clone https://github.com/OpenIteration/PerfLimiter.git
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
plctl restart                      # restart the helper exactly as a reboot does
plctl fans                         # fan speeds and range (read-only)
plctl fan 3000                     # hold every fan at 3000 RPM (the CPU and GPU limits are not touched)
plctl fan 2400,3600                # one speed per fan
plctl fan auto                     # give the fans back to macOS
plctl gpu-memory 40                # let the GPU use up to 40 GB (auto = macOS decides, info = what is possible)
plctl battery                      # charge, capacity, cycles, condition (read-only)
```

## Other M-series Macs (M1 – M5)

The app does not assume an M4 Max. At launch PerfLimiter reads the chip name, performance and
efficiency core counts (`hw.perflevel0/1`), the GPU core count and driver class (`AGXAccelerator*`),
whether a Neural Engine exists, and which SMC power sensors and fans exist. Then:

- **GPU slider** appears only if the GPU driver accepts a power target; otherwise the GPU is shown read-only.
- **GPU 100 %** starts at about 1.7 W per GPU core (68 W for 40 cores, 14 W for 8 cores). **Calibrate** measures the real value.
- **Neural Engine** card appears only if the Mac has one (read-only).
- **Names that differ between chips** are handled: the two halves of an Ultra, the core kinds of the M5 family, clock tables in Hz or kHz, the M5 fan controller, and the other name of the Low Power setting. This follows what the open-source projects [macmon](https://github.com/vladkens/macmon) and [Stats](https://github.com/exelban/stats) document and is tested with simulated Macs, not on real ones.
- **GPU memory** sizes follow the memory of your Mac.
- **Fans, battery and whole-Mac power** appear only where the Mac has them (a MacBook Air has no fan).

| Mac | Status |
|---|---|
| M4 Max, macOS 27.3 | **Measured** (all results above) |
| Other M1 – M5 chips, macOS 14 or later | **Not tested.** The app adapts to the hardware it finds, but nothing has been run or measured on these Macs yet. Press **Settings → Check → Check now** to see what works on yours, and please [share the result](../../issues/new?template=mac_results.yml). |
| Intel Macs | Not supported |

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

PerfLimiter is free and open source, and every feature is included. If it makes your Mac experience better,
consider supporting its development. It's entirely optional and never unlocks anything.

Open **Buy me a beer** in the menu-bar window or go to **Settings → Support**. Pick $3, $5, $10, $25 or your own
amount, then:

- **Send cryptocurrency:** pick a coin and network to get the QR code and address, an estimated amount (CoinGecko
  price with its age), **Copy address**, and **Open in wallet** where a standard exists (BIP-21, EIP-681, Solana Pay).
  The lowest fees are USDC on Solana or ETH on Base.
- **I don't have crypto:** a short beginner guide to buying from a well-known provider (Coinbase, or MoonPay for
  $20 and up) and sending it from there, with each provider's real minimums and fees.

How it stays safe:

- Addresses come only from [`Resources/donate/wallets.json`](Resources/donate/wallets.json). An address is shown
  only if its network is in an explicit list, the address passes that network's checksum, the QR picture's SHA-256
  matches, and Apple's QR detector reads the picture back as exactly that address. A wallet that fails is turned
  off on its own, and the others keep working. `plwallets` runs these checks in CI and before every release.
- "Copied" appears only after the clipboard is read back. Nothing is sent automatically: you confirm the payment
  in your own wallet, and the app never claims a payment went through.
- PerfLimiter never prompts for tips. You can hide the button for good in **Settings → General**.
- USDC on Stellar is paused until that account is activated on the Stellar network.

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
- Your settings are saved in `/Library/Application Support/PerfLimiter/state.json`. After a
  restart the limits stay off unless you switch on **Resume limits after a normal restart**
  (Settings → General). Before sleep, every paused app is resumed.
- Every change goes through one coordinator that records the original value, reads the change
  back and, on Off, restores only what PerfLimiter still owns. If you change a managed setting
  yourself, PerfLimiter stops managing it and says so. See [docs/control-core.md](docs/control-core.md).
- The helper manages only while the app or `plctl` checks in; otherwise it releases everything.

### Failsafes (against a Mac left throttled)

1. **App quit or crash**: when the app goes away, the helper gives back every limit.
2. **Helper crash or `kill -9`**: before pausing any app, the helper writes its PID to a journal.
   A separate watchdog process waits for the helper to exit and then resumes every journaled
   app. A restarted helper does the same before it does anything else.
3. **Crash loop**: if the helper restarts 4 times within 2 minutes, it enters safe mode and
   releases everything.
4. **SIGTERM** (shutdown, `launchctl bootout`, uninstall): the helper releases its live limits before it exits. One
   exception: if **Resume limits after a normal restart** is on and limits are still on when the helper stops, Low Power
   Mode and a fixed fan speed are left in place for the next start.

Not covered: a sudden power loss can leave Low Power Mode changed until the helper next starts. If the helper and its
watchdog are killed at the same moment, a paused app stays paused until macOS restarts the helper.
5. System processes, the window server, Finder, Dock and processes owned by root are never paused.

## Turning it off

Switch off **Limit performance** in the menu. This:
- removes the GPU cap (writes `-1000`),
- restores Low Power Mode to the values it had before (per power source), unless you changed it yourself meanwhile,
- puts the display brightness back,
- resumes every paused app and clears background priority,
- stops the pause/resume loop.

The fans are their own control (since 2.1): a fixed speed you chose under **Fans → Custom** stays when the
limits are switched off, and the panel and the menu bar keep showing it. Choose **Fans → Auto** to give the
fans back. **Quit & restore** and `plctl off` give back everything at once, the fans included.

## Troubleshooting

| Problem | Fix |
|---|---|
| "PerfLimiter can't be opened" on first launch | It isn't notarized. Go to **System Settings → Privacy & Security** and click **Open Anyway**, or run `xattr -dr com.apple.quarantine /Applications/PerfLimiter.app`. |
| Sliders are greyed out | Install the helper: menu-bar window → **Install Helper…** (one administrator password). |
| "Helper update available" | A new version changed the helper. Click **Update Helper…** (one password). |
| The Mac feels slow and you're not sure why | Switch **Limit performance** off, or run `plctl off`. The CPU and GPU return to macOS. |
| The fans stay at one speed | **Fans** is on **Custom**. Choose **Auto**, or run `plctl fan auto`. |
| An app stutters | That's how the approximate CPU limit works (pause/resume). Raise the CPU level or turn limits off. |
| The whole Mac is very slow at CPU 10–20 % | Expected: that level leaves apps a small share of the CPU. Use 40 % or more for normal work, or limit only the GPU (unlink the sliders). |
| GPU slider missing | This Mac's GPU driver doesn't accept a power target, so the GPU is shown read-only. |
| Something else | Check `/Library/Logs/PerfLimiter-helper.log` and open a [bug report](../../issues/new?template=bug_report.yml). |

### Why the helper needs administrator rights

Setting the GPU power target, switching Low Power Mode, holding the fans at a fixed speed (since 2.0) and pausing other
users' apps all need root. The helper does only those things plus reading `powermetrics`, runs no commands sent by clients, and clamps every level. See
[SECURITY.md](SECURITY.md) for exactly what it can do and the known limitation of ad-hoc signing.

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
scripts/verify.sh          # quick check: 100 / 50 / 10 % for CPU, GPU and linked, then "off", plus a restart test
scripts/benchmark.sh all   # the numbers in docs/benchmarks.md (2 runs per setting)
scripts/llm-benchmark.py --url http://127.0.0.1:8000/v1 --model <id>   # any local OpenAI-compatible LLM server
swift run -c release plwallets Resources/donate                         # wallet and QR checks
```

Logs: `/Library/Logs/PerfLimiter-helper.log`.

## Contributing

Bug reports and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) and the
[Code of Conduct](CODE_OF_CONDUCT.md). Results from other M-series Macs are especially useful (Settings → Check, one button):
open a [Results from my Mac](../../issues/new?template=mac_results.yml) issue. Questions go to
[Discussions](../../discussions). Report security problems privately as described in
[SECURITY.md](SECURITY.md).

Every push and pull request is built by CI; releases are built and checksummed by the
[Release workflow](.github/workflows/release.yml) from a version tag. See [CHANGELOG.md](CHANGELOG.md).

## Disclaimer

PerfLimiter uses undocumented Apple interfaces (the GPU driver's power target, IOReport, SMC).
A future macOS update may change or remove them; the app then shows the control as unavailable.
It cannot push the chip past Apple's own top clocks. Optional controls do go beyond macOS's defaults. Two are behind
a warning: **Sustained performance** (High Power Mode, and if you choose them full fan speed and a higher GPU memory limit) and **Extra brightness**. A GPU memory size above macOS's own is a third, and the app warns when little is left. Use it at your own risk.

## License

[MIT](LICENSE) © 2026 Lochan911
