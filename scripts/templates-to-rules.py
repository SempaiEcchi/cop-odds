#!/usr/bin/env python3
"""Convert pulled league templates into cop-odds rules files.

Reads a league.json (array of templates), and for each named template writes a
rules file. Targets come from the template, but are FLOORED at a minimum
overround (default 110) — we never aim for a 100 % book.

Usage:
  scripts/templates-to-rules.py league.json "Inplay Standard"  data/rules-inplay-standard.txt
  scripts/templates-to-rules.py league.json --all              data/

Nothing here logs in or knows any host; the league.json is fetched separately.
"""
import json, sys, re

FLOOR = 110

def slug(name):
    return re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")

def emit(t, out):
    markets = t.get("inplay") or t.get("prematch") or {}
    ladder = t.get("oddsLadderTemplate") or "fbmax50"
    rows = []
    for k, cfg in markets.items():
        ms = cfg.get("margins") or []
        f = ms[0] if ms else {}
        over = max(int(f.get("overround") or 0), FLOOR)   # never below the floor
        pp = f.get("permissiblePairsTemplate")
        rows.append((k, float(over), f'Just "{pp}"' if pp else "Nothing"))
    with open(out, "w") as o:
        o.write(f'-- GENERATED from template "{t["name"]}" (targets floored at {FLOOR} %).\n')
        o.write("-- ( [ (market,(targetPct,pairsId?)) ], defaultPct, globalLadderId? )\n")
        for i, (k, over, pp) in enumerate(rows):
            lead = "( [ " if i == 0 else "  , "
            o.write(f'{lead}("{k}", ({over}, {pp}))\n')
        o.write(f'  ]\n, {float(FLOOR)}\n, Just "{ladder}"\n)\n')
    print(f"wrote {out}  ({len(rows)} markets, ladder {ladder})")

league = json.load(open(sys.argv[1]))
if sys.argv[2] == "--all":
    outdir = sys.argv[3].rstrip("/")
    for t in league:
        emit(t, f"{outdir}/rules-{slug(t['name'])}.txt")
else:
    name, out = sys.argv[2], sys.argv[3]
    emit({t["name"]: t for t in league}[name], out)
