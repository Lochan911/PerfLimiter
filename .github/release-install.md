
---
## Install

**Easiest:** download **`PerfLimiter-VERSION.dmg`**, open it, and drag PerfLimiter into Applications.

PerfLimiter isn't notarized by Apple, so macOS blocks it the first time. Open it once, click **Done**,
then go to **System Settings → Privacy & Security** and click **Open Anyway**. Or run:

```bash
xattr -dr com.apple.quarantine /Applications/PerfLimiter.app
```

Then click the gauge icon in the menu bar → **Install Helper…** (one administrator password, once).

The `.zip` contains the same app. Check a download with `shasum -a 256 -c <file>.sha256`.
