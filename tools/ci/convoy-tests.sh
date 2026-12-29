#!/bin/bash
# Convoy unit tests, then screenshots of the convoy map and the Drive map line
# with made-up friends. Whole log: convoy.log.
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
  -destination "id=$UDID" -derivedDataPath build > convoy.log 2>&1 || {
    grep -E "error:" convoy.log | sort -u | head -15 | sed 's/^/::error title=Compile::/'; tail -20 convoy.log; exit 1; }
grep -E "(Clubs|ConvoyGaps|TripBanner|RootView)\.swift.*warning:" convoy.log | sort -u
xcrun simctl bootstatus "$UDID" -b >/dev/null
status=0
xcodebuild test-without-building -project SpeedWatch.xcodeproj -scheme SpeedWatch -destination "id=$UDID" \
  -derivedDataPath build -parallel-testing-enabled NO ${TESTS:--only-testing:SpeedWatchTests} \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 120 -maximum-test-execution-time-allowance 180 \
  >> convoy.log 2>&1 || status=$?
grep -E "error:|Test Case .*ConvoyGaps.*(passed|failed)|Test Case .*failed|Executed [0-9]+ test|TEST .*(SUCCEEDED|FAILED)" convoy.log | sort -u | head -60
ID=com.axstrod.SpeedWatch
xcrun simctl install "$UDID" build/Build/Products/Debug-iphonesimulator/SpeedWatch.app
xcrun simctl privacy "$UDID" grant location $ID || true
xcrun simctl location "$UDID" set 37.3382,-121.8863 || true
shot() {
  n=$1; shift
  xcrun simctl terminate "$UDID" $ID 2>/dev/null || true
  xcrun simctl launch "$UDID" $ID "$@" >/dev/null
  sleep 25
  xcrun simctl io "$UDID" screenshot "$n.png" >/dev/null 2>&1
  sips -s format jpeg -s formatOptions 60 -Z 1100 "$n.png" --out "$n.jpg" >/dev/null
  echo "SCREENSHOT $n"; base64 -i "$n.jpg" | fold -w 4000; echo "SCREENSHOT END"
}
shot convoy-map -SWConvoyDemo YES
shot convoy-drive -SWConvoyDemo YES -SWConvoyMap NO
exit $status
