#!/usr/bin/env python3
"""mutate-qm096.py -- RETIRED by QM-205 (2026-12-11). NOT in mutations.sh.

QM-096 proved Short()'s roster policy: the bank alt is the SINK and the toon you
are on keeps its own floor locally, so neither is ever reported "short" -- one
policy in Syndicator.Short, inherited by the row hint, the tooltip and /fac
debug. Three mutants:

  MA  drop the bank-alt exclusion        -> needle "[7] QM-096: the row hint
                                            names the short toon, not the
                                            bank alt" (ux4.lua)
  MB  skip EVERY name                   -> needle "[1] the roster is Nocturne
                                            +14 then Brinwen +5" (qm021.lua)
  MC  apply the exclusion to the sink   -> `local sink = ovTo or (not onBank and
                                            not sentBy and st.bank) or nil`

All three lost their target in QM-199 (fa39480): MC's `sink`/`st.bank` live only
in Judge:Allocate, which that card deleted, and ux4 (2144 -> 535 lines) and
qm021 (1185 -> 357 lines) were rewritten with it, taking both needles. The
anchor guard fired first on `Logic/Judge.lua: st.bank` -- which is why this
script has been SKIPPED (caught=0 of nothing) since the tag.

The POLICY still ships (Syndicator.Short still refuses the bank alt and the
current toon), and Judge.Demand takes the same `skipName` argument, so the rule
is pinned by mutate-qm196's `selfmail` mutant (re-aimed by QM-205 at
`and not (skipName and ns.SameToon(name, skipName))`, CAUGHT by mailmoney [45]
"the bank alt's own floor never mails to itself"). What is NOT covered any more
is the row-hint / tooltip / debug sentence that repeats it: COVERAGE LOSS, a
follow-up card should pin it on ux4's current hint block.
"""
import sys

print("mutate-qm096.py: RETIRED by QM-205 -- QM-199 (fa39480) deleted Judge:"
      "Allocate and rewrote ux4/qm021; the roster policy survives under "
      "mutate-qm196 selfmail. See the header.")
sys.exit(0)
