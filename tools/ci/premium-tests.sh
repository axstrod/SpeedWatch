#!/bin/bash
# Opens the Premium page, scrolls to the end and taps Restore purchases, in a
# Release build (the kind TestFlight and the App Store get), on the newest
# iPhone simulator of every installed major iOS version. Apple's local test
# store doesn't load in the iOS 26 simulators, so with NEED_STORE=1 it installs
# iOS 18 too, and fails if the page was never tested with plans on it.
# Screenshots go to uishots/, the log to premium.log, crash reports to crashes/.
set -uo pipefail
xcodebuild -version
SCHEMES=SpeedWatch.xcodeproj/xcshareddata/xcschemes
trap 'rm -f "$SCHEMES/ReleaseUI.xcscheme"' EXIT
# The normal scheme, with its tests set to run against a Release build.
sed 's/<TestAction buildConfiguration = "Debug"/<TestAction buildConfiguration = "Release"/' \
  "$SCHEMES/SpeedWatch.xcscheme" > "$SCHEMES/ReleaseUI.xcscheme"
if [ -n "${NEED_STORE:-}" ] && ! xcrun simctl list runtimes | grep -q "iOS 18"; then
  xcodebuild -downloadPlatform iOS -buildVersion 18.6 2>&1 | tail -2
  RT=$(xcrun simctl list runtimes | grep -o "com.apple.CoreSimulator.SimRuntime.iOS-18[-0-9]*" | tail -1)
  xcrun simctl list devices available "iOS 18" 2>/dev/null | grep -q iPhone ||
    xcrun simctl create "iPhone 16 Pro" com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro "$RT"
fi
SIMS=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
v = lambda k: [int(x) for x in k.split("iOS-")[1].split("-")]
ios = sorted((k for k in d if "iOS-" in k and any(p["name"].startswith("iPhone") for p in d[k])), key=v)
newest = {}
for k in ios: newest[v(k)[0]] = k
for k in [newest[m] for m in sorted(newest)]:
    dev = next((p for p in d[k] if p["name"] == "iPhone 17 Pro"), None) or next(p for p in d[k] if p["name"].startswith("iPhone"))
    print(dev["udid"], "iOS", ".".join(map(str, v(k))), dev["name"])
')
echo "$SIMS"
: > premium.log
mkdir -p uishots crashes
touch crashes/.start
xcodebuild build-for-testing -project SpeedWatch.xcodeproj -scheme ReleaseUI -configuration Release \
  -destination "generic/platform=iOS Simulator" -derivedDataPath build-release ONLY_ACTIVE_ARCH=NO ARCHS="$(uname -m)" \
  ENABLE_TESTABILITY=YES 'EXCLUDED_SOURCE_FILE_NAMES=*Tests.swift' 'INCLUDED_SOURCE_FILE_NAMES=Premium*Tests.swift' \
  >> premium.log 2>&1 || {
    grep -E "error:" premium.log | sort -u | head -15 | sed 's/^/::error title=Compile::/'; tail -30 premium.log; exit 1; }
TESTS="-only-testing:SpeedWatchTests/PremiumTests -only-testing:SpeedWatchTests/PremiumPageTests -only-testing:SpeedWatchUITests/PremiumPageUITests"
[ -z "${ONLY:-}" ] || TESTS="-only-testing:$ONLY"   # one test, such as SpeedWatchUITests/PremiumPageUITests/test1_NoStore
status=0
while read -r UDID NAME; do
  [ -n "$UDID" ] || continue
  echo "== $NAME"
  xcrun simctl boot "$UDID" 2>/dev/null || true
  xcrun simctl bootstatus "$UDID" -b >/dev/null
  xcrun simctl install "$UDID" build-release/Build/Products/Release-iphonesimulator/SpeedWatch.app
  xcrun simctl privacy "$UDID" grant location com.axstrod.SpeedWatch || true
  TEST_RUNNER_SCREENSHOT_DIR="$PWD/uishots" \
  xcodebuild test-without-building -project SpeedWatch.xcodeproj -scheme ReleaseUI -configuration Release \
    -destination "id=$UDID" -derivedDataPath build-release -parallel-testing-enabled NO \
    $TESTS \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 420 -maximum-test-execution-time-allowance 420 \
    < /dev/null > run.log 2>&1 || status=1
  grep -E "Test Case .*(passed|failed|skipped)|Test skipped|error:|Executed [0-9]+ test" run.log | sort -u | cut -c1-400
  cat run.log >> premium.log
  xcrun simctl shutdown "$UDID" || true
done <<< "$SIMS"
if [ -n "${NEED_STORE:-}" ] && ! grep -q "PremiumPageTests testScrollAndRestore\]' passed" premium.log; then
  echo "::error::the page was never tested with plans on it"; status=1
fi
find ~/Library/Logs/DiagnosticReports -name "SpeedWatch*" -newer crashes/.start -exec cp {} crashes/ \; 2>/dev/null
for f in crashes/*.ips; do
  [ -f "$f" ] || continue
  echo "== CRASH $f"
  python3 - "$f" <<'PY'
import json, sys
t = open(sys.argv[1]).read().split("\n", 1)
r = json.loads(t[1])
print(r.get("exception"), r.get("termination"), r.get("asi"), r.get("osVersion"))
im = r["usedImages"]
for th in r["threads"]:
    if th.get("triggered"):
        for fr in th["frames"][:45]:
            print("  ", im[fr["imageIndex"]].get("name"), fr.get("symbol"), fr.get("sourceFile", ""), fr.get("sourceLine", ""))
PY
done
exit $status
