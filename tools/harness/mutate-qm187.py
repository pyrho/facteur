#!/usr/bin/env python3
"""mutate-qm187.py -- RETIRED by QM-199 (2026-12-10). NOT in mutations.sh.

QM-187 proved the LOW STOCK hover could not drift from its sentence (one pass,
no legacy name reader, no click on a notice). The strip and its hover
(`Main.BuildLowStrip` / `LowStockLines` / `LowTipName` / `Main.lowPass`) are
retired with the account-wide floor:

  second    the hover asks Judge.StockPass() again    -> there is no hover
  barename  the name read falls back to GetItemInfo   -> there is no name read
  click     the strip gains an OnClick                -> there is no strip

The window hover that remains (STOCK's "one line per character") is pinned in
stockux [5]/[11], and its `needs` segment is now absent because the pass it read
is gone -- the retirement, pinned by comparing the drawn line.
"""
import sys

print("mutate-qm187.py: RETIRED by QM-199 -- the LOW STOCK strip is gone; "
      "stockux [5]/[11] pin the surviving STOCK hover.")
sys.exit(0)
