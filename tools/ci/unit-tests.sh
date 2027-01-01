#!/bin/bash
# Unit tests on the newest installed iPhone simulator. Prints only what failed
# and the totals; the whole log is in unit.log. ONLY=SpeedWatchTests/Name runs one group.
set -uo pipefail
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
ios = sorted((k for k in d if "iOS-" in k), key=lambda k: [int(x) for x in k.split("iOS-")[1].split("-")])
print(next(dev["udid"] for k in reversed(ios) for dev in d[k] if dev["name"].startswith("iPhone")))
')
echo "Simulator $UDID"
xcodebuild test -project SpeedWatch.xcodeproj -scheme SpeedWatch \
  -destination "id=$UDID" -derivedDataPath build -only-testing:"${ONLY:-SpeedWatchTests}" \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 120 -maximum-test-execution-time-allowance 180 \
  > unit.log 2>&1
status=$?
grep -E "error:|Test Case .*failed|exceeded execution time|Restarting after|Fatal error|crashed" unit.log | sort -u | head -60
grep -E "Executed [0-9]+ tests|TEST (EXECUTE )?(SUCCEEDED|FAILED)" unit.log | tail -4
exit $status
