#!/usr/bin/env python3
"""mutate-qm098.py -- RETIRED by QM-199 (2026-12-10). NOT in mutations.sh.

QM-098 proved the LOW STOCK notice "once around the loop": its threshold, its
UNIT count (not item count), the unknown path, the settings column's number,
the strip's lift, and the demand that is each toon's own shortfall.

QM-199 removed the notice itself: the account-wide "Everyone needs" floor
(`ns.db.minPerToon`) is retired and every surface that read it went with it --
Main's LOW STOCK strip, `Main.FloorHint`, the SETTINGS shortfall column,
`Judge.FloorStatus`/`StockPass` and their roster. Every mutant here aimed at
code that no longer exists:

  MA  "exactly enough" reads low                     -> there is no notice
  MB  the notice counts ITEMS where it must UNITS    -> there are no counts
  MC  Syndicator off is silently fine                -> there is no notice
  MD  the settings column prints the FLOOR           -> the column is gone
  ME  the strip's height never lifts what sits above -> there is no strip
  MF  demand sums the FLOOR, not the shortfall       -> there is no demand row
  MG  Synd.Stock drops the bank term                 -> the reader is gone

The BEHAVIOUR is retired, not unproven: qm020a/qm020b/qm021/ux4 pin the
retirement (Judge's API gone, no row carries floor/floorHint/parts, the dump has
no `minimums` line, the page and the row menu draw no "Everyone needs"), and
tools/harness/mutate-qm199.py breaks those pins on purpose -- including
`floorstatus`, which puts the `minimums` line back (CAUGHT).

A caller that wanted the notice back would re-source it to the PER-TOON demand
pass (`Judge.Demand`, the model QM-196 built) and bring ITS mutants with it --
the old account-wide arithmetic is not the answer to reuse.
"""
import sys

print("mutate-qm098.py: RETIRED by QM-199 -- the LOW STOCK notice is gone; "
      "qm020a/qm021/ux4 + mutate-qm199.py hold the retirement.")
sys.exit(0)
