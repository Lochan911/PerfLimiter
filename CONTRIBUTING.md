# Contributing to PerfLimiter

Thanks for helping. A few notes keep things smooth.

## Build and test

```bash
swift build                      # debug build of every target
scripts/build-app.sh             # release build of build/PerfLimiter.app
scripts/build-app.sh --install   # …and copy it to /Applications
scripts/verify.sh                # measure 100 / 50 / 10 % (needs the helper installed)
```

The Command Line Tools alone are enough. Xcode is not required.

## Results from other Macs

Results from Macs other than the M4 Max are the most useful contribution. Open an issue with:

1. the output of `plctl chip`,
2. the output of `scripts/verify.sh`,
3. your macOS version.

## Ground rules

- **No sliders that only pretend.** Every control must have a measurable effect, and its label must say whether it is real, approximate or read-only.
- **Never leave a Mac throttled.** Any new limit must be undone by `plctl off`, by `releaseAll`, on SIGTERM and by the watchdog.
- **Keep the helper small.** It runs as root, so a new privileged action needs a clear reason and input validation.
- Match the existing style: Swift 6 toolchain, Swift 5 language mode, no third-party dependencies.

## Pull requests

- Keep one change per pull request, and describe how you tested it. Include measurements if the change affects a limit.
- Update `CHANGELOG.md` under an "Unreleased" heading.
