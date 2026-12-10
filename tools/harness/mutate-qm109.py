#!/usr/bin/env python3
"""mutate-qm109.py -- RETIRED by QM-205 (2026-12-11). NOT in mutations.sh.

QM-109 proved the scrollable "Everyone needs" list in SETTINGS was measured, not
decorated: a window of FLOOR_VISIBLE (5) whole rows over the name-sorted floors,
one setter (SetFloorOffset), a clamped offset (ClampOffset), rows drawn from
list[offset + i], the shortfall column painted from that same entry, the header
count "<dot> N", and the old "+N more - clear one to see the next" sentence
GONE. Five mutants, all on UI/Settings.lua.

The list went with the account-wide floor: QM-199 (fa39480) retired
`ns.db.minPerToon` and every surface that read it, and UI/Settings.lua no longer
contains ClampOffset, SetFloorOffset or PaintFloorRail at all. The sweep's
anchor guard now fires on all three symbols, so this script is SKIPPED -- it has
proven nothing since the tag.

Nothing to re-aim: there is no floors list, no rail and no offset left. The
per-toon STOCK page (UI/Stock.lua) is the surviving surface and it is pinned by
mutate-stock.py (3/3 CAUGHT) and stockux.lua; the retirement of the old list is
pinned by ux4's [3]/[5]/[6] blocks and mutate-qm199.py.
"""
import sys

print("mutate-qm109.py: RETIRED by QM-205 -- QM-199 (fa39480) deleted the "
      "Settings floors list (ClampOffset/SetFloorOffset/PaintFloorRail). "
      "mutate-stock.py + stockux.lua pin the surviving STOCK page.")
sys.exit(0)
