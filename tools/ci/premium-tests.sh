#!/bin/bash
# Opens the Premium page, scrolls to the end and taps Restore purchases, in a
# Release build (the kind TestFlight and the App Store get), on the newest
# iPhone simulator of every installed iOS version from 26 up (or the newest).
# Screenshots go to uishots/, the log to premium.log, crash reports to crashes/.
set -uo pipefail
xcodebuild -version
SCHEMES=SpeedWatch.xcodeproj/xcshareddata/xcschemes
trap 'rm -f "$SCHEMES/ReleaseUI.xcscheme"' EXIT
# The normal scheme, minus the unit tests (they need a Debug build), set to Release.
python3 - "$SCHEMES" <<'PY'
import re, sys
d = sys.argv[1]
s = open(f"{d}/SpeedWatch.xcscheme").read()
s = re.sub(r"<TestableReference(?:(?!</TestableReference>).)*SpeedWatchTests\.xctest.*?</TestableReference>", "", s, count=1, flags=re.S)
assert "SpeedWatchUITests.xctest" in s and "SpeedWatchTests.xctest" not in s
s = s.replace('<TestAction buildConfiguration = "Debug"', '<TestAction buildConfiguration = "Release"')
open(f"{d}/ReleaseUI.xcscheme", "w").write(s)
PY
SIMS=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
v = lambda k: [int(x) for x in k.split("iOS-")[1].split("-")]
ios = sorted((k for k in d if "iOS-" in k and any(p["name"].startswith("iPhone") for p in d[k])), key=v)
newest = {}
for k in ios: newest[v(k)[0]] = k
for k in [newest[m] for m in sorted(newest) if m >= 26] or ios[-1:]:
    dev = next((p for p in d[k] if p["name"] == "iPhone 17 Pro"), None) or next(p for p in d[k] if p["name"].startswith("iPhone"))
    print(dev["udid"], "iOS", ".".join(map(str, v(k))), dev["name"])
')
echo "$SIMS"
: > premium.log
mkdir -p uishots crashes
touch crashes/.start
xcodebuild build-for-testing -project SpeedWatch.xcodeproj -scheme ReleaseUI -configuration Release \
  -destination "generic/platform=iOS Simulator" -derivedDataPath build-release ONLY_ACTIVE_ARCH=NO ARCHS="$(uname -m)" \
  >> premium.log 2>&1 || {
    grep -E "error:" premium.log | sort -u | head -15 | sed 's/^/::error title=Compile::/'; tail -30 premium.log; exit 1; }
status=0
while read -r UDID NAME; do
  [ -n "$UDID" ] || continue
  echo "== $NAME"
  xcrun simctl boot "$UDID" 2>/dev/null || true
  xcrun simctl bootstatus "$UDID" -b >/dev/null
  xcrun simctl install "$UDID" build-release/Build/Products/Release-iphonesimulator/SpeedWatch.app
  xcrun simctl privacy "$UDID" grant location com.axstrod.SpeedWatch || true
  TEST_RUNNER_SCREENSHOT_DIR="$PWD/uishots" TEST_RUNNER_STOREKIT_CONFIG="$PWD/SpeedWatchTests/CurveCrew.storekit" \
  xcodebuild test-without-building -project SpeedWatch.xcodeproj -scheme ReleaseUI -configuration Release \
    -destination "id=$UDID" -derivedDataPath build-release -parallel-testing-enabled NO \
    -only-testing:SpeedWatchUITests/PremiumPageUITests \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 420 -maximum-test-execution-time-allowance 420 \
    < /dev/null > run.log 2>&1 || status=1
  grep -E "Test Case .*(passed|failed|skipped)|Test skipped|error:|Executed [0-9]+ test" run.log | sort -u | cut -c1-400
  cat run.log >> premium.log
  xcrun simctl shutdown "$UDID" || true
done <<< "$SIMS"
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
