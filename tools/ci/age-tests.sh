#!/bin/bash
# Builds the app, runs the age rules' unit tests, then the age screens in the
# simulator. ALL=1 runs every unit test, QUICK=1 only the question and notification taps. Pictures go to uishots/, the log to age.log.
set -uo pipefail
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
ios = sorted((k for k in d if "iOS-" in k), key=lambda k: [int(x) for x in k.split("iOS-")[1].split("-")])
print(next(dev["udid"] for k in reversed(ios) for dev in d[k] if dev["name"].startswith("iPhone")))
')
echo "Simulator $UDID"
xcrun simctl boot "$UDID" 2>/dev/null || true
xcodebuild build-for-testing -project SpeedWatch.xcodeproj -scheme SpeedWatch \
  -destination "id=$UDID" -derivedDataPath build > age.log 2>&1 || {
    grep -E "error:" age.log | sort -u | head -15 | sed 's/^/::error title=Compile::/'; exit 1; }
grep -E "(AgeCheck|Supabase|RootView)\.swift.*warning:" age.log | sort -u
otool -l build/Build/Products/Debug-iphonesimulator/SpeedWatch.app/SpeedWatch* 2>/dev/null | grep -B3 DeclaredAgeRange.framework | grep "cmd " || echo "DeclaredAgeRange is not linked"
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl install "$UDID" build/Build/Products/Debug-iphonesimulator/SpeedWatch.app
xcrun simctl privacy "$UDID" grant location com.axstrod.SpeedWatch || true
xcrun simctl location "$UDID" set 37.3382,-121.8863 || true
mkdir -p uishots
status=0
run() {
  TEST_RUNNER_SCREENSHOT_DIR="$PWD/uishots" xcodebuild test-without-building \
    -project SpeedWatch.xcodeproj -scheme SpeedWatch -destination "id=$UDID" -derivedDataPath build \
    -parallel-testing-enabled NO -only-testing:"$1" \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 240 -maximum-test-execution-time-allowance 240 \
    >> age.log 2>&1 || status=$?
}
if [ -n "${QUICK:-}" ]; then run SpeedWatchTests/NotificationTapTests/testTapsFinishOnMainThread; elif [ -n "${ALL:-}" ]; then run SpeedWatchTests; else run SpeedWatchTests/AgeCheckTests; run SpeedWatchTests/NotificationTapTests; fi
run SpeedWatchUITests/AgeCheckUITests${QUICK:+/test1_Question}
grep -E "Test Case .*(AgeCheck.*passed|failed)|Executed [0-9]+ test" age.log | sort -u
grep -E "error:" age.log | sort -u | head -12 | sed 's/^/::error title=Age::/'
exit $status
