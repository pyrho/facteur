#!/usr/bin/env python3
"""mutate-qm021.py -- RETIRED by QM-205 (2026-12-11). NOT in mutations.sh.

QM-021 proved the FLOOR MODEL: the account-wide "Everyone needs" floor, its
fair split across the roster (water-fill), the cap/skip pass it drove and the
window's reading of all of it. Twenty-eight mutants in five blocks.

QM-199 (fa39480, "retire the account-wide 'Everyone needs' floor") deleted the
model, not just its surface: `Judge:Allocate`, `WaterFill`, `grants`, `budget`
and `fillRank` are gone from Logic/Judge.lua, and the suites that measured them
were rewritten with them -- qm021.lua 1185 -> 357 lines (828 deleted, five
blocks left, all about the PLAYER's override), qm020a 676 -> ~200, qm020b
547 -> ~260, ux4 2144 -> 535.

WHAT EACH MUTANT GUARDED, AND WHAT HOLDS THE RULE NOW:

  A1   the short toon capped at its shortfall   -> no Allocate; the cap is
       ApplyKeepCounts' `cap`, proven by mutate-qm194 (minpert, floormail) and
       mutate-qm196 (floorfrommin, perstack), and by Judge.Demand's `gap`.
  A2   a floor beats the player's MAIL override -> the exception died with the
       floor; every route call stands now (mutate-qm200 M1, qm021.lua [1]-[5]).
  A3   a floor ALSO beats a keep override       -> inverted: a keep WITH a
       per-toon floor is capped, not skipped (mutate-qm200 M1).
  A4   the bank alt exempt from the floor       -> the bank alt is the sink in
       Rules.Resolve; mutate-qm201 M2 pins the sink/gate floor retirement.
  A13  the whole stack is surplus               -> Rules.Resolve's
       `surplus = have > want and (have - want) or 0`; mutate-qm201 M4.
  A5   surplus pieces largest-first             -> Allocate's split is gone.
  A6   FirstDeliveryFrom ignores a row's parts  -> the parts branch STILL SHIPS
       (Judge:FirstDeliveryFrom), but the block that asserted it was deleted by
       QM-199's qm020b rewrite; qm020b now only asserts a scan WRITES no floor
       `parts`. COVERAGE LOSS -- re-pin in qm020b.
  A7   no keep row for what stays               -> the cap pass writes
       keep/sendCount; mutate-qm194 (minpert) + qm196 (perstack) pin it.
  A8   nobody is the fallback sink              -> DeliveryTo/ApplyKeepCounts
       choose the destination; mutate-qm100 QE pins the "never back to the
       sender" half.
  A14  the player's mail target ignored         -> Allocate deleted.
  A10  with no roster the override no longer stands -> the roster is gone;
       qm021.lua [1]-[2] pin the override on its own.
  A11  mail rows lose their allocation rank     -> nothing writes `fillRank` any
       more, so Main.lua's rank tiebreak (and B2 below) is DEAD CODE.
       COVERAGE LOSS + dead code: delete the sort or restore the rank.
  A12  the override's yielding is said every scan -> that sentence was the
       floor's; qm021.lua [3] asserts nothing says it now.
  D1/D2/D2b/D3  the fair split                 -> `WaterFill` and the roster
  D4/D5         the tie rule                    -> arithmetic are deleted; the
  D6/D9         held per toon                   -> surviving per-toon demand is
  D7/D8/D10     the shortfall sentence          -> Judge.Demand + Rules.Resolve,
       pinned by mutate-qm196 (secondbook, floorfromstar) and qm201 M7.
  B1   Fill pile counted in rows, not stacks    -> STILL SHIPS (Main.lua counts
       `#r.parts`); qm021 block [11] ("the Fill pile counts STACKS") was deleted
       with the rewrite. COVERAGE LOSS -- re-pin in qm021/ux1.
  B2   a tie ignores the allocation rank        -> the rank sort is dead code
       (see A11): the mutant can no longer change an observable.
  B3   the window groups by the whole stack     -> STILL SHIPS
       (`total = r.units or e.count`); block [2] deleted. COVERAGE LOSS.
  C1   /fac debug prints the whole stack        -> STILL SHIPS (Debug's
       `Floor(row.units or e.count)`); block [12] deleted. COVERAGE LOSS.

So 24 mutants could not be applied at all (their code is deleted) and 4 applied
and read SURVIVED because the checks that named them were deleted in the same
rewrite. Neither shape can be re-aimed honestly: there is nothing left in src
for them to break.

RETIRING THIS SCRIPT IS A COVERAGE LOSS, NOT A GREEN TICK. Four behaviours
marked COVERAGE LOSS above still ship and are now unguarded: a follow-up card
restores one block per behaviour in the CURRENT suites (qm020b for parts
delivery, qm021/ux1 for the Fill pile and the window grouping, the debug suite
for the share) and brings the mutants back aimed at today's lines. Until that
lands, "sweep green" does not mean these are proven.
"""
import sys

print("mutate-qm021.py: RETIRED by QM-205 -- the floor model QM-021 proved was "
      "deleted by QM-199 (fa39480). 24 mutants lost their code, 4 lost their "
      "checks; the header lists what still ships unguarded.")
sys.exit(0)
