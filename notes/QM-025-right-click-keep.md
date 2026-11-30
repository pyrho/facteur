# QM-025 — vendor panel: right-click a row keeps the item

## What the row click became

`UI/Vendor.lua` rows register `"LeftButtonUp", "RightButtonUp"` and `OnClick(self, button)`
picks the path:

| button | path | what it touches |
|---|---|---|
| left (or anything that is not a right-click) | `Vendor:SellRow(row)` | `C_Container.UseContainerItem` at an open merchant — one stack, unchanged since 0.19.5 |
| right | `Vendor:KeepRow(row)` | `ns.db.overrides[itemID] = { verdict = "keep" }` — SavedVariables only |

`KeepRow` is deliberately narrow: nil-safe `rawget(row, "__itemID")`, `Judge:SetOverride(id, "keep")`,
one chat line (`Kept <name> - it will not be offered to a vendor`), `state.kept`/`state.lastKeep` for
diagnostics, then **`Vendor.Draw()` immediately**.

## The two client facts that decide the implementation

1. **`RegisterForClicks` is the feature, not boilerplate.** On 16001 the client only delivers an
   `OnClick` for a button the frame registered. Registering `LeftButtonUp` alone leaves a right-click
   completely silent in game — while a suite that calls `__scripts.OnClick(row, "RightButton")` by
   hand stays green. The stub treats `RegisterForClicks` as a no-op, so `qm019`'s `instrument()`
   now records the names on each widget (`__clicks`) and `[14]` pins both. Mutant `keepreg` (only
   `LeftButtonUp`) is the proof: that check is the only thing that catches it.
2. **A client-side override fires no `BAG_UPDATE`.** The sale path can lean on the event (0.19.5
   removed its inline redraw for that reason); keeping cannot — nothing else would ever redraw the
   row away. Hence the explicit `Vendor.Draw()`; mutant `keepdraw` (draw removed) leaves the row on
   the panel and is caught by "the kept row left the panel on the spot".

## Combat

Keeping writes SavedVariables and calls no client function, so it has no combat guard (SellRow's
guards stay where they are). The tooltip says so: a right-click mid-fight still keeps, proven with
`InCombatLockdown() == true` in `qm019 [14]` and mutant `keepcombat` (a combat guard added to the
keep path) as the counter-proof.

## Undo

The existing `/qm` row menu -> "Automatic again" (`Judge:ClearOverride`). No second mechanism: the
vendor panel writes the same `ns.db.overrides` store, so the row comes back on the next scan.

## Diagnostics

`Vendor.Info()` gained `kept` and `lastKeep`; the `/qm debug` vendor line gained `kept=N` next to
`clicks=` (both buttons still count in `clicks`) and a `lastKeep: <name> #<id>` line next to
`lastSale:`. Nothing existing was renamed.

## Evidence (QM-025)

- `qm019`: **109 PASS / 0 FAIL** (was 80 — block `[14]` adds 29).
- `mutate-qm019.sh qm025`: **27/27 CAUGHT**, 0 MISSED, 0 APPLY FAILED, 0 SYNTAX broken.
  Card's three: `keepdrop` (no right branch) -> `FAIL [14] a right-click is handled, not sold :: false`;
  `keepbranch` (right routes to the sell) -> `FAIL [14] ...and sold nothing :: 1`;
  `keepdraw` (no immediate redraw) -> `FAIL [14] the kept row left the panel on the spot :: 2`.
  Also `keepreg`, `keepnoverride`, `keepwrong`, `keepchat`, `keepcount`, `keeptooltip`, `keepcombat`.
- `check.js`: 19 files OK, `UI/Vendor.lua` 20/60 upvalues, 49/200 locals (unchanged — `KeepRow` is a
  new function, no new chunk locals).
- Real Lua 5.1 compile (`compile51.sh`): 19/19.
- `mcp-lint` (`node tools/mcp-lint.js`): 0 error(s), 0 warning(s).
- `countall.sh`: see the card's Evidence section (taken after the sibling cards in the same tree
  landed — a live sibling's half-done hunks made the first pass red outside this card's files).
