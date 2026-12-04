#!/usr/bin/env bash
# Installs an APK on the running emulator, launches it, waits, and fails when the
# app crashed or is no longer running. Prints the crash log so a failure can be
# diagnosed from CI output alone.
#
# Usage: tool/launch_check.sh <apk> <package-name>
set -uo pipefail
apk="${1:?apk path required}"
pkg="${2:?package name required}"

adb install -r "$apk" || { echo "LAUNCH-CHECK FAIL: install failed"; exit 1; }
adb logcat -c
adb shell monkey -p "$pkg" -c android.intent.category.LAUNCHER 1 > /dev/null 2>&1
sleep 25

pid="$(adb shell pidof "$pkg" | tr -d '\r')"
adb logcat -d -b crash 2>&1 | tail -60 > crash.log
adb logcat -d '*:E' 2>&1 | grep -iE "AndroidRuntime|FATAL|$pkg|MobileAds|APPLICATION_ID|flutter" | tail -40 > errors.log
resumed="$(adb shell dumpsys activity activities | grep -m1 -E 'mResumedActivity|topResumedActivity' | tr -d '\r')"

echo "--- resumed activity: ${resumed:-none}"
echo "--- crash buffer:"
cat crash.log
echo "--- error lines:"
cat errors.log

# Screenshots of the first screens, for inspection. Best effort: a failure here
# never changes the launch verdict.
mkdir -p shots
size="$(adb shell wm size | grep -oE '[0-9]+x[0-9]+' | tail -1)"
W="${size%x*}"
H="${size#*x}"
snap() { adb exec-out screencap -p > "shots/$1.png" 2>/dev/null || true; }
# A 100 ms press: some Flutter builds ignore the zero-length press of "input tap".
tap() { adb shell input swipe "$1" "$2" "$1" "$2" 100 || true; }
sleep 5
snap 01-start
tap $((W / 2)) $((H * 10 / 100))
sleep 2
snap 02-address-focused
adb shell input text "en.m.wikipedia.org" || true
adb shell input keyevent 66 || true
sleep 12
snap 03-page-loaded
# The shield in the address bar opens the site's blocking sheet.
tap $((W * 86 / 100)) $((H * 10 / 100))
sleep 2
snap 03b-shield-sheet
adb shell input keyevent 4 || true
sleep 1
# The tab count button is the middle chip of the bottom bar.
tap $((W / 2)) $((H * 91 / 100))
sleep 3
snap 04-tab-list
# New tab, the primary button at the bottom of the tab list.
tap $((W / 2)) $((H * 89 / 100))
sleep 2
snap 05-new-tab
tap $((W * 90 / 100)) $((H * 91 / 100))
sleep 2
snap 06-menu
# Settings is the last row of the menu on a blank tab.
tap $((W * 25 / 100)) $((H * 90 / 100))
sleep 2
snap 08-settings
adb shell input swipe $((W / 2)) $((H * 75 / 100)) $((W / 2)) $((H * 25 / 100)) 300 || true
sleep 1
snap 09-settings-scrolled
adb shell input keyevent 4 || true
sleep 1
adb shell cmd uimode night yes || true
sleep 3
snap 07-phone-dark-mode
adb shell cmd uimode night no || true
echo "SCREENSHOTS: $(ls shots | wc -l) taken at ${W}x${H}"

if [ -z "$pid" ] || grep -q "FATAL EXCEPTION" crash.log; then
  echo "LAUNCH-CHECK FAIL: the app is not running or crashed (pid='${pid}')"
  exit 1
fi
echo "LAUNCH-CHECK OK: the app is running (pid ${pid})"
