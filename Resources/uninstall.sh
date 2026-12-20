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
[ -x "/Library/PrivilegedHelperTools/$LABEL" ] && "/Library/PrivilegedHelperTools/$LABEL" --recover || true
# 3. Remove files.
rm -f "/Library/LaunchDaemons/$LABEL.plist" "/Library/PrivilegedHelperTools/$LABEL" /usr/local/bin/plctl
rm -rf "/Library/Application Support/PerfLimiter"
rm -f /Library/Logs/PerfLimiter-helper.log /Library/Logs/PerfLimiter-helper.log.1 /Library/Logs/PerfLimiter-helper.err.log
echo "PerfLimiter helper removed; macOS manages performance."
