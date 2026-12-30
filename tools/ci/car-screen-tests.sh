#!/bin/bash
# Car screens. Unit tests (they also draw the CarPlay card and widget), then a simulated
# drive with an external display plugged into the simulator, pictured with
# `simctl io screenshot --display=external`. Whole log: car.log.
set -uo pipefail
xcodebuild -version; swift --version 2>/dev/null | head -1
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
ios = sorted((k for k in d if "iOS-" in k), key=lambda k: [int(x) for x in k.split("iOS-")[1].split("-")])
k = next(k for k in reversed(ios) if any(p["name"].startswith("iPhone") for p in d[k]))
print(k.split(".")[-1], file=sys.stderr, flush=True)
print(next(p["udid"] for p in d[k] if p["name"].startswith("iPhone")))
')
echo "Simulator $UDID"
xcrun simctl boot "$UDID" 2>/dev/null || true
xcodebuild build-for-testing -project SpeedWatch.xcodeproj -scheme SpeedWatch \
  -destination "id=$UDID" -derivedDataPath build > car.log 2>&1 || {
    grep -E "error:" car.log | sort -u | head -20 | sed 's/^/::error title=Compile::/'; tail -20 car.log; exit 1; }
grep -E "(CarScreen|CarCards|NearestRoad|NearbyRoad|SpeedWatchWidgets|Shortcuts).*warning:" car.log | sort -u
xcrun simctl bootstatus "$UDID" -b >/dev/null
mkdir -p uishots
ID=com.axstrod.SpeedWatch
xcrun simctl install "$UDID" build/Build/Products/Debug-iphonesimulator/SpeedWatch.app
xcrun simctl privacy "$UDID" grant location-always $ID || true
status=0
TEST_RUNNER_SCREENSHOT_DIR="$PWD/uishots" xcodebuild test-without-building -project SpeedWatch.xcodeproj -scheme SpeedWatch \
  -destination "id=$UDID" -derivedDataPath build -parallel-testing-enabled NO -only-testing:SpeedWatchTests${ONLY:+/$ONLY} \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 120 -maximum-test-execution-time-allowance 180 >> car.log 2>&1 || status=$?
grep -E "error:|Test Case .*failed|Test Case .*CarScreen.*passed|Executed [0-9]+ test|TEST .*(SUCCEEDED|FAILED)" car.log | sort -u | cut -c1-500 | head -60
grep -E "error:" car.log | sort -u | head -15 | cut -c1-900 | sed 's/^/::error title=Test::/'

shot() { # name [display]
  xcrun simctl io "$UDID" screenshot ${2:+--display=$2} "uishots/$1.png" >/dev/null 2>&1 || echo "no picture: $1"
}
open -a Simulator --args -CurrentDeviceUDID "$UDID"; sleep 15
plutil -extract UIApplicationSceneManifest json -o - build/Build/Products/Debug-iphonesimulator/SpeedWatch.app/Info.plist | tee scenes.json; echo
for r in CPTemplateApplicationSceneSessionRoleApplication UIWindowSceneSessionRoleExternalDisplayNonInteractive; do
  grep -q "$r" scenes.json || { echo "::error title=Info.plist::$r is missing from the built app"; status=1; }
done
sleep 3
read -r START MID DEST <<< "$(python3 tools/drive_route.py waypoints "Branham" --half 800 --n 3)"
xcrun simctl location "$UDID" set "$START"
: > nav.out
xcrun simctl launch --stdout="$PWD/nav.out" "$UDID" $ID -SWAutoTrip YES -SWNavigateTo "$DEST" >/dev/null
for i in $(seq 1 60); do grep -q "NAV ROUTE\|NAV ERROR" nav.out && break; sleep 2; done
pick() { # text in the name of an External Displays menu item
osascript - "$1" <<'AS' || echo "::warning::could not pick an external display"
on run argv
tell application "Simulator" to activate
delay 2
tell application "System Events" to tell process "Simulator"
  set m to menu 1 of menu item "External Displays" of menu 1 of menu bar item "I/O" of menu bar 1
  set names to name of menu items of m
  log names
  repeat with n in names
    if (n as text) contains (item 1 of argv) then
      click menu item (n as text) of m
      exit repeat
    end if
  end repeat
end tell
end run
AS
}
# The size the app drew at, and the size iOS says the screen has.
drawn() { grep -E "CAR SCREEN (connected|size)" nav.out | tail -1 | awk '{print $NF}'; }
offered() { grep "CAR SCREEN modes now" nav.out | tail -1 | sed 's/.*modes now \([^ ]*\).*/\1/'; }
pick 1080
sleep 15
# On some runs Simulator tells the app a 1080p display is 720x480 and has no other mode,
# and plugging it in again doesn't help (2026-12-30). Then try its 720p display.
if [ "$(offered)" != 1920x1080 ]; then
  echo "::warning title=Simulator::a 1080p display was offered to the app as $(offered)"
  pick Disabled; sleep 6; pick 1280
fi
sleep 15
xcrun simctl io "$UDID" enumerate 2>/dev/null | grep -iE "class|display" | head -40
ROUTE=$(grep -m1 "NAV ROUTE" nav.out | sed 's/.*NAV ROUTE //')
if [ -n "$ROUTE" ]; then xcrun simctl location "$UDID" start --speed=10 --interval=1 $ROUTE; else echo "no route"; fi
for s in 1 2 3 4; do sleep 9; shot "external-$s" external; shot "phone-$s"; done
pgrep -f "SpeedWatch.app/SpeedWatch" >/dev/null || { echo "::error title=Car screen::the app closed during the drive"; status=1
  sleep 10; F=$(ls -t ~/Library/Logs/DiagnosticReports/SpeedWatch* 2>/dev/null | head -1); [ -z "$F" ] || grep -E '"(reason|asi|type|signal|symbol)"' "$F" | head -40; }
xcrun simctl location "$UDID" clear || true
grep -v "NAV ROUTE" nav.out | tail -40
grep -q "CAR SCREEN connected" nav.out && echo "CAR SCREEN ok" || { echo "::error title=Car screen::the external display never reached the app"; status=1; }
# A screen can connect small and then grow: the view has to end up filling it.
echo "drawn $(drawn), offered $(offered)"
[ -n "$(drawn)" ] && [ "$(drawn)" = "$(offered)" ] || { echo "::error title=Car screen::the view does not fill the screen"; status=1; }
screencapture -x uishots/mac.png || true
for f in uishots/*.png; do
  [ -f "$f" ] || continue
  n=$(basename "$f" .png)
  sips -s format jpeg -s formatOptions 65 -Z 1200 "$f" --out "$n.jpg" >/dev/null
  echo "SCREENSHOT $n"; base64 -i "$n.jpg" | fold -w 4000; echo "SCREENSHOT END"
done
exit $status
