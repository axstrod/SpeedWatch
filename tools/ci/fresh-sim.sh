#!/bin/bash
# Reboots the booted simulator so a step starts clean. On slow GitHub runners an
# earlier step (3D previews, screenshots) can leave the simulator wedged, and every
# later step then sits silent until its timeout. Each command is capped.
tmo() { perl -e 'alarm shift; exec @ARGV' "$@"; }   # macOS has no coreutils timeout
UDID=$(xcrun simctl list devices booted -j | python3 -c 'import json,sys; d=[d["udid"] for v in json.load(sys.stdin)["devices"].values() for d in v]; print(d[0] if d else "")')
if [ -z "$UDID" ]; then
  UDID=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print([d["udid"] for k,v in json.load(sys.stdin)["devices"].items() if "iOS" in k for d in v if "iPhone" in d["name"]][0])')
fi
start=$(date +%s)
tmo 60 xcrun simctl shutdown "$UDID" 2>/dev/null || { echo "shutdown stuck, killing simulator services"; killall -9 Simulator com.apple.CoreSimulator.CoreSimulatorService 2>/dev/null; sleep 5; }
tmo 120 xcrun simctl boot "$UDID" 2>/dev/null || true
tmo 420 xcrun simctl bootstatus "$UDID" -b >/dev/null 2>&1 || echo "bootstatus did not finish"
echo "simulator $UDID rebooted in $(( $(date +%s) - start )) s"
