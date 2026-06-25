#!/usr/bin/env python3
"""Regenerate src/Cop/Seed.hs from the bets-pass manager seed migration.

Usage: scripts/extract-seed.py /path/to/bets-pass/src/main/resources/db/migration/V5__template_system.sql > src/Cop/Seed.hs
"""
import re, json, sys

sql = open(sys.argv[1]).read()

ladders = []
for m in re.finditer(r"INSERT INTO odds_ladder_templates.*?VALUES\s*\(\s*'([^']+)'.*?'(\[[^\]]*\])'::jsonb", sql, re.S):
    ladders.append((m.group(1), json.loads(m.group(2))))

pairs = []
for m in re.finditer(r"INSERT INTO permissible_pairs_templates.*?VALUES\s*\(\s*'([^']+)'.*?'(\[.*?\])'::jsonb", sql, re.S):
    data = json.loads(m.group(2))
    ps = [(float(k), float(v)) for obj in data for k, v in obj.items()]
    pairs.append((m.group(1), ps))

def hd(x):
    return repr(float(x))

out = sys.stdout
out.write("-- GENERATED from bets-pass V5__template_system.sql (manager system seed).\n")
out.write("-- Real odds ladders + permissible pairs. Regenerate with scripts/extract-seed.py.\n")
out.write("module Cop.Seed (ladders, pairs) where\n\n")
out.write("-- | Ladder id -> allowed prices.\n")
out.write("ladders :: [(String, [Double])]\n")
for i, (tid, arr) in enumerate(ladders):
    lead = "ladders =\n  [ " if i == 0 else "  , "
    out.write(f'{lead}("{tid}", [{", ".join(hd(x) for x in arr)}])\n')
out.write("  ]\n\n")
out.write("-- | Pairs id -> list of legal (home, away) price pairs.\n")
out.write("pairs :: [(String, [(Double, Double)])]\n")
for i, (tid, ps) in enumerate(pairs):
    lead = "pairs =\n  [ " if i == 0 else "  , "
    body = ", ".join(f"({hd(h)}, {hd(a)})" for h, a in ps)
    out.write(f'{lead}("{tid}", [{body}])\n')
out.write("  ]\n")
