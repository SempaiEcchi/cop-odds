#!/usr/bin/env bash


# Host + token come from the environment (or a gitignored .env) — nothing secret
# is committed. Example:
#   ODDS_HOST=https://your-feed-host ODDS_TOKEN=your-token scripts/collect-odds.sh
#
# Usage: scripts/collect-odds.sh [SECONDS] [OUT]
set -u

SECS="${1:-45}"
OUT="${2:-data/odds.json}"
TOKEN="${ODDS_TOKEN:-}"
HOST="${ODDS_HOST:-}"

if [ -z "$TOKEN" ] || [ -z "$HOST" ]; then
  echo "set ODDS_HOST and ODDS_TOKEN in the environment first" >&2
  exit 2
fi

echo "collecting ${SECS}s of live odds -> $OUT (sanitized)" >&2
curl -sN --max-time "$SECS" "$HOST/api/events?token=$TOKEN" \
     -H "Accept: text/event-stream" \
| python3 scripts/sanitize.py > "$OUT.tmp"
if [ -s "$OUT.tmp" ]; then
  mv "$OUT.tmp" "$OUT"; echo "wrote $OUT" >&2
else
  rm -f "$OUT.tmp"; echo "no odds (no tradeable match) — retry later" >&2; exit 1
fi
