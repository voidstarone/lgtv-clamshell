#!/bin/bash
# Keeps the Mac awake with the lid closed while chosen HDMI displays are connected.
# Settings: tv-clamshell.conf. Runs as root from launchd.
#   --list   show connected external displays and their IDs
#   --check  validate settings and show current status
#   --pair   pair with the TV at SWITCH_IP (accept the prompt on the TV)
#   --tv     show the TV's inputs and what it is showing

PMSET=/usr/bin/pmset
IOREG=/usr/sbin/ioreg
MISSES=2   # failed checks in a row before a display counts as unplugged

# Use the settings next to this script (project folder), else the installed ones.
DIR=$(cd "$(dirname "$0")" && pwd)
TV_INPUT="$DIR/tv-input.py"
[[ -f $DIR/tv-clamshell.conf ]] || DIR="/Library/Application Support/tv-clamshell"
TV_CONFIG="$DIR/tv.json"

log() { echo "$(/bin/date '+%F %T') $*"; }
die() { log "config error: $*" >&2; exit 1; }
upper() { printf '%s' "$1" | /usr/bin/tr '[:lower:]' '[:upper:]'; }

# One line per connected external display: ID, link type, name (tab separated).
displays() {
  $IOREG -rw0 -c IOMobileFramebufferShim -d 1 | /usr/bin/awk '
    function flush() { if (ext && id != "") printf "%s\t%s\t%s\n", toupper(id), link, name
                       ext = 0; id = ""; link = "other"; name = "unknown" }
    BEGIN { link = "other"; name = "unknown" }
    /^\+-o/ { flush() }
    /^ *"external" = Yes/ { ext = 1 }
    /^ *"EDID UUID" = / { split($0, a, "\""); id = a[4] }
    /^ *"Transport" = / && match($0, /"Downstream"="[^"]*"/) {
      link = substr($0, RSTART + 14, RLENGTH - 15) }
    /^ *"DisplayAttributes" = / && match($0, /"ProductName"="[^"]*"/) {
      name = substr($0, RSTART + 15, RLENGTH - 16) }
    END { flush() }'
}

hdmi_connected() {   # $1 = display ID, or "all"
  local id link name want
  want=$(upper "$1")
  while IFS=$'\t' read -r id link name; do
    [[ $link == HDMI ]] && [[ $want == ALL || $want == "$id" ]] && return 0
  done < <(displays)
  return 1
}

wanted_connected() {
  local d
  for d in "${DISPLAYS[@]}"; do hdmi_connected "$d" && return 0; done
  return 1
}

battery_low() {
  local b pct
  b=$($PMSET -g batt)
  [[ $b == *"'Battery Power'"* ]] || return 1
  [[ $b =~ ([0-9]+)% ]] || return 1
  pct=${BASH_REMATCH[1]}
  (( pct <= MIN_BATTERY ))
}

lid_closed() {
  local s
  s=$($IOREG -r -k AppleClamshellState -d 1)
  [[ $s == *'"AppleClamshellState" = Yes'* ]]
}

tv() { /usr/bin/python3 -I "$TV_INPUT" "$TV_CONFIG" "$1" "$SWITCH_IP" "$SWITCH_INPUT"; }

# Ask the TV to show this Mac. Runs in the background so a slow TV never delays
# the sleep handling; retries in case the network is not ready yet.
switch_input() {
  [[ -f $TV_CONFIG ]] || return 0
  (
    trap - TERM INT
    for _ in 1 2 3; do
      if out=$(tv switch 2>&1); then
        log "$out"; exit 0
      fi
      log "$out"; /bin/sleep 3
    done
  ) &
}

if [[ $1 == --list ]]; then
  found=$(displays)
  [[ -n $found ]] && echo "$found" || echo "No external displays connected"
  exit 0
fi

[[ -f $DIR/tv-clamshell.conf ]] || die "tv-clamshell.conf not found"
DISPLAYS=(); SWITCH_DISPLAY=""; SWITCH_IP=""; SWITCH_INPUT=""; MIN_BATTERY=10; INTERVAL=5
source "$DIR/tv-clamshell.conf" || die "cannot read tv-clamshell.conf"
UUID='^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$'
(( ${#DISPLAYS[@]} )) || die "DISPLAYS is empty"
for d in "${DISPLAYS[@]}"; do
  [[ $(upper "$d") == ALL || $d =~ $UUID ]] || die "bad display ID '$d' in DISPLAYS"
done
[[ -z $SWITCH_DISPLAY || $SWITCH_DISPLAY =~ $UUID ]] || die "bad SWITCH_DISPLAY '$SWITCH_DISPLAY'"
if [[ -n $SWITCH_DISPLAY || $1 == --pair || $1 == --tv ]]; then
  [[ $SWITCH_IP =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]] || die "bad SWITCH_IP '$SWITCH_IP'"
  [[ $SWITCH_INPUT =~ ^HDMI_[1-9]$ ]] || die "SWITCH_INPUT must look like HDMI_4"
fi
[[ $MIN_BATTERY =~ ^(0|[1-9][0-9]?|100)$ ]] || die "MIN_BATTERY must be 0 to 100"
[[ $INTERVAL =~ ^[1-9][0-9]*$ ]] || die "INTERVAL must be a whole number, 1 or more"

case $1 in
  --pair) tv pair && echo "Apply with: sudo ./install.sh"; exit ;;
  --tv) tv status; exit ;;
esac

if [[ $1 == --check ]]; then
  yn() { local t=$1; shift; "$@" && echo "$t: yes" || echo "$t: no"; }
  echo "Watching: ${DISPLAYS[*]}"
  if [[ -n $SWITCH_DISPLAY ]]; then echo "Input switch: $SWITCH_INPUT on $SWITCH_IP"
  else echo "Input switch: off"; fi
  yn "Chosen display on HDMI" wanted_connected
  yn "Battery low" battery_low
  yn "Lid closed" lid_closed
  exit 0
fi

state=""
missed=$MISSES
switch_missed=$MISSES
switch_present=""   # unknown at start, so starting up never changes the TV input
# Never leave sleep disabled if this daemon is stopped.
trap '$PMSET -a disablesleep 0; log "stopped, normal sleep restored"; exit 0' TERM INT

while true; do
  if wanted_connected; then missed=0; else (( missed < MISSES )) && (( missed++ )); fi

  if [[ -n $SWITCH_DISPLAY ]]; then
    if hdmi_connected "$SWITCH_DISPLAY"; then
      switch_missed=0
      [[ $switch_present == no ]] && switch_input
      switch_present=yes
    else
      (( switch_missed < MISSES )) && (( switch_missed++ ))
      (( switch_missed >= MISSES )) && switch_present=no
    fi
  fi

  reason=""
  if (( missed >= MISSES )); then reason="no chosen display connected"
  elif battery_low; then reason="battery low"
  fi

  if [[ -z $reason && $state != on ]]; then
    if $PMSET -a disablesleep 1; then state=on; log "display connected, lid sleep disabled"; fi
  elif [[ -n $reason && $state != off ]]; then
    previous=$state
    if $PMSET -a disablesleep 0; then
      state=off; log "$reason, normal sleep restored"
      # macOS may not react to a lid that is already shut, so sleep explicitly,
      # unless some other external display is still in use.
      if [[ $previous == on ]] && lid_closed &&
         { [[ $reason == "battery low" ]] || [[ -z $(displays) ]]; }; then
        log "lid is closed, sleeping now"
        $PMSET sleepnow
      fi
    fi
  fi
  /bin/sleep "$INTERVAL"
done
