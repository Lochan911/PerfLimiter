# Contributing to PerfLimiter

Thanks for helping. A few notes keep things smooth. Everyone taking part follows the
[Code of Conduct](CODE_OF_CONDUCT.md).

## Build and test

```bash
swift build                      # debug build of every target
scripts/build-app.sh             # release build of build/PerfLimiter.app
scripts/build-app.sh --install   # …and copy it to /Applications
scripts/verify.sh                # measure 100 / 50 / 10 % (needs the helper installed)
```

The Command Line Tools alone are enough. Xcode is not required.

## Results from other Macs

Results from Macs other than the M4 Max are the most useful contribution. Open a
[**Results from my Mac**](../../issues/new?template=mac_results.yml) issue with the output of
`plctl chip`, the output of `scripts/verify.sh`, and your macOS version.

## Ground rules

- **No sliders that only pretend.** Every control must have a measurable effect, and its label must say whether it is real, approximate or read-only.
- **Never leave a Mac throttled.** Any new limit must be undone by `plctl off`, by `releaseAll`, on SIGTERM and by the watchdog.
- **Keep the helper small.** It runs as root, so a new privileged action needs a clear reason and input validation.
- Match the existing style: Swift 6 toolchain, Swift 5 language mode, no third-party dependencies.

## Pull requests

- Keep one change per pull request, and describe how you tested it. Include measurements if the change affects a limit.
- Update `CHANGELOG.md` under an "Unreleased" heading.
- CI must pass: it builds every target, builds the app bundle, checks its signature and checks
  the donation QR fingerprints.

## Releases

Maintainers bump `CFBundleShortVersionString` in `Resources/Info.plist`, move the
"Unreleased" notes in `CHANGELOG.md` under the new version, then push a `vX.Y.Z` tag.
The Release workflow builds the app, attaches the zip and its SHA-256, and publishes the notes.
