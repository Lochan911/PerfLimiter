#!/bin/bash
# Removes the PerfLimiter helper and restores normal behaviour. Run as root.
# (Arguments are ignored; the app passes its bundle path.)
LABEL=com.perflimiter.helper
[ "$(id -u)" = 0 ] || { echo "must run as root: sudo $0"; exit 1; }
# 1. Stop the daemon. On SIGTERM it resumes paused apps, removes the GPU cap and restores
#    Low Power Mode to what it was.
launchctl bootout "system/$LABEL" 2>/dev/null || true
sleep 1
# 2. Belt and braces: the same restore, run directly from the saved state.
#    Every change still recorded as ours is undone and verified first. If one cannot be
#    (exit 3), nothing is removed: the helper and its records stay so the restore can be retried.
if [ -x "/Library/PrivilegedHelperTools/$LABEL" ]; then
  "/Library/PrivilegedHelperTools/$LABEL" --recover
  if [ $? -eq 3 ]; then
    launchctl bootstrap system "/Library/LaunchDaemons/$LABEL.plist" 2>/dev/null || true
    echo "A setting could not be restored yet. Nothing was removed. Open PerfLimiter and press Retry (or run: plctl retry), then uninstall again."
    exit 3
  fi
fi
# 3. Remove files (only this app's own).
rm -f "/Library/LaunchDaemons/$LABEL.plist" "/Library/PrivilegedHelperTools/$LABEL" /usr/local/bin/plctl
rm -rf "/Library/Application Support/PerfLimiter"
rm -f /Library/Logs/PerfLimiter-helper.log /Library/Logs/PerfLimiter-helper.log.1 /Library/Logs/PerfLimiter-helper.err.log
echo "PerfLimiter helper removed; macOS manages performance."
