#!/bin/bash
# Starts a chore on GitHub, waits, and prints its decrypted report.
#   tools/ops/run.sh <task> [argument] [content branch]
# REF=<branch> picks the branch whose tools run (default: main).
set -euo pipefail
R=repos/axstrod/speedwatch
KEY="${OPS_KEY:-/mnt/project-files/CurveCrew-ops/report-key.pem}"
TAG="$(date +%s)-$RANDOM$RANDOM"
gh api -X POST "$R/actions/workflows/ops.yml/dispatches" -f ref="${REF:-main}" \
  -f "inputs[task]=$1" -f "inputs[argument]=${2:-}" -f "inputs[content]=${3:-}" -f "inputs[tag]=$TAG" >/dev/null
# Other threads start runs too, so find ours by its tag.
ID="" STATUS="" RESULT=""
for _ in $(seq 100); do
  sleep 3
  read -r ID STATUS RESULT < <(gh api "$R/actions/workflows/ops.yml/runs?event=workflow_dispatch&per_page=20" \
    -q ".workflow_runs[] | select(.display_title | contains(\"$TAG\")) | \"\(.id) \(.status) \(.conclusion)\"") || true
  [ "$STATUS" = completed ] && break
done
[ "$STATUS" = completed ] || { echo "run ${ID:-not found} hasn't finished; check it before starting another"; exit 1; }
echo "run $ID: $STATUS $RESULT"
JOB=$(gh api "$R/actions/runs/$ID/jobs" -q '.jobs[] | select(.conclusion != "skipped") | .id' | head -1)
LOG=$(mktemp); gh api "$R/actions/jobs/$JOB/logs" | sed $'s/^\xef\xbb\xbf//; s/^[0-9T:.-]*Z //' > "$LOG"
if grep -q 'BEGIN CMS' "$LOG"; then
  sed -n '/BEGIN CMS/,/END CMS/p' "$LOG" | openssl cms -decrypt -inform PEM -inkey "$KEY"
else
  tail -40 "$LOG"
fi
rm -f "$LOG"
[ "$RESULT" = success ]
