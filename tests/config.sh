#!/bin/sh
set -eu
b="$1"
testdir=$(mktemp -d)
trap 'rm -f "$testdir/ssids.json"; rmdir "$testdir"' EXIT
export WIFI_SCAN_CONFIG="$testdir/ssids.json"
"$b" list | grep -q "No saved SSIDs"
"$b" add "Example Hotel" "Home WiFi" >/dev/null
"$b" add "Example Hotel" >/dev/null
test "$("$b" list | wc -l | tr -d ' ')" = 2
"$b" remove "Example Hotel" >/dev/null
test "$("$b" list)" = "Home WiFi"
"$b" remove "Home WiFi" >/dev/null
"$b" list | grep -q "No saved SSIDs"
"$b" help >/dev/null
echo "PASS: SSID list persistence, duplicate handling, removal and help"
