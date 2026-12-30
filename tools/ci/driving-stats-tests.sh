#!/bin/bash
# Private driving stats: PART=tests runs all unit tests, PART=shots takes the
# pictures, so two Macs can work at the same time. Whole log: stats.log.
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
  -destination "id=$UDID" -derivedDataPath build > stats.log 2>&1 || {
    grep -E "error:" stats.log | sort -u | head -20 | sed 's/^/::error title=Compile::/'; tail -20 stats.log; exit 1; }
grep -E "(StopSigns|TrafficLights|DriveDetail|DrivingStatsViews|DriveWeather|DriveReplay|Flyover|TripRecord|WeeklyRecap|WeeklyRecapViews|RecapReminder)\.swift.*warning:" stats.log | sort -u
xcrun simctl bootstatus "$UDID" -b >/dev/null
if [ "${PART:-tests}" = tests ]; then
  status=0
  xcodebuild test-without-building -project SpeedWatch.xcodeproj -scheme SpeedWatch -destination "id=$UDID" \
    -derivedDataPath build -parallel-testing-enabled NO -only-testing:SpeedWatchTests \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 120 -maximum-test-execution-time-allowance 180 \
    >> stats.log 2>&1 || status=$?
  grep -E "error:|Test Case .*failed|Test Case .*(DrivingStats|DriveWeather|DriveReplay|WeeklyRecap).*passed|Test Case .*ReplayFeel.*passed|Executed [0-9]+ test|TEST .*(SUCCEEDED|FAILED)" stats.log | sort -u | head -80
  grep -E "error:" stats.log | sort -u | head -15 | cut -c1-900 | sed 's/^/::error title=Test::/'
  exit $status
fi
ID=com.axstrod.SpeedWatch
xcrun simctl install "$UDID" build/Build/Products/Debug-iphonesimulator/SpeedWatch.app
xcrun simctl privacy "$UDID" grant location-always $ID || true
xcrun simctl location "$UDID" set 37.3352,-121.8890 || true
for p in ${SHOTS:-recap recapend mydrives drivedetail drivemoments stopsigns topdrives drivereplay replayroute}; do
  xcrun simctl terminate "$UDID" $ID 2>/dev/null || true
  xcrun simctl launch "$UDID" $ID -SWTab garage -SWGarage $p >/dev/null
  if [ $p = recapend ]; then sleep 60; else sleep 25; fi      # it waits for the map, then scrolls down
  xcrun simctl io "$UDID" screenshot "$PWD/$p.png" >/dev/null 2>&1
  sips -s format jpeg -s formatOptions 60 -Z 1100 "$p.png" --out "$p.jpg" >/dev/null
  echo "SCREENSHOT $p"; base64 -i "$p.jpg" | fold -w 4000; echo "SCREENSHOT END"
done
