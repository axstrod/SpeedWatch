#!/bin/bash
# Opens roads by mood in different parts of the country on a simulator, prints
# what each list found, and saves pictures in the log. Uses the app that
# unit-tests.sh built.
set -uo pipefail
APP=build/Build/Products/Debug-iphonesimulator/SpeedWatch.app
[ -x "$APP/SpeedWatch" ] || { echo "::error::no app to run"; exit 1; }
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
ios = sorted((k for k in d if "iOS-" in k), key=lambda k: [int(x) for x in k.split("iOS-")[1].split("-")])
print(next(dev["udid"] for k in reversed(ios) for dev in d[k] if dev["name"].startswith("iPhone")))
')
ID=com.axstrod.SpeedWatch
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl install "$UDID" "$APP"
xcrun simctl privacy "$UDID" grant location $ID || true
# The first test files (OpenStreetMap based, public). The real list is private, so CI never sees it.
curl -sSfL -o us-roads.tar.gz https://github.com/axstrod/SpeedWatch/releases/download/us-roads/us-roads.tar.gz && tar xzf us-roads.tar.gz
ROADS="file://$PWD/tiles/"
fail=0
shot() {   # name, seconds to wait, app launch args
  name=$1; wait=$2; shift 2
  xcrun simctl terminate "$UDID" $ID 2>/dev/null || true
  rm -f "$name.out"
  xcrun simctl launch --stdout="$PWD/$name.out" "$UDID" $ID "$@" -SWRoadsURL "$ROADS" >/dev/null &
  sleep "$wait"
  grep -E "USROADS|NEARBY|ROADASK|CONDITIONS" "$name.out" | sed "s/^/$name: /" || { echo "$name: no lines"; [ "$name" = warmup ] || fail=1; }
  xcrun simctl io "$UDID" screenshot "$name.png" >/dev/null 2>&1
  sips -s format jpeg -s formatOptions 60 -Z 1100 "$name.png" --out "$name.jpg" >/dev/null
  echo "::group::SCREENSHOT $name (base64 jpeg)"; base64 -i "$name.jpg"; echo "::endgroup::"
}
# The first launch only wakes the simulator up; it opens no list, so it prints nothing.
shot warmup 60 -SWTab roads
shot la-twisty 45 -SWTab roads -SWBayArea twisty -SWOrigin 34.05,-118.24
shot sandiego-calm 35 -SWTab roads -SWBayArea calm -SWOrigin 32.72,-117.16
shot smokies-views 35 -SWTab roads -SWBayArea views -SWOrigin 35.6,-83.5
shot bay-redwoods 35 -SWTab roads -SWBayArea redwoods -SWOrigin 37.3382,-121.8863
shot la-free 35 -SWTab roads -SWBayArea coast -SWOrigin 34.05,-118.24 -SWPremium NO
grep -h -iE "fatal error|terminating" ./*.out && fail=1
exit $fail
