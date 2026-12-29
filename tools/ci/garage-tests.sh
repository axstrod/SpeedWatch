#!/bin/bash
# Opens and scrolls Garage and You with a heavy user's data in an optimized build,
# and logs the app's memory every second. The main thread gets a real iPhone's
# 1 MB stack (simulators allow 8 MB). STEP=build only builds, STEP=test only tests,
# so an app from the TestFlight Xcode can run on a newer iOS on another Mac.
# Log: garage.log. Memory: memory.csv. Screenshots: uishots/.
set -uo pipefail
exec > >(tee report.txt) 2>&1
xcodebuild -version
SCHEMES=SpeedWatch.xcodeproj/xcshareddata/xcschemes
WATCH=""
trap 'rm -f "$SCHEMES/ReleaseUI.xcscheme"; [ -z "$WATCH" ] || kill "$WATCH" 2>/dev/null' EXIT
sed 's/<TestAction buildConfiguration = "Debug"/<TestAction buildConfiguration = "Release"/' \
  "$SCHEMES/SpeedWatch.xcscheme" > "$SCHEMES/ReleaseUI.xcscheme"
mkdir -p uishots crashes
touch crashes/.start
STEP="${STEP:-all}"
if [ "$STEP" != test ]; then
# DEBUG only turns on the -SW launch arguments (Premium without a purchase); the code is still optimized.
xcodebuild build-for-testing -project SpeedWatch.xcodeproj -scheme ReleaseUI -configuration Release \
  -destination "generic/platform=iOS Simulator" -derivedDataPath build-garage ONLY_ACTIVE_ARCH=NO ARCHS="${ARCH:-$(uname -m)}" \
  ENABLE_TESTABILITY=YES SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG CRASH_REPORT' \
  'OTHER_LDFLAGS=$(inherited) $(STACK_FLAG_$(TARGET_NAME))' STACK_FLAG_SpeedWatch=-Wl,-stack_size,0x100000 \
  'EXCLUDED_SOURCE_FILE_NAMES=*Tests.swift' 'INCLUDED_SOURCE_FILE_NAMES=CrashRecorderUITests.swift GarageMemoryUITests.swift GarageScrollUITests.swift YouPageUITests.swift PremiumTests.swift' \
  > garage.log 2>&1 || {
    grep -E "error:" garage.log | sort -u | head -15 | sed 's/^/::error title=Compile::/'; tail -30 garage.log; exit 1; }
fi
[ "$STEP" != build ] || exit 0
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
ios = sorted((k for k in d if "iOS-" in k and any(p["name"].startswith("iPhone") for p in d[k])), key=lambda k: [int(x) for x in k.split("iOS-")[1].split("-")])
k = ios[-1]
dev = next((p for p in d[k] if p["name"] == "iPhone 17 Pro"), None) or next(p for p in d[k] if p["name"].startswith("iPhone"))
print(k.split(".")[-1], dev["name"], file=sys.stderr)
print(dev["udid"])
')
APP=build-garage/Build/Products/Release-iphonesimulator/SpeedWatch.app
# With a newer Xcode: mark the app as built with the TestFlight Xcode's SDK, because
# iOS picks some behaviour by that.
if [ -n "${AS_SDK:-}" ]; then
  vtool -set-build-version iossim 17.0 "$AS_SDK" -replace -output app.bin "$APP/SpeedWatch" && cat app.bin > "$APP/SpeedWatch" && rm app.bin
  codesign --force --sign - --preserve-metadata=entitlements,identifier "$APP"
  otool -l "$APP/SpeedWatch" | grep -A5 LC_BUILD_VERSION
fi
echo "main thread stack:"; otool -l "$APP/SpeedWatch" | grep -A4 LC_MAIN | grep stacksize
otool -l "$APP/SpeedWatch" | grep -q "stacksize 1048576" || { echo "::error::the 1 MB stack was not applied"; exit 1; }
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl install "$UDID" "$APP"
xcrun simctl privacy "$UDID" grant location com.axstrod.SpeedWatch || true
xcrun simctl location "$UDID" set 37.3382,-121.8863 || true
# A car photo the size the app saves (1600 px).
python3 -c '
import os
w, h = 1600, 1200
open("photo.ppm", "wb").write(b"P6 %d %d 255\n" % (w, h) + os.urandom(w * 3) * h)'
sips -s format jpeg -s formatOptions 85 photo.ppm --out photo.jpg >/dev/null
python3 tools/ci/garage-seed.py "$(xcrun simctl get_app_container "$UDID" com.axstrod.SpeedWatch data)" photo.jpg || exit 1
( while true; do
    P=$(pgrep -f "SpeedWatch.app/SpeedWatch" | head -1)
    [ -z "$P" ] || echo "$(date +%H:%M:%S),$P,$(ps -o rss=,%cpu= -p "$P" | awk '{printf "%d,%s", $1/1024, $2}')"
    sleep 1
  done ) > memory.csv 2>/dev/null &
WATCH=$!
status=0
RUN=$(ls build-garage/Build/Products/*.xctestrun | head -1)
for t in ${TESTS:-YouPageUITests GarageScrollUITests}; do
  echo "== $t"
  TEST_RUNNER_SCREENSHOT_DIR="$PWD/uishots" xcodebuild test-without-building -xctestrun "$RUN" \
    -destination "id=$UDID" -parallel-testing-enabled NO -only-testing:"SpeedWatchUITests/$t" \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 1800 -maximum-test-execution-time-allowance 1800 \
    < /dev/null > run.log 2>&1 || { status=1; tail -15 run.log; }
  sed -n "/^REPORT /,/^REPORT END/p" run.log | cut -c1-900 | grep -v "^$" | head -260
  grep -E "Test Case .*(passed|failed)|error:|Executed [0-9]+ test" run.log | sort -u | cut -c1-400
  cat run.log >> garage.log
done
sleep 10   # crash reports are written a little later
echo "== memory: process, seconds seen, first MB, highest MB, last MB, average CPU %"
awk -F, '$3 { if (!($2 in n)) { f[$2]=$3; o[++k]=$2 } n[$2]++; l[$2]=$3; c[$2]+=$4; if ($3>m[$2]) m[$2]=$3 }
  END { for (i=1;i<=k;i++) { p=o[i]; printf "%s %d %d %d %d %.0f\n", p, n[p], f[p], m[p], l[p], c[p]/n[p] } }' memory.csv
echo "== memory over time, every 10th second"; awk 'NR % 10 == 1' memory.csv
find ~/Library/Logs/DiagnosticReports -name "SpeedWatch*" -newer crashes/.start -exec cp {} crashes/ \; 2>/dev/null
for f in crashes/*.ips; do
  [ -f "$f" ] || continue
  echo "== CRASH $f"
  python3 - "$f" <<'PY'
import json, sys
r = json.loads(open(sys.argv[1]).read().split("\n", 1)[1])
print(r.get("captureTime"), r.get("exception"), r.get("termination"), r.get("asi"), r.get("vmRegionInfo"), r.get("osVersion"))
im = r["usedImages"]
for th in r["threads"]:
    if th.get("triggered"):
        print(len(th["frames"]), "frames")
        fs = th["frames"]
        for fr in fs[:45] + fs[45:][-45:]:
            print("  ", im[fr["imageIndex"]].get("name"), fr.get("symbol"), fr.get("sourceFile", ""), fr.get("sourceLine", ""))
PY
done
exit $status
