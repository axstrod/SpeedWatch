#!/bin/bash
# Runs a command and prints its output encrypted, because this repository's logs
# are public. Only the project's own key can open it; see docs/Ops.md.
#   tools/ops/private.sh <command> [arguments]
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$(mktemp)"
"$@" > "$OUT" 2>&1
CODE=$?
echo "Finished with exit code $CODE"
openssl cms -encrypt -aes256 -binary -outform PEM -in "$OUT" "$HERE/report-cert.pem"
rm -f "$OUT"
exit $CODE
