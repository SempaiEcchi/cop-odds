#!/usr/bin/env bash
# Audit the pricing policy against a sanitized odds fixture.
# No login — if no fixture exists (or --fresh given) it collects one first via
# the read-only feed token, then runs the inner system on the generic JSON.
#
# Usage: scripts/audit.sh [ODDS_JSON] [RULES] [--fresh] [SECONDS]
set -u

ODDS="${1:-data/odds.json}"
RULES="${2:-data/rules.txt}"
FRESH=0; SECS=45
for a in "$@"; do [ "$a" = "--fresh" ] && FRESH=1; done

if [ "$FRESH" = 1 ] || [ ! -s "$ODDS" ]; then
  ./scripts/collect-odds.sh "$SECS" "$ODDS" || exit 1
fi

stack run cop-odds-demo -- "$ODDS" "$RULES" --audit
