# Security policy

PerfLimiter installs a helper that runs as **root**, so security reports matter.

## Reporting a problem

Please do **not** open a public issue. Use GitHub's
[private vulnerability reporting](../../security/advisories/new) for this repository instead.
Include the steps to reproduce and the macOS version. You should get a reply within a week.

## What the helper can do

The helper (`com.perflimiter.helper`, a LaunchDaemon) can only:

- set or remove the GPU power target,
- switch the macOS energy mode (Low Power Mode) for the power adapter and for the battery,
- hold each fan at a fixed speed inside the range the Mac reports, and hand them back to macOS (2.0 and later; since 2.1 also while the CPU and GPU limits are off),
- pause, resume and change the scheduling priority of **non-system processes owned by ordinary users**,
- run `powermetrics` with a fixed set of arguments to read power figures.

**Unreleased, app budgets.** A client can also send a list of at most 16 apps with a CPU budget each. The helper accepts it only from
the person logged in at the screen, looks up every process itself (number, start time, user, bundle identifier), refuses protected
apps, accepts only budgets from 0.1 cores to the size of the Mac, and keeps the list in memory only. The list ends 15 seconds after
the app's last sign of life. This adds no new kind of action: apps are paused and resumed as for the CPU limit. Another program
can't see or replace a list that is in force. The process record (`throttled.json`, mode 600) holds process numbers and start times,
no app names. Names, bundle identifiers and memory alerts stay in the app's own preferences; nothing is sent anywhere.

It runs no commands supplied by the client. Levels, minutes and fan speeds are clamped to fixed
ranges, and a fan speed is clamped again to the fan's own minimum and maximum. Every change is
written to a root-only journal (`/Library/Application Support/PerfLimiter/journal.json`, mode 600)
before the hardware is touched, so it can be undone after a crash.

The helper works on a time-limited authorization: the app renews it every few seconds, and `plctl`
asks for a number of minutes. When it runs out, when the app quits or crashes, and on SIGTERM, the
helper stops managing and gives everything back.

The display brightness ceiling is set by the app as the logged-in user, not by the helper.

## Donations

PerfLimiter never handles money. The Buy me a beer screen shows a wallet address and QR code, and the
supporter pays from their own wallet or exchange. The app never asks for seed phrases, private keys,
passwords or codes, never says a payment succeeded, and sends no data except one price request to
CoinGecko (`api.coingecko.com`, no identifiers) when the crypto page is open. Addresses come only from
`Resources/donate/wallets.json` and are verified as described in the README. If you ever see an
address that differs from that file, please report it privately as above.

## Known limitations

**Ad-hoc signing.** Release builds are ad-hoc signed, because there is no Apple Developer ID. The
helper accepts XPC clients by code-signing identifier (`com.perflimiter.app` or
`com.perflimiter.plctl`), and with ad-hoc signing a local program can sign itself with the same
identifier. Such a program, running as the logged-in user or an administrator, could do
everything in the list above: change the limits, pause that user's apps, hold the fans at any
speed inside their own range (a low speed makes the Mac run hotter until the helper's
temperature rules or macOS step in), or stop the helper. It could not run its own code as root.

Since 2.1.0 the helper also refuses connections from accounts that are neither
the person logged in at the Mac, nor an administrator, nor root.

**The installer runs from the app bundle.** The helper is installed by a script inside
`PerfLimiter.app`, run as root after the administrator password prompt. The app bundle is
writable by administrators, so software already running as an administrator could alter that
script before you type the password. Checking the download's SHA-256 and installing from a
fresh copy limits this.

**No hardened runtime, no notarization.** macOS Gatekeeper cannot vouch for the app, and code can
be injected into the app process by other software running as the same user.

**Undocumented interfaces.** The GPU power target, the fan keys of the SMC and the brightness
call are not public Apple interfaces. A macOS update can change or remove them.

### What a Developer ID build would change

With an Apple Developer ID (a paid Apple Developer Program membership, which this project does
not have) a release could:

1. sign the app, `plctl` and the helper with a Developer ID Application certificate and the
   hardened runtime (`codesign --options runtime --timestamp`),
2. make the helper require that Team ID (`anchor apple generic and certificate leaf[subject.OU] = "TEAMID"`)
   instead of a bare identifier, which closes the first limitation,
3. be notarized (`xcrun notarytool submit … --wait`, then `xcrun stapler staple`), so Gatekeeper
   opens it without the "Open Anyway" step,
4. register the helper with `SMAppService` instead of a script, which removes the second limitation.

None of this is done today, and no release claims to be notarized.
