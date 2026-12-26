#!/bin/bash
# Publishes the road files. publish.sh TILES_DIR
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
for domain in 1 0; do
  OUT="$(mktemp -d)"
  DOMAIN=$domain python3 "$HERE/publish.py" "$1" "$OUT"
  # Without permission to add roads.curvecrew.com, publish on the workers.dev address.
  if (cd "$OUT" && npx --yes wrangler@4.177.0 deploy --config wrangler.json); then
    echo "DEPLOYED domain=$domain"
    exit 0
  fi
done
exit 1
