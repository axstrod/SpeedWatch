#!/bin/bash
# Pictures of the California trails pages, plus the trail counts the app read.
set -uo pipefail
ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" build/Build/Products/Debug-iphonesimulator/SpeedWatch.app/Info.plist)
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
ios = sorted((k for k in d if "iOS-" in k), key=lambda k: [int(x) for x in k.split("iOS-")[1].split("-")])
print(next(dev["udid"] for k in reversed(ios) for dev in d[k] if dev["name"].startswith("iPhone")))
')
xcrun simctl boot "$UDID" 2>/dev/null; xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl install "$UDID" build/Build/Products/Debug-iphonesimulator/SpeedWatch.app
xcrun simctl privacy "$UDID" grant location "$ID"
mkdir -p uishots; fail=0
shot() {   # name, seconds to wait, app launch args
  name=$1; wait=$2; shift 2
  xcrun simctl terminate "$UDID" "$ID" 2>/dev/null || true
  rm -f "$name.out"
  xcrun simctl launch --stdout="$PWD/$name.out" "$UDID" "$ID" -SWTab bike "$@" >/dev/null &
  # Wait for the list (up to $wait seconds), then let the page settle; maps need longer for tiles.
  for _ in $(seq "$wait"); do grep -q CATRAILS "$name.out" 2>/dev/null && break; sleep 1; done
  case "$name" in *map*) sleep 20;; *) sleep 5;; esac
  grep -h CATRAILS "$name.out" | sed "s/^/$name: /" || { echo "$name: the trail list didn't load"; [ "$name" = warmup ] || fail=1; }
  xcrun simctl io "$UDID" screenshot "$PWD/uishots/$name.png" >/dev/null 2>&1
  sips -s format jpeg -s formatOptions 60 -Z 1100 "uishots/$name.png" --out "uishots/$name.jpg" >/dev/null
  echo "::group::SCREENSHOT $name (base64 jpeg)"; base64 -i "uishots/$name.jpg"; echo "::endgroup::"
}
shot warmup 60
shot chico 15 -SWTrailTown Chico
shot chico-map 30 -SWTrailTown Chico -SWTrailMode Map
shot chico-twisty 15 -SWTrailTown Chico -SWTrailStyle twisty -SWTrailSort twistiest
shot chico-trail 15 -SWTrailTown Chico -SWTrail "Humboldt Drop"
shot b-trail 15 -SWTrailTown Chico -SWTrail "B Trail"
shot parks 15 -SWTrailTown Chico -SWTrailMode "Bike parks"
shot dirt-chico 15 -SWTrailTown Chico -SWTrailKind dirt
shot dirt-hard 15 -SWTrailTown Auburn -SWTrailKind dirt -SWTrailStyle hard
shot dirt-map 30 -SWTrailTown Chico -SWTrailKind dirt -SWTrailMode Map
shot dirt-jumps 15 -SWTrailTown Chico -SWTrailKind dirt -SWTrailStyle jumps
shot tahoe-enduro 15 -SWTrailTown "Truckee and Tahoe" -SWTrailKind mtb -SWTrailStyle enduro -SWTrailSort descent
exit $fail
