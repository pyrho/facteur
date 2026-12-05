# QA — 0.29.0 (GO)

Tree: `a30a08b`. Every number below came from a `git archive` export of that commit, not the
working tree (`scratch/release-0.29.0e`, `qa-release.sh --out ...`).

| step | result |
|---|---|
| working tree | clean at the cut |
| gate (50 suites, whole tree) | **`TOTAL ok=5626 fail=0`** |
| compile (Lua 5.1) | `compiled ok=27 FAIL=0` |
| toc | `Facteur.toc`, identity ok, version pair **0.29.0**, 27 files listed, every one on disk |
| mutation sweep | **75 scripts, caught=443, survived=0, invalid=0** |
| verdict | **GO** |

## What the numbers moved, and why

- **5497 → 5626 checks.** QM-119 (+33, the drawn mark and the ink arithmetic), QM-115 (+25, the
  surface ladder derived at two panels, the stripe/selection/hover rules, the header off the accent),
  and QM-121 (+12, the popover's geometry).
- **439 → 443 caught, invalid 4 → 0.** The four invalids were NOT product regressions: three mutant
  scripts asserted facts QM-115 deliberately changed (the section header *is* the accent) and one
  matched the `/fac debug` mark line that QM-119 lengthened with `ink=`/`font=`. Re-aimed, then each
  proved caught (`qm035 11/11`, `qm036 4/4`, `qm075 5/5`). See `ddae152`, `ad65bcf`.
- **`survived=0` throughout.** No mutant lived at any point in the batch.

## The two defects this batch shipped first, and the test that now covers them

1. **The +ORDER popover drew UNDER the table** (the player's screenshot). No frame level of its own;
   the fix is `SetFrameStrata("DIALOG")` + page level + 40, and 400×214 with a real grid (`1defacc`).
2. **The gate could not see layout at all.** `SetPoint` was a no-op in the frame stub, so 5614 checks
   could not tell two widgets apart in the same place. The stub now records anchors and strata, and
   `orders.lua [17]` asserts containment, non-overlap, stacking, button placement and label position
   (`a30a08b`). Proven both ways: the shipped layout passes; the old one answers
   `FAIL [17] ... at a level ABOVE its page :: 1 vs page 61`.

## Notes for the next cut

- `qa-release.sh` now writes the sweep to `<prefix>.mut.log` and names the offending mutants in the
  report when `invalid>0` — the 0.29.0 NO-GO cost 50 minutes to recover four names it had printed.
- A NO-GO on "the tree is dirty" means the REPO, not the export: commit harness work before cutting.
