#!/bin/bash
# Convoy unit tests, then the convoy map and the Drive map line with made-up
# friends, with screenshots. PART=tests or PART=shots does one half, so two Macs can
# work at the same time. Whole log: convoy.log.
set -uo pipefail
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
ios = sorted((k for k in d if "iOS-" in k), key=lambda k: [int(x) for x in k.split("iOS-")[1].split("-")])
print(next(dev["udid"] for k in reversed(ios) for dev in d[k] if dev["name"].startswith("iPhone")))
')
echo "Simulator $UDID"
xcrun simctl boot "$UDID" 2>/dev/null || true
PART="${PART:-all}"
xcodebuild build-for-testing -project SpeedWatch.xcodeproj -scheme SpeedWatch \
  -destination "id=$UDID" -derivedDataPath build > convoy.log 2>&1 || {
    grep -E "error:" convoy.log | sort -u | head -15 | sed 's/^/::error title=Compile::/'; tail -20 convoy.log; exit 1; }
grep -E "(Clubs|ConvoyGaps|ConvoyInvites|TripBanner|RootView)\.swift.*warning:" convoy.log | sort -u
xcrun simctl bootstatus "$UDID" -b >/dev/null
status=0
if [ "$PART" != shots ]; then
xcodebuild test-without-building -project SpeedWatch.xcodeproj -scheme SpeedWatch -destination "id=$UDID" \
  -derivedDataPath build -parallel-testing-enabled NO -only-testing:SpeedWatchTests/ConvoyGapsTests -only-testing:SpeedWatchTests/ConvoyInviteTests -only-testing:SpeedWatchTests/NotificationTapTests \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 120 -maximum-test-execution-time-allowance 180 \
  >> convoy.log 2>&1 || status=$?
grep -E "error:|Test Case .*Convoy.*(passed|failed)|Test Case .*failed|Executed [0-9]+ test|TEST .*(SUCCEEDED|FAILED)" convoy.log | sort -u | head -90
fi
[ "$PART" != tests ] || exit $status
# PART=link: opens the closed app from an invite link and from a "Drive saved" notification, again and again.
ONLY=(-only-testing:SpeedWatchUITests/ConvoyUITests)
[ "$PART" != link ] || ONLY=(-only-testing:SpeedWatchUITests/DriveSummaryUITests/test2_AppClosed -only-testing:SpeedWatchUITests/ConvoyUITests/testLinkOpensTheInvite -test-iterations 8)
xcrun simctl location "$UDID" set 37.3382,-121.8863 || true
mkdir -p uishots
TEST_RUNNER_SCREENSHOT_DIR="$PWD/uishots" xcodebuild test-without-building \
  -project SpeedWatch.xcodeproj -scheme SpeedWatch -destination "id=$UDID" -derivedDataPath build \
  -parallel-testing-enabled NO "${ONLY[@]}" \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 600 -maximum-test-execution-time-allowance 600 \
  2>&1 | tee ui.log | grep --line-buffered -E "Test Case .*(passed|failed)|error:" ; [ ${PIPESTATUS[0]} = 0 ] || status=1
grep -E "error:|Test Case .*(passed|failed)|Executed [0-9]+ test" ui.log | sort -u | head -30
sed -n '/^ON SCREEN$/,/^ON SCREEN END$/p' ui.log | head -120
for f in uishots/*.png; do
  [ -f "$f" ] || continue
  n=$(basename "$f" .png)
  sips -s format jpeg -s formatOptions 60 -Z 1100 "$f" --out "$n.jpg" >/dev/null
  echo "SCREENSHOT $n"; base64 -i "$n.jpg" | fold -w 4000; echo "SCREENSHOT END"
done
exit $status
