#!/usr/bin/env python3
"""mutate-qm101.py -- RETIRED by QM-199 (2026-12-10). NOT in mutations.sh.

QM-101 proved the "blocked floor" rule: a floor whose fill was blocked recorded
the blocker, instead of claiming every toon was on hand or naming a roster that
Fill could not serve. It aimed at `Judge.FloorStatus` / `UI.Main.FloorHint`.

QM-199 retired the account-wide floor (`ns.db.minPerToon`) and both of those
readers with it: there is no floor status to block and no floor hint to compose.

  MA  the pass never records the blocker   -> there is no blocked floor
  MB  block on ANY skipped row             -> there is no floor row
  MC  the row hint prints the short roster -> there is no hint line

The retirement is pinned by mutate-qm199.py (`floorfrommin` puts a floor back
into the verdict path, CAUGHT by qm020a [2]) and by qm020b [1], which asserts no
row carries `floor` / `floorHint` / `parts` on a save that still has the key.
"""
import sys

print("mutate-qm101.py: RETIRED by QM-199 -- Judge.FloorStatus/Main.FloorHint are gone; "
      "qm020a [2] + qm020b [1] + mutate-qm199.py hold the retirement.")
sys.exit(0)
