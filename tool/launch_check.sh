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
# The menu on a loaded page: find in page, print and the page rows are here.
tap $((W * 90 / 100)) $((H * 91 / 100))
sleep 2
snap 03c-menu-on-page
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

# ---- What the finished app declares, after the plugins' manifests are merged.
# The allowlist in tool/ci_checks.sh reads only our own manifest; this is the
# list a store reviewer and a person installing the app see.
AAPT=$(ls "$ANDROID_HOME"/build-tools/*/aapt 2>/dev/null | sort -V | tail -1 || true)
if [ -n "$AAPT" ]; then
  echo "--- merged permissions:"
  "$AAPT" dump permissions "$apk" 2>&1 | grep -E "uses-permission" | sed 's/^/MERGED-PERMISSION: /' || true
  # The permissions the finished app may declare: ours (tool/ci_checks.sh) and
  # what each plugin adds for a feature the blueprint plans. A new one fails
  # the check, so a plugin cannot add a permission unnoticed.
  expected_merged=" android.permission.INTERNET android.permission.CAMERA \
android.permission.RECORD_AUDIO android.permission.MODIFY_AUDIO_SETTINGS \
android.permission.ACCESS_FINE_LOCATION android.permission.ACCESS_COARSE_LOCATION \
android.permission.POST_NOTIFICATIONS android.permission.WRITE_EXTERNAL_STORAGE \
android.permission.USE_BIOMETRIC android.permission.USE_FINGERPRINT \
android.permission.ACCESS_NETWORK_STATE android.permission.WAKE_LOCK \
android.permission.FOREGROUND_SERVICE com.google.android.gms.permission.AD_ID \
android.permission.ACCESS_ADSERVICES_AD_ID android.permission.ACCESS_ADSERVICES_ATTRIBUTION \
android.permission.ACCESS_ADSERVICES_TOPICS com.android.vending.BILLING \
com.zdmgold.tahorbrowser.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION "
  for permission in $("$AAPT" dump permissions "$apk" 2>/dev/null \
      | sed -n "s/^uses-permission: name='\([^']*\)'.*/\1/p"); do
    case "$expected_merged" in
      *" $permission "*) ;;
      *) echo "MERGED-PERMISSION FAIL: $permission is not on the reviewed list"; merged_failed=1 ;;
    esac
  done
  echo "--- merged foreground service types:"
  "$AAPT" dump xmltree "$apk" AndroidManifest.xml 2>&1 | grep -E "foregroundServiceType" | sed 's/^/MERGED-FGS: /' || true
else
  echo "MERGED-PERMISSION: aapt not found, merged manifest not listed"
fi

# ---- Links from other apps, through the real Android intent path (B22a).
# Whether the system lists this app for web links.
adb shell pm query-activities --brief -a android.intent.action.VIEW \
  -c android.intent.category.BROWSABLE -d "https://example.com/" > intents.log 2>&1 || true
echo "--- activities the system offers for a web link:"
cat intents.log | head -20
if grep -q "$pkg" intents.log; then
  echo "INTENT-CHECK OK: the system lists $pkg for web links"
else
  echo "INTENT-CHECK FAIL: $pkg is not offered for web links"
  intent_failed=1
fi
adb shell cmd role get-role-holders --user 0 android.app.role.BROWSER 2>&1 | head -3 || true
instances() {
  adb shell dumpsys activity activities | tr -d '\r' \
    | grep -E "Hist #[0-9]+: ActivityRecord" | grep -c "$pkg/" || true
}
# The app is running: a link reaches the running copy (onNewIntent).
adb shell am start -W -a android.intent.action.VIEW -d "https://en.m.wikipedia.org/wiki/Lagos" \
  -n "$pkg/.MainActivity" > /dev/null 2>&1 || true
sleep 12
snap 10-link-while-running
echo "INTENT-CHECK: activity copies after a link while running: $(instances)"
if [ "$(instances)" -gt 1 ]; then
  echo "INTENT-CHECK FAIL: more than one copy of the activity is running"
  intent_failed=1
fi
# The app is not running: the link starts it.
adb shell am force-stop "$pkg" || true
sleep 2
adb logcat -c
adb shell am start -W -a android.intent.action.VIEW -d "https://en.m.wikipedia.org/wiki/Abuja" \
  -n "$pkg/.MainActivity" > /dev/null 2>&1 || true
sleep 15
snap 11-link-cold-start
if [ -z "$(adb shell pidof "$pkg" | tr -d '\r')" ]; then
  echo "INTENT-CHECK FAIL: the app is not running after a link started it"
  intent_failed=1
else
  echo "INTENT-CHECK OK: the app is running after a link started it"
fi
# ---- Downloads (B25): the question, the progress and the list, on a real file.
# Buttons are found by their label: asking for the screen's tree turns on the
# app's accessibility labels, so no positions are guessed. Best effort.
tap_label() {
  local spot
  adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1 || true
  spot="$(adb exec-out cat /sdcard/ui.xml 2>/dev/null | python3 -c '
import re, sys
want = sys.argv[1]
for node in re.findall(r"<node [^>]*>", sys.stdin.read()):
    labels = re.findall(r" (?:text|content-desc)=\"([^\"]*)\"", node)
    if any(label.split("&#10;")[0] == want for label in labels):
        b = re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"", node)
        x1, y1, x2, y2 = map(int, b.groups())
        print((x1 + x2) // 2, (y1 + y2) // 2)
        break
' "$1")"
  # A long menu scrolls: what is missing or under the system bar is brought up.
  if [ "${2:-}" != "again" ] && { [ -z "$spot" ] || [ "${spot#* }" -gt $((H * 88 / 100)) ]; }; then
    adb shell input swipe $((W / 2)) $((H * 75 / 100)) $((W / 2)) $((H * 45 / 100)) 400
    sleep 2
    tap_label "$1" again
    return
  fi
  if [ -z "$spot" ]; then
    echo "DOWNLOAD-TOUR: no '$1' on screen"
    return 1
  fi
  echo "DOWNLOAD-TOUR: tapping '$1'"
  # shellcheck disable=SC2086
  tap $spot
  sleep 3
}
adb shell am start -W -a android.intent.action.VIEW \
  -d "https://github.com/holydunamis1/Tahor-Browser/archive/refs/heads/main.zip" \
  -n "$pkg/.MainActivity" > /dev/null 2>&1 || true
sleep 15
snap 12-download-question
tap_label "Save" || true
snap 13-download-progress
tap_label "Hide" || true
tap $((W * 90 / 100)) $((H * 91 / 100))
sleep 2
tap_label "Downloads" || true
snap 14-downloads
tap_label "Delete" || true
snap 15-delete-question
adb shell input keyevent 4 || true
sleep 1
adb shell input keyevent 4 || true
sleep 1
# ---- History and bookmarks (B26): the lists, after the pages above.
adb shell am start -W -n "$pkg/.MainActivity" > /dev/null 2>&1 || true
sleep 4
tap $((W * 90 / 100)) $((H * 91 / 100))
sleep 2
snap 16-menu-with-library
tap_label "History" || true
snap 17-history
adb shell input keyevent 4 || true
sleep 2
tap $((W * 90 / 100)) $((H * 91 / 100))
sleep 2
tap_label "Bookmark" || true
tap $((W * 90 / 100)) $((H * 91 / 100))
sleep 2
tap_label "Bookmarks" || true
snap 18-bookmarks
adb shell input keyevent 4 || true
sleep 1
# ---- Suggestions (B26a): type in the address bar of a freshly opened app.
adb shell am force-stop "$pkg" || true
adb shell am start -W -n "$pkg/.MainActivity" > /dev/null 2>&1 || true
sleep 8
tap $((W / 2)) $((H * 10 / 100))
sleep 2
adb shell input text "wik" || true
sleep 3
snap 24-suggestions
adb shell input keyevent 4 || true
sleep 1
adb shell input keyevent 4 || true
sleep 1
# ---- Private tabs (B27): the menu, the blank private tab and the switcher.
adb shell am force-stop "$pkg" || true
adb shell am start -W -n "$pkg/.MainActivity" > /dev/null 2>&1 || true
sleep 8
tap $((W * 90 / 100)) $((H * 91 / 100))
sleep 2
snap 25-menu-with-private
tap_label "New private tab" || true
snap 26-private-home
tap $((W / 2)) $((H * 91 / 100))
sleep 2
snap 27-private-tabs
adb shell input keyevent 4 || true
sleep 1
# A short screen, where the menu must scroll under a real swipe.
adb shell wm size 720x1100 || true
adb shell am force-stop "$pkg" || true
adb shell am start -W -n "$pkg/.MainActivity" > /dev/null 2>&1 || true
sleep 8
# A page, so that the menu has its full length.
adb shell am start -W -a android.intent.action.VIEW -d "https://en.wikipedia.org/wiki/Kano" -n "$pkg/.MainActivity" > /dev/null 2>&1 || true
sleep 12
tap 630 890
sleep 2
snap 19-short-menu
# Does anything respond before a swipe? Back should close the menu.
adb shell input keyevent 4 || true
sleep 2
snap 20-short-after-back
tap 630 890
sleep 2
adb shell input swipe 360 700 360 300 600 || true
sleep 3
snap 21-short-after-swipe
adb shell input keyevent 4 || true
sleep 3
snap 22-short-after-swipe-back
adb shell input keyevent 4 || true
adb shell wm size reset || true
adb shell am force-stop "$pkg" || true
adb shell am start -W -n "$pkg/.MainActivity" > /dev/null 2>&1 || true
sleep 8
adb shell cmd uimode night yes || true
sleep 3
snap 07-phone-dark-mode
adb shell cmd uimode night no || true
echo "SCREENSHOTS: $(ls shots | wc -l) taken at ${W}x${H}"

adb logcat -d -b crash 2>&1 | tail -60 > crash.log
if [ "${merged_failed:-0}" = 1 ]; then
  echo "LAUNCH-CHECK FAIL: the app declares a permission that is not on the reviewed list"
  exit 1
fi
if [ "${intent_failed:-0}" = 1 ]; then
  echo "LAUNCH-CHECK FAIL: a link from another app was not handled (see INTENT-CHECK lines)"
  exit 1
fi
if [ -z "$pid" ] || grep -q "FATAL EXCEPTION" crash.log; then
  echo "LAUNCH-CHECK FAIL: the app is not running or crashed (pid='${pid}')"
  exit 1
fi
echo "LAUNCH-CHECK OK: the app is running (pid ${pid})"
