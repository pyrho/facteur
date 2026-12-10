#!/usr/bin/env python3
"""mutate-qm182.py -- RETIRED by QM-205 (2026-12-11). NOT in mutations.sh.

QM-182 proved the BUY press books a purchase ONLY on a proven spend: on 16001
the purchase calls are restricted and an addon caller is refused with no Lua
error (ns.PCall answers ok=true / res=nil), so 0.29.28 booked units and printed
"bought ... = 42s 95c" on exactly that. The press had to prove the spend (the
purse fell by at least the plan's cost, or the client's own
COMMODITY_PURCHASE_SUCCEEDED named our item, or a partial covered fewer units)
and otherwise print the refusal sentence.

Every mutant anchored on UI/Auction.lua's buy handoff -- `Panel:BuySettle`,
`Panel:BuyRow`, `Purse`, `BuyDialogOpen` -- and NONE of those symbols exists in
UI/Auction.lua any more (the panel was rewritten by QM-174's Midas rework and
QM-190's page rework; the purse reader lives in Logic/Credits.lua now). The
sweep's anchor guard fired on all three, so this script has been SKIPPED since
the tag: it proved nothing.

WHAT STILL GUARDS THE RULE: ahpanel.lua keeps the block -- "[13] (f3) native
success/money events are not booked by Facteur", "(f3) the staged row stays
visible after the outside purchase", "(f2) the timeout prints the protected-path
refusal, not a purchase", "(f5) an open client dialog is named, and NOTHING is
booked" -- so the BEHAVIOUR is asserted; it just has no mutant behind it any
more. Re-pinning means aiming at today's UI/Auction.lua BUY handoff (the
`StageBuyResult` / `rowText` lines mutate-qm184 now proves); a follow-up card
should do it, and until then the proven-spend rule is CHECK-ONLY.
"""
import sys

print("mutate-qm182.py: RETIRED by QM-205 -- BuySettle/BuyRow/Purse/"
      "BuyDialogOpen are gone from UI/Auction.lua (QM-174/QM-190). The rule is "
      "check-only now (ahpanel [13] f2/f3/f5); see the header.")
sys.exit(0)
