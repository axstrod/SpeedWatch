#!/bin/bash
# 3D car unit tests, then the 3D car screen
# with screenshots. PART=tests or PART=shots does one half, so two Macs can
# work at the same time. Whole log: car3d.log.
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
  -destination "id=$UDID" -derivedDataPath build > car3d.log 2>&1 || {
    grep -E "error:" car3d.log | sort -u | head -15 | sed 's/^/::error title=Compile::/'; tail -20 car3d.log; exit 1; }
grep -E "(CarModels|CarModelStage|CarModelScreen)\.swift.*warning:" car3d.log | sort -u
xcrun simctl bootstatus "$UDID" -b >/dev/null
status=0
if [ "$PART" != shots ]; then
xcodebuild test-without-building -project SpeedWatch.xcodeproj -scheme SpeedWatch -destination "id=$UDID" \
  -derivedDataPath build -parallel-testing-enabled NO -only-testing:SpeedWatchTests/CarModelTests -only-testing:SpeedWatchTests/CarSpecsTests \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 120 -maximum-test-execution-time-allowance 180 \
  >> car3d.log 2>&1 || status=$?
grep -E "error:|Test Case .*CarModel.*(passed|failed)|Test Case .*failed|Executed [0-9]+ test|TEST .*(SUCCEEDED|FAILED)" car3d.log | sort -u | head -90
fi
[ "$PART" != tests ] || exit $status
xcrun simctl location "$UDID" set 37.3382,-121.8863 || true
mkdir -p uishots
# Our return page for the Sketchfab login, as curvecrew.com will serve it.
python3 tools/car3d/return-page.py 8123 & PAGE=$!
trap 'kill $PAGE 2>/dev/null' EXIT
# "[only testA testB]" in the commit message runs just those screen tests again.
only=()
for t in $(git log -1 --format=%B | sed -n 's/.*\[only \([A-Za-z0-9 ]*\)\].*/\1/p' | head -1); do only+=("-only-testing:SpeedWatchUITests/CarModelUITests/$t"); done
[ ${#only[@]} -gt 0 ] || only=(-only-testing:SpeedWatchUITests/CarModelUITests)
run_ui() {
  ui=0
  TEST_RUNNER_SKETCHFAB_PAGE="http://localhost:8123/sketchfab" TEST_RUNNER_SCREENSHOT_DIR="$PWD/uishots" xcodebuild test-without-building \
    -project SpeedWatch.xcodeproj -scheme SpeedWatch -destination "id=$UDID" -derivedDataPath build \
    -parallel-testing-enabled NO "${only[@]}" \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 600 -maximum-test-execution-time-allowance 600 \
    > ui.log 2>&1 || ui=$?
}
run_ui
if ! grep -q "Test Case .*started" ui.log; then   # the test app itself didn't start: a slow Mac, not a failed test
  echo "No UI test started, trying once more:"; grep -vE "^\s*$" ui.log | tail -15 | cut -c1-400
  xcrun simctl shutdown "$UDID" || true; xcrun simctl boot "$UDID" || true; xcrun simctl bootstatus "$UDID" -b >/dev/null
  run_ui
fi
[ "$ui" = 0 ] || { status=$ui; grep -q "Test Case .*started" ui.log || tail -15 ui.log | cut -c1-400; }
grep -E "error:|Test Case .*(passed|failed)|Executed [0-9]+ test" ui.log | sort -u | head -30
for f in uishots/*.png; do
  [ -f "$f" ] || continue
  n=$(basename "$f" .png)
  sips -s format jpeg -s formatOptions 60 -Z 1100 "$f" --out "$n.jpg" >/dev/null
  echo "SCREENSHOT $n"; base64 -i "$n.jpg" | fold -w 4000; echo "SCREENSHOT END"
done
exit $status
