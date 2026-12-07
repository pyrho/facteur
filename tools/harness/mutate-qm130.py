#!/usr/bin/env python3
"""mutate-qm130.py -- RETIRED by QM-148 (2026-12-07). NOT in mutations.sh.

QM-130 built the Orders page's SUGGESTED block and this script proved it was a
READING, never a write: derived from Judge.StockPass on every draw, never inside
the header's `N open`, click-prefills-only, content-height rows, and its own
numbers on /fac debug's orders line.

QM-148 removed that block -- the bank alt's AH panel buys the floor shortfall
with one press now (QM-147), so the same fact was drawn twice. Every mutant here
aimed at code that no longer exists:

  MA  the block writes into the save while drawing          -> there is no block
  MB  the suggestions are counted in the header's `N open`  -> there are none
  MC  the click saves the order itself                      -> there is no click
  MD  an item with `missing` 0 still draws a row            -> there are no rows
  ME  the skipped count is dropped                          -> there is no counter
  MF  the row goes back to a fixed 30-unit height           -> there is no row

The BEHAVIOUR is gone, not unproven: the suite pins the RETIREMENT instead
(orders.lua [17]: the model is nil, a REAL shortfall draws no row, chip or band,
the player's rows are byte-identical, drawing writes nothing, /fac debug stops
counting it) and tools/harness/mutate-qm148.py breaks that pin on purpose (MA:
the suggested rows still draw -> CAUGHT). A caller that wanted a suggested row
back would resurrect the block AND its mutants together.

The one rule this file still carries, for the next surface like it: a view that
only READS the account must be proven against a mutant that WRITES while
drawing, because "derived" is a claim about the call graph, not about intent.
"""
import sys

print("mutate-qm130.py: RETIRED by QM-148 -- the SUGGESTED block is gone; "
      "orders.lua [17] + mutate-qm148.py hold the retirement.")
sys.exit(0)
