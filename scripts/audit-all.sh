#!/usr/bin/env bash
# Audit one odds fixture against EVERY rules file (data/rules-*.txt) — i.e. test
# several templates at once.
#   scripts/audit-all.sh [ODDS_JSON]
set -u
ODDS="${1:-data/odds.json}"
for r in data/rules-*.txt; do
  echo "################################################################"
  echo "## TEMPLATE: $r"
  echo "################################################################"
  stack run cop-odds-demo -- "$ODDS" "$r" --audit
  echo ""
done
