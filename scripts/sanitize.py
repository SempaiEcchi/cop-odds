#!/usr/bin/env python3
"""Read a raw SSE odds stream on stdin, emit a SANITIZED generic odds JSON.

The inner system never sees the source: no match ids, hosts, tokens, provider
fields, specifiers or upstream outcome ids survive. Output is a plain book of
markets with fair odds (and an optional competitor reference) per outcome:

  {
    "source": "sample",
    "markets": [
      { "key": "MATCH_WINNER_FT",
        "outcomes": [ {"fair": 1.74, "ref": 1.70}, {"fair": 7.29} ] }
    ]
  }

Market keys are normalized (uppercase, dashes -> underscores). The richest
snapshot seen wins. Nothing here is specific to any particular feed beyond the
on-the-wire shape, which lives only in this adapter script.
"""
import sys, json

def market_key(name):
    return (name or "").upper().replace("-", "_")

def num(v):
    try:
        v = float(v)
    except (TypeError, ValueError):
        return None
    return v if v > 1.0 else None

books = {}   # opaque snapshot id -> { key -> [ {fair, ref?} ] }

for line in sys.stdin:
    line = line.strip()
    if not line.startswith("data:"):
        continue
    try:
        msg = json.loads(line[5:].strip())
    except json.JSONDecodeError:
        continue
    if msg.get("type") != "odds_change":
        continue
    snap = books.setdefault(msg.get("match_id"), {})
    for mkt in (msg.get("markets") or []):
        key = market_key(mkt.get("name"))
        if not key or key in snap:        # first specifier wins
            continue
        rows = []
        for o in (mkt.get("outcomes") or []):
            fair = num(o.get("fair_odds") if o.get("fair_odds") is not None else o.get("odds"))
            if fair is None:
                continue
            row = {"fair": round(fair, 4)}
            ref = num(o.get("bet365_odds"))
            if ref is not None:
                row["ref"] = round(ref, 4)
            rows.append(row)
        if len(rows) >= 2:
            snap[key] = rows

if not books:
    sys.stderr.write("no odds captured\n")
    sys.exit(1)

# richest snapshot wins; drop the id entirely.
_, best = max(books.items(), key=lambda kv: len(kv[1]))
out = {
    "source": "sample",
    "markets": [{"key": k, "outcomes": best[k]} for k in sorted(best)],
}
json.dump(out, sys.stdout, indent=2)
sys.stdout.write("\n")
