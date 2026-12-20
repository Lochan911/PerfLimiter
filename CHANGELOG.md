# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [1.0.1] — 2026-12-20

### Fixed
- The memory reading in the menu-bar window no longer wraps onto two lines on Macs with large RAM.

### Added
- Screenshots in the README, rendered from the real app by `PERFLIMITER_SNAPSHOT_DIR=<dir>`.
- Continuous integration: every push and pull request is built on a GitHub Apple Silicon runner,
  the bundle signature is checked, and the donation QR fingerprints are verified.
- **DMG installer:** open it and drag PerfLimiter into Applications (`scripts/make-dmg.sh`).
- Release automation: pushing a `vX.Y.Z` tag builds the app, attaches the DMG, the zip and their
  SHA-256 files, and takes the release notes from this file.
- Issue forms, a pull request template, a code of conduct, Dependabot for workflow actions,
  and an `.editorconfig`.

## [1.0.0] — 2026-12-20

First public release.

### Added
- **GPU limit (real):** firmware GPU power target from 0 % to 100 % in 10 % steps, with calibration of what 100 % means on your Mac.
- **CPU limit (approximate):** a CPU-time budget that pauses and resumes heavy apps in 100 ms slices, plus macOS Low Power Mode and efficiency-core confinement at lower levels.
- **Link CPU and GPU** to one slider, and a single **Limit performance** switch that restores everything to macOS.
- **Privileged helper:** a LaunchDaemon reached over XPC and installed with one administrator prompt. It reapplies limits after sleep and after restart.
- **Failsafes:** limits are released if the app crashes; a watchdog resumes paused apps if the helper dies; crash-loop safe mode; release on SIGTERM.
- **Monitoring:**
  - CPU, GPU and Neural Engine usage and power, clocks, chip temperature, chip and whole-Mac power.
  - Memory and memory pressure, fans, battery, and the busiest apps.
  - CPU power from `powermetrics` while the app is open.
- **Hardware detection** for M1–M5: core counts, GPU cores and driver, Neural Engine, sensors and fans. A control is shown read-only when the Mac lacks it.
- **`plctl` command-line tool:** `status`, `set`, `off`, `watch`, `pm`, `chip`, `restart`, `shutdown`.
- **`plbench` and `scripts/verify.sh`** to measure each level on your own Mac.
- **Buy me a beer:** crypto QR codes, shown only after a fingerprint check and a check that the QR reads back as exactly the listed address.

[1.0.1]: https://github.com/Lochan911/PerfLimiter/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/Lochan911/PerfLimiter/releases/tag/v1.0.0
