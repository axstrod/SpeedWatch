#!/bin/bash
# Pictures of the custom drives screens, then a simulated run of the demo drive
# (Hicks Road, three pins). Needs the debug build unit-tests.sh leaves in build/.
set -uo pipefail
ID=com.axstrod.SpeedWatch
APP=build/Build/Products/Debug-iphonesimulator/SpeedWatch.app
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
ios = sorted((k for k in d if "iOS-" in k), key=lambda k: [int(x) for x in k.split("iOS-")[1].split("-")])
print(next(dev["udid"] for k in reversed(ios) for dev in d[k] if dev["name"].startswith("iPhone")))
')
xcrun simctl boot "$UDID" 2>/dev/null; xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl install "$UDID" "$APP" || exit 1
xcrun simctl privacy "$UDID" grant location-always $ID || true
LINE=$(python3 - <<'PY'
import json
g = json.load(open("SpeedWatch/Resources/roads.geometry.json"))["roads"]["rd-hicks"]
p = g.get("points") or g.get("line")
print(" ".join(f"{a[0]:.6f},{a[1]:.6f}" for a in p))
PY
)
set -- $LINE
echo "Demo road: $# points"
xcrun simctl location "$UDID" set "$1"
pic() {
  xcrun simctl io "$UDID" screenshot "c-$1.png" >/dev/null 2>&1
  sips -s format jpeg -s formatOptions 60 -Z 1000 "c-$1.png" --out "c-$1.jpg" >/dev/null
  echo "::group::SCREENSHOT $1 (base64 jpeg)"; base64 -i "c-$1.jpg"; echo "::endgroup::"
}
launch() {
  xcrun simctl terminate "$UDID" $ID 2>/dev/null
  xcrun simctl launch --stdout="$PWD/course.out" "$UDID" $ID -SWTab roads -SWCourses "$1" >/dev/null &
}
for s in list detail builder; do launch $s; sleep 45; pic "$s"; done
: > course.out
launch drive
for _ in $(seq 60); do grep -q "COURSE \(plan\|no plan\)" course.out && break; sleep 3; done
sleep 8
xcrun simctl location "$UDID" start --speed=22 --interval=1 $LINE
sleep 100; pic running
for _ in $(seq 90); do grep -q "COURSE finished" course.out && break; sleep 5; done
sleep 6; pic finished
grep -E "COURSE|NAV (LEG|REROUTE|ARRIVED|ERROR)|HISTORY" course.out
grep -q "NAV LEG" course.out && grep -q "COURSE finished" course.out
