# QM-012 — Syndicator destination awareness (hints only)

Card: `t_f21eb265`. Tree version at writing: `0.15.2` (toc + `ns.version`).

## What shipped

| File | Change |
|---|---|
| `Logic/Syndicator.lua` (NEW) | `ns.Synd`: availability probe, `Held(toon, itemID)`, `Annotate(rows)`, `Status()`. All of it read-only. |
| `Logic/Judge.lua` | one line after `ApplyKeepCounts`: `if ns.Synd and ns.Synd.Annotate then ns.Synd:Annotate(rows) end`. Verdicts untouched. |
| `Logic/Mail.lua` | `Mail:FillSummary(steps)` + the "done" chat line now carries it: `2 attached for Coppergate: 2 stacks (x12 Linen Cloth). Check it and press Send.` |
| `Logic/Debug.lua` | `/qm debug` verdict rows print the hint after the reason; the `mail` line ends in `synd=on/off`. |
| `UI/Main.lua` | per-row hint fontstring under the item name (hidden when there is none) + the same line in the row tooltip. |
| `Quartermaster.toc` | `Logic\Syndicator.lua` (after Judge); `## OptionalDeps: EllesmereUI, Syndicator`. |

## The rules the card set, and how each is met

* **Hints only.** `Annotate` sets `row.stockHint` and nothing else. The suite pins
  `verdict`/`reason`/`to` unchanged on a hinted row. No fill behaviour changes.
* **>= 2x the quantity mailed.** `STOCK_SPAN = 2`; held is summed from
  Syndicator's per-character summary `bags + bank + mail` (equipped/void/auctions
  are deliberately excluded — "do they have spare copies", not "is one equipped").
* **Read-only API only.** `Syndicator.API.GetInventoryInfoByItemID(itemID, false, false)`.
  No `SYNDICATOR_*` table is read or written. (`GetTooltipInfo` internally flushes
  Syndicator's own pending summaries — that is Syndicator's own documented path.)
* **Nil/degrade hard.** Availability is a `rawget` walk cached in `api`
  (`nil` → `false` → table), re-probed on `ADDON_LOADED: Syndicator` because
  Quartermaster loads first alphabetically. A call runs through
  `ns.Silent(ns.PCall, path, ...)`: pcall guard **and** no movement of the
  `ns.Call` counters `/qm debug` reports.
* **One line per fill.** The existing "N attached for X" line grew a parenthetical
  instead of adding a second line (substring-compatible with the older suite checks).

## Evidence (all run on the tree, `tools/harness/` == `scratch/luacheck/`)

```
bash tools/harness/runall.sh
  check.js                    15 ok / 0 failed, highest upvalues 34 (UI/Main.lua), Main locals 148/200
  lua51compile.py (real 5.1)  compiled ok=15 FAIL=0
  autocomplete 111/0 | debug 101/0 | mailmoney 63/0 | ux1 149/0 | ux2 148/0
  splitstack 48/0 | syndicator 38/0 | harness 50/0
```

`tools/harness/syndicator.lua` (new, 38 checks) covers:

1. API present → both cloth stacks carry `Coppergate has 40 [already stocked]`,
   verdict/reason/to unchanged, one API call for two stacks of the same item,
   counters unmoved, the **row widget** really draws the hint, `/qm debug` rows
   carry it, `/qm debug mail` says `synd=on`.
2. API absent → no hint, `Status() == "off"`, counters unmoved, the path never
   appears in `missingNames`, `synd=off` in the dump.
3. API throws → the scan still succeeds, no hint, no chat spam, no counted error.
4. The 2x boundary: held 12 for a 6-stack hints, held 11 does not, held 0 does not.
5. A real `Fill mail` (pickup → attach → verify path) prints **one** line,
   `2 attached for Coppergate: 2 stacks (x12 Linen Cloth)`, counted from the fill.
6. `Mail:FillSummary` alone: aggregation, `+N more`, pulled-back stacks excluded, nil cases.

Mutation check (`bash tools/harness/mutate-qm012.sh <tag>`) — a green suite is not
evidence until it fails on purpose:

```
span:    CAUGHT  FAIL [4] held = 2x send - 1 -> not hinted
hook:    CAUGHT  7 FAIL (no hints at all)
silent:  CAUGHT  FAIL [3] the throw is not counted as an ns.Call error :: +1 errors
summary: CAUGHT  FAIL [6] a pulled-back or skipped stack is not counted
```

## Two things the PM must know

1. **The install is half-shipped.** A 15:34 deploy copied `UI/Main.lua` and
   `Logic/Mail.lua` (with these hunks) but not `Logic/Judge.lua`, `Logic/Debug.lua`,
   the new `Logic/Syndicator.lua`, or the toc line — so `Fill mail` already prints
   the summary line, while the hint stays dormant. A full-tree deploy at 0.15.2
   closes it; copying only these five files is not enough (the toc must list
   `Logic\Syndicator.lua` or the file never loads).
2. **Cost per scan.** One `GetInventoryInfoByItemID` per distinct (toon, item) in
   the scan, cached within that scan. A 40-item mail pile = 40 calls per rescan
   while the window is open. If that ever shows as stutter, the fix is a short
   TTL cache in `Synd.Held`, not fewer hints.

## In-game acceptance (user's)

1. Have two toons (say Amelia) hold a pile of the same material, then on another
   toon `/qm` with that material in the bags.
2. The mail row's reason column shows the reason as before and, under the item
   name, `Amelia has 40 [already stocked]` — the row is still clickable, the mail
   still goes through.
3. Press **Fill mail**: one chat line, `N attached for Amelia: N stacks (…). Check it and press Send.`
4. `/qm debug` → the `mail` line ends `synd=on`, and the verdicts section shows the
   hint after the reason on that row. Paste both lines back.
