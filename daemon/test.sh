#!/bin/bash
# test.sh <charge-controld>: runs it against a made-up /sys and /var
set -euo pipefail
program=$1
CHARGE_CONTROL_ROOT=$(mktemp -d)
export CHARGE_CONTROL_ROOT
trap 'rm -rf "$CHARGE_CONTROL_ROOT"' EXIT
b=$CHARGE_CONTROL_ROOT/sys/class/power_supply
mkdir -p "$b/battery" "$b/wireless" "$CHARGE_CONTROL_ROOT/var/lib"
fail() { echo "FAIL: $*" >&2; exit 1; }
is() { [ "$2" = "$3" ] || fail "$1: expected '$3', got '$2'"; }
state() { "$program" --state; }
field() { state | sed -E "s/.*\"$1\":\"?([^\",}]*).*/\1/"; }
config=$CHARGE_CONTROL_ROOT/var/lib/charge-control/setting

echo 57 > "$b/battery/capacity"; echo Discharging > "$b/battery/status"; echo 0 > "$b/wireless/online"
is "no limit in the kernel" "$(field supported)" false
"$program" --set 80 2>/dev/null && fail "set without a limit in the kernel"
[ ! -e "$config" ] || fail "stored what the kernel did not take"

echo 100 > "$b/battery/batt_full_capacity"; echo 2 > "$b/battery/batt_full_capacity_hyst"
is supported "$(field supported)" true
is "default" "$(field limit)" 90
is "not applied yet" "$(field applied)" false
"$program" --apply
is "kernel has the default" "$(cat "$b/battery/batt_full_capacity")" 90
is "hysteresis" "$(cat "$b/battery/batt_full_capacity_hyst")" 5
is applied "$(field applied)" true

"$program" --set 80
is stored "$(cat "$config")" "on 80"
for bad in 79 0 100 101 -1 x; do "$program" --set "$bad" 2>/dev/null && fail "took $bad"; done
is "still stored" "$(cat "$config")" "on 80"
"$program" --set off
is "no limit" "$(cat "$b/battery/batt_full_capacity")" 100
is "no limit applied" "$(field applied)" true
is "turned off" "$(field enabled)" false
is "the limit to go back to" "$(field limit)" 80
"$program" --apply; is "off after a boot" "$(cat "$b/battery/batt_full_capacity")" 100
if [ "$(id -u)" != 0 ]; then
    chmod 555 "$(dirname "$config")"; "$program" --set 95 2>/dev/null && fail "set what it could not store"
    is "taken back" "$(cat "$b/battery/batt_full_capacity")" 100; chmod 755 "$(dirname "$config")"
fi
echo 100 > "$b/battery/batt_full_capacity"; "$program" --set 85; echo 100 > "$b/battery/batt_full_capacity"
is "after a boot" "$(field applied)" false
"$program" --apply; is "written again" "$(cat "$b/battery/batt_full_capacity")" 85
echo junk > "$config"; is "a damaged file" "$(field limit)" 90

is idle "$(field state)" idle
echo 1 > "$b/wireless/online"; is plugged "$(field state)" plugged
echo Charging > "$b/battery/status"; is charging "$(field state)" charging
echo Full > "$b/battery/status"; is full "$(field state)" full
echo "Not charging" > "$b/battery/status"; echo 16777216 > "$b/battery/batt_misc_event"; is paused "$(field state)" paused
is capacity "$(field capacity)" 57
state | python3 -c 'import json, sys; json.load(sys.stdin)'
echo "all passed"
