#!/bin/bash
# sudo ./install.sh            install, or apply changed settings
# sudo ./install.sh uninstall  stop, restore normal sleep, remove
set -e
[[ $EUID -eq 0 ]] || { echo "Run with sudo"; exit 1; }
cd "$(dirname "$0")"
LABEL=local.tv-clamshell
BIN=/Library/PrivilegedHelperTools/tv-clamshell.sh
PLIST=/Library/LaunchDaemons/$LABEL.plist
INPUT=/Library/PrivilegedHelperTools/tv-input.py
CONF="/Library/Application Support/tv-clamshell"

# Check settings before touching a working install.
[[ $1 == uninstall ]] || ./tv-clamshell.sh --check

if launchctl print system/$LABEL >/dev/null 2>&1; then
  launchctl bootout system/$LABEL || true
  for _ in {1..20}; do launchctl print system/$LABEL >/dev/null 2>&1 || break; sleep 1; done
fi

if [[ $1 == uninstall ]]; then
  rm -f "$PLIST" "$BIN" "$INPUT" "$CONF/tv.json" "$CONF/tv-clamshell.conf"
  rmdir "$CONF" 2>/dev/null || true
  pmset -a disablesleep 0
  echo "Removed. Normal sleep restored."
  exit 0
fi

[[ -d /Library/PrivilegedHelperTools ]] || install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools
install -o root -g wheel -m 755 tv-clamshell.sh "$BIN"
install -o root -g wheel -m 755 tv-input.py "$INPUT"
install -d -o root -g wheel -m 755 "$CONF"
install -o root -g wheel -m 644 tv-clamshell.conf "$CONF/tv-clamshell.conf"
if [[ -f tv.json ]]; then
  install -o root -g wheel -m 600 tv.json "$CONF/tv.json"
fi
install -o root -g wheel -m 644 $LABEL.plist "$PLIST"
launchctl bootstrap system "$PLIST"
sleep 3
"$BIN" --check
pmset -g | grep SleepDisabled || true
tail -n 3 /var/log/tv-clamshell.log
[[ ! -f $CONF/tv.json ]] || "$BIN" --tv || echo "TV input control not working right now"
