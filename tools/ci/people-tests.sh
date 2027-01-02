#!/bin/bash
# Profiles, friends, messages and posted roads. PART=unit runs every unit test,
# PART=shots the screen tests with pictures (ONLY=PeopleUITests or another class).
set -uo pipefail
if [ "${PART:-unit}" = unit ]; then exec tools/ci/unit-tests.sh; fi
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
ios = sorted((k for k in d if "iOS-" in k), key=lambda k: [int(x) for x in k.split("iOS-")[1].split("-")])
print(next(dev["udid"] for k in reversed(ios) for dev in d[k] if dev["name"].startswith("iPhone")))
')
xcrun simctl boot "$UDID" 2>/dev/null || true
mkdir -p uishots
TEST_RUNNER_SCREENSHOT_DIR="$PWD/uishots" xcodebuild test -project SpeedWatch.xcodeproj -scheme SpeedWatch \
  -destination "id=$UDID" -derivedDataPath build -parallel-testing-enabled NO $(for t in ${ONLY:-PeopleUITests}; do echo "-only-testing:SpeedWatchUITests/$t"; done) \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 240 -maximum-test-execution-time-allowance 240 2>&1 | tee ui.log \
  | grep --line-buffered -E "error:|Test Case .*(started|passed|failed|exceeded)|Restarting after|BUILD|    t = .*(Wait|Tap|Swipe|idle)"   # live, so a job cut off by its time limit still says where it was
status=${PIPESTATUS[0]}
grep -E "error:|Test Case .*(passed|failed)|Executed [0-9]+ test" ui.log | sort -u | head -60
grep -E "(People|PeopleViews|ChatView|SharedDrive|SharedDriveViews|SharedDrives|Talk|Clubs)\.swift.*warning:" ui.log | sort -u | head
for f in uishots/*.png; do
  [ -f "$f" ] || continue
  n=$(basename "$f" .png)
  sips -s format jpeg -s formatOptions 60 -Z 1100 "$f" --out "$n.jpg" >/dev/null
  echo "SCREENSHOT $n"; base64 -i "$n.jpg" | fold -w 4000; echo "SCREENSHOT END"
done
exit $status
