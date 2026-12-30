#!/bin/bash
# Opens roads by mood in different parts of the country on a simulator, prints
# what each list found, and saves pictures in the log. Uses the app that
# unit-tests.sh built.
#   roads-shots.sh        everything
#   roads-shots.sh live   only the 12 places from the live server (about 10 minutes)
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
if [ "${1:-}" != live ]; then
# The first test files (OpenStreetMap based, public). The real list is private, so CI never sees it.
curl -sSfL -o us-roads.tar.gz https://github.com/axstrod/SpeedWatch/releases/download/us-roads/us-roads.tar.gz && tar xzf us-roads.tar.gz
ROADS="file://$PWD/tiles/"
fi
fail=0
shot() {   # name, seconds to wait, app launch args
  name=$1; wait=$2; shift 2
  xcrun simctl terminate "$UDID" $ID 2>/dev/null || true
  rm -f "$name.out"
  xcrun simctl launch --stdout="$PWD/$name.out" "$UDID" $ID "$@" -SWRoadsURL "$ROADS" >/dev/null &
  sleep "$wait"
  grep -E "USROADS|NEARBY|ROADASK|CONDITIONS" "$name.out" | sed "s/^/$name: /" || { echo "$name: no lines"; [ "$name" = warmup ] || fail=1; }
  xcrun simctl io "$UDID" screenshot "$PWD/$name.png" >/dev/null 2>&1
  sips -s format jpeg -s formatOptions 60 -Z 1100 "$name.png" --out "$name.jpg" >/dev/null
  echo "::group::SCREENSHOT $name (base64 jpeg)"; base64 -i "$name.jpg"; echo "::endgroup::"
}
# The first launch only wakes the simulator up; it opens no list, so it prints nothing.
ROADS="${ROADS:-}" shot warmup 60 -SWTab roads
if [ "${1:-}" != live ]; then
shot la-twisty 45 -SWTab roads -SWBayArea twisty -SWOrigin 34.05,-118.24
shot sandiego-calm 35 -SWTab roads -SWBayArea calm -SWOrigin 32.72,-117.16
shot smokies-views 35 -SWTab roads -SWBayArea views -SWOrigin 35.6,-83.5
shot bay-redwoods 35 -SWTab roads -SWBayArea redwoods -SWOrigin 37.3382,-121.8863
shot la-free 35 -SWTab roads -SWBayArea coast -SWOrigin 34.05,-118.24 -SWPremium NO
fi
# The real, private list from the server, around the country. This log is public, so it
# gets counts only; pictures are encrypted for the project's key (tools/ops/report-cert.pem).
mkdir -p live
live() {   # name, mood, origin, fewest roads that make sense there
  xcrun simctl terminate "$UDID" $ID 2>/dev/null || true
  rm -f live.out
  xcrun simctl launch --stdout="$PWD/live.out" "$UDID" $ID -SWTab roads -SWBayArea "$2" -SWOrigin "$3" >/dev/null &
  # The list is final once it's printed after the download.
  for _ in $(seq 30); do sleep 2; sed -n '/USROADS/,$p' live.out 2>/dev/null | grep -q NEARBY && break; done
  sleep 3
  sed -n -E "s/ first=.*//; s/^.*(USROADS|NEARBY)/live $1: \1/p" live.out
  grep -q "USROADS squares=[1-9]" live.out && ! grep -qE "failed=true|limited=true" live.out || { echo "live $1: didn't load from the server"; fail=1; }
  n=$(sed -n -E 's/.* total=([0-9]+).*/\1/p' live.out | tail -1)
  [ "${n:-0}" -ge "$4" ] || { echo "live $1: only ${n:-0} roads"; fail=1; }
  xcrun simctl io "$UDID" screenshot "$PWD/shot.png" >/dev/null 2>&1
  sips -s format jpeg -s formatOptions 60 -Z 1100 shot.png --out "live/$1.jpg" >/dev/null
}
# The server gives one account 60 new squares a day, so start a new account now and then.
fresh() { xcrun simctl terminate "$UDID" $ID 2>/dev/null || true; xcrun simctl keychain "$UDID" reset; }
fresh
live atlanta twisty 33.75,-84.39 10
live denver views 39.74,-104.99 10
live seattle redwoods 47.61,-122.33 10
fresh
live newyork redwoods 40.71,-74.0 10
live pittsburgh twisty 40.44,-79.99 10
live austin calm 30.27,-97.74 0   # few calm roads: suggests other moods
fresh
live nashville quiet 36.16,-86.78 10
live phoenix quiet 33.45,-112.07 5
live vermont calm 44.26,-72.58 5
fresh
live anchorage views 61.22,-149.9 1
live honolulu coast 21.31,-157.86 1
live desmoines calm 41.6,-93.6 0
tar cf live.tar live
openssl cms -encrypt -aes256 -binary -outform PEM -in live.tar tools/ops/report-cert.pem
grep -h -iE "fatal error|terminating" ./*.out && fail=1
exit $fail
