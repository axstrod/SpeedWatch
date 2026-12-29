#!/bin/bash
# Pictures of the custom drives screens, then a simulated run of the demo drive
# (Hicks Road, three pins, 7.9 miles). Needs the debug build unit-tests.sh leaves in build/.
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
g = json.load(open("SpeedWatch/Resources/drives.geometry.json"))["roads"]["sv-hicks"]
p = g["points"]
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
  xcrun simctl launch --stdout="$PWD/course.out" --stderr="$PWD/course.err" "$UDID" $ID -SWTab roads -SWCourses "$@" >/dev/null &
}
START=$(mktemp)
[ "${PICTURES:-yes}" = yes ] && for s in list detail builder; do launch $s; sleep 45; pic "$s"; done
: > course.out
# The live map gets its own short picture; a long moving map crashes the test Mac's
# simulated graphics (SimMetalHost) and iOS then closes the app.
if [ "${PICTURES:-yes}" = yes ]; then
  launch drive
  for _ in $(seq 60); do grep -q "COURSE \(plan\|no plan\)" course.out && break; sleep 3; done
  xcrun simctl location "$UDID" start --speed=22 --interval=1 $LINE
  sleep 50; pic running
  xcrun simctl location "$UDID" set "${LINE%% *}"
fi
: > course.out
if [ "${DEBUGGER:-no}" = yes ]; then launch drive; else launch drive -SWCoursesNoMap YES; fi
for _ in $(seq 60); do grep -q "COURSE \(plan\|no plan\)" course.out && break; sleep 3; done
sleep 8
# A debugger says where the app stopped even when no crash report is written.
if [ "${DEBUGGER:-no}" = yes ]; then
  LINE="${*:128}"   # from about half a mile before pin 2: only the move to the next pin
  sudo DevToolsSecurity -enable >/dev/null 2>&1
  APPPID=$(pgrep -nf "SpeedWatch.app/SpeedWatch"); echo "App process $APPPID"
  sudo xcrun lldb --batch -p "$APPPID" -o "process handle SIGPIPE -n false -p true -s false" -o continue \
    -k "thread info" -k "bt 90" > lldb.out 2>&1 &
  LLDB=$!
  sleep 25
  tail -n +1 -f lldb.out | cut -c1-420 & TAIL=$!
fi
xcrun simctl location "$UDID" start --speed=22 --interval=1 $LINE
# No pipe into grep -q: with pipefail the broken pipe looks like a closed app.
alive() { local l; l=$(xcrun simctl spawn "$UDID" launchctl list 2>/dev/null) || return 0; [[ $l == *"$ID"* ]]; }
END=$((SECONDS + $([ "${DEBUGGER:-no}" = yes ] && echo 300 || echo 840)))
while [ $SECONDS -lt $END ]; do
  grep -q "COURSE finished" course.out && break
  P=$(pgrep -nf "SpeedWatch.app/SpeedWatch")
  echo "$(date -u +%T) app ${P:-gone} MB $(ps -o rss= -p "${P:-0}" | awk '{print int($1/1024)}') cpu $(ps -o %cpu= -p "${P:-0}") said: $(grep -v "NAV ROUTE" course.out | tail -1 | cut -c1-90)"
  [ -n "${LLDB:-}" ] && ! kill -0 "$LLDB" 2>/dev/null && { echo "THE DEBUGGER ENDED"; break; }
  if ! alive; then sleep 5; alive || { echo "THE APP CLOSED at $(date -u +%T)"; break; }; fi
  sleep 8
done
grep -q "COURSE finished" course.out || sudo sample "$(pgrep -nf "SpeedWatch.app/SpeedWatch")" 2 2>/dev/null | head -70
[ -n "${TAIL:-}" ] && kill "$TAIL" 2>/dev/null
sleep 6; pic finished
# Why iOS ended the app, when it did (no crash report is written for that).
grep -q "COURSE finished" course.out || { echo "== what iOS said about the app"
  xcrun simctl spawn "$UDID" log show --last 6m --style compact --predicate '(process == "SpringBoard" OR process == "runningboardd" OR process == "ReportCrash" OR process == "launchd_sim") AND eventMessage CONTAINS[c] "axstrod" AND (eventMessage CONTAINS[c] "terminat" OR eventMessage CONTAINS[c] "exit" OR eventMessage CONTAINS[c] "kill" OR eventMessage CONTAINS[c] "watchdog" OR eventMessage CONTAINS[c] "crash" OR eventMessage CONTAINS[c] "signal")' 2>&1 | tail -30 | cut -c1-700
  echo "== last errors in the app"
  xcrun simctl spawn "$UDID" log show --last 6m --style compact --predicate 'process == "SpeedWatch" AND messageType >= 16' 2>&1 | tail -30 | cut -c1-500; }
echo "== what the app said"; grep -vE "NAV ROUTE" course.out | tail -60 | cut -c1-300
echo "== errors"; tail -25 course.err | cut -c1-400
sleep 45   # crash reports are written a little later
ls -lt ~/Library/Logs/DiagnosticReports | head -8
find ~/Library/Logs/DiagnosticReports -name "SpeedWatch*" -newer "$START" 2>/dev/null | while read -r f; do
  echo "== CRASH $f"
  python3 - "$f" <<'PY'
import json, sys
r = json.loads(open(sys.argv[1]).read().split("\n", 1)[1])
print(r.get("captureTime"), r.get("exception"), r.get("termination"), r.get("asi"), r.get("osVersion"))
im = r["usedImages"]
for th in r["threads"]:
    if th.get("triggered"):
        for fr in th["frames"][:60]:
            print("  ", im[fr["imageIndex"]].get("name"), fr.get("symbol"), fr.get("sourceFile", ""), fr.get("sourceLine", ""))
PY
done
grep -q "NAV LEG" course.out && grep -q "COURSE finished" course.out
