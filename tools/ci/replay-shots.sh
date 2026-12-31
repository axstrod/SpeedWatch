#!/bin/bash
# Pictures and short clips of the drive replay and the road video try-out.
# This log is public, so they are encrypted for the project's key (tools/ops/report-cert.pem).
set -uo pipefail
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
ios = sorted((k for k in d if "iOS-" in k), key=lambda k: [int(x) for x in k.split("iOS-")[1].split("-")])
print(next(dev["udid"] for k in reversed(ios) for dev in d[k] if dev["name"].startswith("iPhone")))
')
xcrun simctl boot "$UDID" 2>/dev/null || true
xcodebuild build -project SpeedWatch.xcodeproj -scheme SpeedWatch -destination "id=$UDID" -derivedDataPath build > replay.log 2>&1 || {
  grep -E "error:" replay.log | sort -u | head -20 | sed 's/^/::error title=Compile::/'; tail -20 replay.log; exit 1; }
grep -E "(Replay[A-Za-z]*|RoadVideoPreview|Flyover)\.swift.*warning:" replay.log | sort -u
xcrun simctl bootstatus "$UDID" -b >/dev/null
ID=com.axstrod.SpeedWatch
xcrun simctl install "$UDID" build/Build/Products/Debug-iphonesimulator/SpeedWatch.app
xcrun simctl privacy "$UDID" grant location-always $ID || true
xcrun simctl location "$UDID" set 37.3352,-121.8890 || true
mkdir -p shots; fail=0
for p in ${SHOTS:-drivereplay replayrain replaynight roadvideo}; do
  xcrun simctl terminate "$UDID" $ID 2>/dev/null || true
  xcrun simctl launch --stdout="$PWD/$p.out" --stderr="$PWD/$p.out" "$UDID" $ID -SWTab garage -SWGarage $p >/dev/null
  sleep 25
  xcrun simctl io "$UDID" recordVideo --codec h264 --force "$p.mov" >/dev/null 2>&1 & R=$!; echo "$(date +%T) $p"
  sleep 4; xcrun simctl io "$UDID" screenshot "$PWD/$p.png" >/dev/null 2>&1; sleep 10
  # Background jobs can ignore an interrupt, so never wait for one for good.
  kill -INT $R; for _ in $(seq 15); do kill -0 $R 2>/dev/null || break; sleep 1; done
  kill -0 $R 2>/dev/null && { echo "$p: the recorder didn't stop"; kill -TERM $R; sleep 2; kill -9 $R 2>/dev/null; }
  sips -s format jpeg -s formatOptions 70 -Z 1400 "$p.png" --out "shots/$p.jpg" >/dev/null
  perl -e 'alarm 60; exec @ARGV' avconvert --preset Preset1280x720 --source "$p.mov" --output "shots/$p.mp4" --replace >/dev/null 2>&1 || echo "$p: no clip"
  grep -E "REPLAY|ROADVIDEO|Fatal" "$p.out" | head -5
  up=$(xcrun simctl spawn "$UDID" launchctl list 2>/dev/null || true)
  [[ $up == *"$ID"* ]] || { echo "::error::$p: the app isn't running"; fail=1; }
done
ls -l shots
tar cf shots.tar shots
openssl cms -encrypt -aes256 -binary -outform PEM -in shots.tar tools/ops/report-cert.pem
exit $fail
