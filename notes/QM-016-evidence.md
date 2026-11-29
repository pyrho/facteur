# QM-016 evidence — soulbound vendor, quest items hidden, Disenchant Buddy routing

Shipped as **0.17.1** (tree = install, verified by `diff -rq`).

## 1. Soulbound non-upgrades are vendor trash

`Logic/Judge.lua`, step 1-2. A bound item with an equip slot is compared against
what is worn in that slot (`Judge:Upgrade`, the same comparison the BoE upgrade
check has always used: `GetInventorySlotInfo` + `GetInventoryItemLink` +
`GetItemInfo` — all three exercised by the pre-existing upgrade verdict, so no
new client surface).

| carried vs worn | verdict |
|---|---|
| higher ilvl, or empty slot | `keep` / `Upgrade for you` |
| equal ilvl | `vendor` / `Vendor 1s 0c` |
| lower ilvl | `vendor` |
| worn item's own data not cached (`Upgrade` = nil) | `keep` / `Soulbound` — never destroy what could not be compared |
| no equip slot (bound trade good, etc.) | `keep` / `Soulbound` (unchanged) |
| DE beats the vendor AND the enchanter is this toon | `keep` / `DE ~X (vendor Y)` |
| DE beats the vendor but the enchanter is another toon | `vendor` + hint `DE ~X (bound: enchanter can't get it)` |

A bound item can never be mailed, so "mail it to the enchanter" is only possible
when the enchanter is the toon holding it.

The card's suggested recipe (`GetInventoryItemID` + `GetDetailedItemLevelInfo`)
was checked with `wow_api_search` (flavor forever): `GetInventoryItemID` exists
as an undocumented legacy global, and `C_Item.GetDetailedItemLevelInfo` takes an
**ItemInfo table**, not an itemID — neither is what the card assumes. The
link-based comparison already in the file is used instead: one code path, no new
API risk, and it is the same answer.

## 2. Quest items are hidden everywhere unless the toggle says otherwise

- `Judge:Verdicts` flags the row (`row.questItem = verdict=="keep" and reason=="Quest item"`).
  The flag travels with the row, so there is exactly one rule.
- `UI/Main.lua` `ShownRows()` filters it out inside `Analyze()`: **sections, the
  summary bar, per-verdict counts, mail piles and row counts all read that one
  list**, so they cannot disagree.
- `Logic/Syndicator.lua` skips quest rows when annotating (no hint can be
  attached to a row the window does not draw).
- `/qm debug` reads `Judge.last` and still prints every row: state truth.
- Settings: a `Quest items: hidden/shown` toggle (default hidden, saved account
  wide as `QuartermasterDB.showQuestItems`; off stores `nil`).

## 3. Disenchant Buddy routing — there is no API, so it is read as the player sees it

The card said "explore the source first". Result of that exploration:

- All 12 files of DisenchantBuddy 2.9.0 do `local DisenchantBuddy = select(2, ...)`:
  every function (`GetDisenchantResults`, `GetMaterialsForUncommonArmor`,
  `Materials`, …) lives in the addon's **private namespace**. Nothing is
  exported, so no other addon can call it.
- Its SavedVariables (`DisenchantBuddy_Profile`) hold display settings only. On
  this install the file is `DisenchantBuddy_Profile = { }` — literally empty.
  (The file exists and was rewritten today, which is also proof the addon loads
  on the 16001 client.)
- Its prices come from `Auctionator.API.v1.GetAuctionPriceByItemID` at tooltip
  time; it does not store them.

So `Logic/Disenchant.lua` reads the addon's **own tooltip output**:

1. Loaded check = the global it creates at load (`DisenchantBuddy_Profile`), so
   an absent addon costs zero `ns.Call`s and moves no debug counter.
2. One hidden `GameTooltip` with the client's own `GameTooltipTemplate`, then
   `SetItemByID` — a shipped Blizzard call (`Blizzard_MountCollection.lua:510`
   and six more in the 16001 UI source). Disenchant Buddy hooks
   `TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, …)`
   (it takes that branch: `OnTooltipSetItem` does not exist on 16001), and that
   fires for any GameTooltip, hidden or not.
3. The lines it appends are read back and parsed **locale-independently**:
   probability from `NN%`, quantity from `(N)` / `(N-M)`, price from the coin
   **icon textures** (`UI-GoldIcon` / `UI-SilverIcon` / `UI-CopperIcon`).
   Value per unit = Σ chance × average quantity × unit price — Disenchant
   Buddy's own `averageValue` formula.
4. Cached per `quality:classID:iLevel` (the exact key its tables use), so one
   probe answers a whole bracket. One item is probed per frame, and one redraw
   happens when a batch learns something.
5. Nothing is ever written to Disenchant Buddy: no table access, no hooks, no
   SV writes. `grep` over `src/` finds its name only in comments.

Route: `DE-value > max(vendor, AH net)` → `mail` to the `enchanting` role with
reason `DE ~Xg (vendor Yg)`; `keep` when that role is this toon; with no role
set, the ordinary verdict stands and the number rides the row as a hint
(`DE ~Xg (no enchanter set)`). Disenchant Buddy's own modifier-key gate is
reported (`de=off, Disenchant Buddy needs SHIFT`) instead of being worked around.

`/qm debug` mail line now ends `... synd=on de=on, N bracket(s)`.

Degrades to nothing when: addon absent, modifier gate on, no client tooltip, no
Auctionator price (it prints none), or the item is not green/blue/epic
weapon/armour.

## Evidence (run from `tools/harness`, `bash tools/harness/runall.sh`)

```
check.js     16 ok, 0 failed; highest upvalue count 34 (UI/Main.lua; limit 60, target 40)
lua51compile compiled ok=16 FAIL=0        (REAL Lua 5.1 compiler, lupa)
autocomplete 112/0   debug 101/0   mailmoney 63/0   ux1 150/0   ux2 148/0
ux3 67/0   splitstack 48/0   syndicator 38/0   qm014 27/0   qm016 48/0   harness 50/0
```

`qm016.lua` (new) covers: soulbound higher/equal/lower/empty-slot/uncached-worn/
non-equippable; quest rows out of sections + summary + counts while the dump
keeps them, and the Settings switch flipping it; DE above/below vendor and AH
net; no-enchanter hint; enchanter-is-me keep; bound + enchanter-elsewhere
vendor; the parser on the addon's real line format (icon coins, both quantity
forms, no-price refusal); bracket gating; the modifier gate.

`mutate-qm016.sh` — 8/8 CAUGHT (vendor revert, unknown-worn guard removed, bound
item mailed, DE comparison inverted, hint dropped, quest filter disabled, gold
coin parse disabled, wrong role read). `check.js` runs first in every copy, so a
mutant that fails to parse is reported as SYNTAX, never counted.

### Fixture re-pins (deliberate, renamed to the new rule)

- `harness.lua`: `soulbound stays` → `soulbound non-upgrade is vendored`
  (a plate chest on the fixture's hunter).
- `ux1/ux2/ux3`: their bound-plate fixture is now a warrior with empty slots, so
  it is a real upgrade again and the `keep` sections those drawing/selection
  tests pin still exist; the fixtures with a quest row set
  `ns.db.showQuestItems = true`, so their row indices and the card's original
  58-item "keep 12" example stay meaningful. The hide-by-default rule is pinned
  in `qm016.lua` instead.

## In-game checks owed to the player

1. `/qm` on a toon: the quest items are gone from every section and from the
   count; `Quest items: hidden` in `/qms` brings them back.
2. A soulbound gear item below the worn ilvl shows `vendor` with the coin.
3. `/qm debug` mail line ends `de=on, N bracket(s)` (or explains why not), and
   a green item whose disenchant value wins shows `mail -> Amelia Bankerson`
   with `DE ~Xg (vendor Yg)`.
4. Paste back `/qm debug` (and `/qm test` if asked).
