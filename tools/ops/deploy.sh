#!/bin/bash
# Deploys from a checkout of the content branch.
#   tools/ops/deploy.sh site <checkout>
#   tools/ops/deploy.sh function <checkout> <name>
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
case "$1" in
site)
  OUT="$(mktemp -d)"
  python3 "$HERE/website.py" "$2/website" "$OUT"
  cd "$OUT"
  npx --yes wrangler@4.177.0 deploy --config wrangler.json --autoconfig=false --keep-vars
  sleep 10
  for p in "" privacy terms safety support; do
    curl -sf -o /dev/null "https://curvecrew.com/$p" && echo "ok /$p" || { echo "FAILED: /$p doesn't load"; exit 1; }
  done
  [ "$(curl -s -o /dev/null -w '%{http_code}' https://curvecrew.com/no-such-page)" = 404 ]
  if [ -f "$OUT/public/.well-known/apple-app-site-association" ]; then
    # Convoy links: Apple wants this file as JSON, with no redirect.
    [ "$(curl -s -o "$OUT/aasa" -w '%{http_code} %{content_type}' https://curvecrew.com/.well-known/apple-app-site-association)" = "200 application/json" ] \
      && cmp -s "$OUT/aasa" "$OUT/public/.well-known/apple-app-site-association" && echo "ok convoy link file" || { echo "FAILED: the convoy link file isn't right"; exit 1; }
    curl -sf -o /dev/null https://curvecrew.com/join && echo "ok /join" || { echo "FAILED: /join doesn't load"; exit 1; }
  fi
  curl -sf https://curvecrew.com/ | sed 's/<script[^>]*cloudflareinsights[^>]*><\/script>//' > "$OUT/live.html"
  cmp -s "$OUT/live.html" "$OUT/public/index.html" && echo "The live home page matches the branch" \
    || echo "The live home page differs from the branch (Cloudflare may add its analytics tag); check it"
  ;;
function)
  [[ "$3" =~ ^[a-z][a-z0-9-]*$ && -d "$2/supabase/functions/$3" ]] || { echo "FAILED: no function called $3"; exit 1; }
  FLAG="$(python3 "$HERE/db.py" jwt "$3")"
  npx --yes supabase@3.8.0 functions deploy "$3" --remote=fmfqddazhjuqrdtvhekk --use-api $FLAG --yes --workdir "$2"
  python3 "$HERE/db.py" status | grep "EDGE FUNCTION $3 "
  ;;
esac
