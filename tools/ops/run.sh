#!/bin/bash
# Starts a chore on GitHub, waits, and prints its decrypted report.
#   tools/ops/run.sh <task> [argument] [content branch]
# REF=<branch> picks the branch whose tools run (default: main).
set -euo pipefail
R=repos/axstrod/speedwatch
KEY="${OPS_KEY:-/mnt/project-files/CurveCrew-ops/report-key.pem}"
BEFORE=$(gh api "$R/actions/workflows/ops.yml/runs?event=workflow_dispatch&per_page=1" -q '.workflow_runs[0].id // 0')
gh api -X POST "$R/actions/workflows/ops.yml/dispatches" -f ref="${REF:-main}" \
  -f "inputs[task]=$1" -f "inputs[argument]=${2:-}" -f "inputs[content]=${3:-}" >/dev/null
for _ in $(seq 60); do
  sleep 5
  read -r ID STATUS RESULT < <(gh api "$R/actions/workflows/ops.yml/runs?event=workflow_dispatch&per_page=1" \
    -q '.workflow_runs[0] | "\(.id) \(.status) \(.conclusion)"')
  [ "$ID" != "$BEFORE" ] && [ "$STATUS" = completed ] && break
done
echo "run $ID: $STATUS $RESULT"
JOB=$(gh api "$R/actions/runs/$ID/jobs" -q '.jobs[] | select(.conclusion != "skipped") | .id' | head -1)
LOG=$(mktemp); gh api "$R/actions/jobs/$JOB/logs" | sed 's/^[0-9T:.-]*Z //' > "$LOG"
if grep -q 'BEGIN CMS' "$LOG"; then
  sed -n '/BEGIN CMS/,/END CMS/p' "$LOG" | openssl cms -decrypt -inform PEM -inkey "$KEY"
else
  tail -40 "$LOG"
fi
rm -f "$LOG"
[ "$RESULT" = success ]
