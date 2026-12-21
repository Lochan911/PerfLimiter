# Security policy

PerfLimiter installs a helper that runs as **root**, so security reports matter.

## Reporting a problem

Please do **not** open a public issue. Use GitHub's
[private vulnerability reporting](../../security/advisories/new) for this repository instead.
Include the steps to reproduce and the macOS version. You should get a reply within a week.

## What the helper can do

The helper (`com.perflimiter.helper`, a LaunchDaemon) can only:

- set or remove the GPU power target,
- switch macOS Low Power Mode,
- hold the fans at one fixed speed inside the range the Mac reports, and hand them back to macOS (since 2.0),
- pause, resume and change the scheduling priority of **non-system processes owned by ordinary users**,
- run `powermetrics` to read power figures.

It runs no commands supplied by the client. All levels are clamped to a fixed range.

## Donations

PerfLimiter never handles money. The Buy me a beer screen shows a wallet address and QR code, and the
supporter pays from their own wallet or exchange. The app never asks for seed phrases, private keys,
passwords or codes, never says a payment succeeded, and sends no data except one price request to
CoinGecko (`api.coingecko.com`, no identifiers) when the crypto page is open. Addresses come only from
`Resources/donate/wallets.json` and are verified as described in the README. If you ever see an
address that differs from that file, please report it privately as above.

## Known limitation

Release builds are **ad-hoc signed**, because there is no Apple Developer ID. The helper accepts
XPC clients by code-signing identifier (`com.perflimiter.app` or `com.perflimiter.plctl`), but
with ad-hoc signing a local program could sign itself with the same identifier. Such a program
could change the limits above, including the fan speed inside the fans' own range, but it could not run code as root.

A Developer ID build would close this gap by pinning the Team ID in the requirement.
