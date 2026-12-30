#!/bin/bash
# Traffic signs layer. PART=tests runs all unit tests; PART=shots turns the layer on
# in the simulator, takes pictures, and logs the app's memory while the map moves
# with the layer off and on. Whole log: signs.log.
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
  -destination "id=$UDID" -derivedDataPath build > signs.log 2>&1 || {
    grep -E "error:" signs.log | sort -u | head -20 | sed 's/^/::error title=Compile::/'; tail -20 signs.log; exit 1; }
grep -E "(TrafficSignLayer|MapScreen)\.swift.*warning:" signs.log | sort -u
xcrun simctl bootstatus "$UDID" -b >/dev/null
run() { xcodebuild test-without-building -project SpeedWatch.xcodeproj -scheme SpeedWatch -destination "id=$UDID" \
  -derivedDataPath build -parallel-testing-enabled NO -test-timeouts-enabled YES "$@"; }
status=0
if [ "${PART:-tests}" = tests ]; then
  run -only-testing:SpeedWatchTests -default-test-execution-time-allowance 120 -maximum-test-execution-time-allowance 180 >> signs.log 2>&1 || status=$?
  grep -E "error:|Test Case .*failed|Test Case .*TrafficSignLayer.*passed|Executed [0-9]+ test|TEST .*(SUCCEEDED|FAILED)" signs.log | sort -u | head -80
  grep -E "error:" signs.log | sort -u | head -15 | cut -c1-900 | sed 's/^/::error title=Test::/'
  exit $status
fi
ID=com.axstrod.SpeedWatch
xcrun simctl install "$UDID" build/Build/Products/Debug-iphonesimulator/SpeedWatch.app
xcrun simctl privacy "$UDID" grant location "$ID" || true
xcrun simctl location "$UDID" set 37.3382,-121.8863 || true
mkdir -p uishots
T=-only-testing:SpeedWatchUITests/TrafficSignsUITests
case "$PART" in       # shots does both halves
  pictures) ONLY=($T/test1_ChooseWhatShows $T/test1b_Hybrid) ;;
  memory) ONLY=($T/test2_MoveWithoutSigns $T/test3_MoveWithSigns) ;;
  *) ONLY=($T) ;;
esac
( while true; do
    P=$(pgrep -f "SpeedWatch.app/SpeedWatch" | head -1)
    [ -z "$P" ] || echo "$(date +%s) $(ps -o rss= -p "$P" | awk '{printf "%d", $1/1024}')"
    sleep 1
  done ) > memory.txt 2>/dev/null &
WATCH=$!
TEST_RUNNER_SCREENSHOT_DIR="$PWD/uishots" run "${ONLY[@]}" \
  -default-test-execution-time-allowance 900 -maximum-test-execution-time-allowance 900 > ui.log 2>&1 || status=$?
kill "$WATCH"
grep -E "MEMORY PINS|error:|Test Case .*(passed|failed)|Executed [0-9]+ test" ui.log | sort -u | cut -c1-500 | head -30
python3 - <<'PY'
import re
m = [tuple(map(int, l.split())) for l in open("memory.txt") if len(l.split()) == 2]
log = open("ui.log", errors="replace").read()
for n, a in re.findall(r"MEMORY START (\w+) (\d+)", log):
    e = re.search(rf"MEMORY END {n} (\d+)", log)
    v = [x for t, x in m if int(a) <= t <= (int(e[1]) if e else 1 << 40)]
    if v: print(f"MEMORY signs {n}: first {v[0]} MB, highest {max(v)} MB, last {v[-1]} MB, {len(v)} s; every 15 s: {v[::15]}")
for l in re.findall(r"MEMORY PINS .*", log): print(l)
PY
for f in uishots/*.png; do
  [ -f "$f" ] || continue
  n=$(basename "$f" .png)
  sips -s format jpeg -s formatOptions 60 -Z 1100 "$f" --out "$n.jpg" >/dev/null
  echo "SCREENSHOT $n"; base64 -i "$n.jpg" | fold -w 4000; echo "SCREENSHOT END"
done
exit $status
