#!/bin/bash
# Installs or updates Hop on a phone connected by cable. Play Protect can stay on. See README.md.
set -euo pipefail
cd "$(dirname "$0")"
adb="${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}/platform-tools/adb"
# Only a phone on the cable counts, unless ANDROID_SERIAL names another one.
phone=(-d)
[ -z "${ANDROID_SERIAL:-}" ] || phone=(-s "$ANDROID_SERIAL")

echo "Waiting for your phone. Unlock it, and tap Allow if it asks about USB debugging."
for ((i = 0; ; i++)); do
    [ "$("$adb" "${phone[@]}" get-state 2>/dev/null)" = device ] && break
    [ $i -lt 120 ] || { echo "No phone found. Check the cable and that USB debugging is on."; exit 1; }
    sleep 1
done
"$adb" "${phone[@]}" install -r ../dist/Hop.apk
echo "Hop is installed. Now turn USB debugging off on the phone."
