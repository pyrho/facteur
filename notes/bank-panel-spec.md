# Spec — BANK category + bank side panel (QM-189 / QM-190)

Written by the PM 2026-12-10 from the player's one-line request: "add a bank category and a new
bank side panel that facilitates storing and retrieving items from the bank". This is the SPEC,
not the card; cards are `t_...` on the quartermaster board and ship in ONE version (Logic half +
UI half, per the "split the card, never the release" rule).

## 1. What the addon can and cannot do (automation boundary)
Facteur COMPUTES; the player clicks. The bank panel is a READ-ONLY list of what to store and what
to retrieve, plus one player click per stack to move a single stack (the same shape as
`UI/Vendor.lua`'s one-click-one-stack). No timer, no loop over items, no auto-deposit, no
auto-withdraw, no synthetic clicks, no key sending, no combat automation. A button that moves
anything must re-check the bank frame, the slot, the cursor and the current verdict immediately
before its ONE call, and must print its gate when it refuses. The player's own Blizzard bank UI is
the transaction surface; the panel is a briefing beside it.

## 2. Verified / owed client facts
Proven from the installed tree (client-derived, not a guide site):
- `C_Container.GetContainerItemInfo/GetContainerItemLink/GetContainerNumSlots/PickupContainerItem/
  UseContainerItem/SplitContainerItem` are the addon's established bag reads and writes
  (`Logic/Scan.lua`, `Logic/Mail.lua`, `UI/Vendor.lua`, `UI/Auction.lua`) through `ns.Call` /
  `ns.PCall` — never bare globals.
- `BANKFRAME_OPENED`-style bank events, bank bag indices and the "which container is the bank"
  question are **NOT verified on this gateway**. No `wow_api_diff`/`wow_api_search` (flavor
  forever) result exists here for them. The worker must source-read the installed Forever client
  UI (`Blizzard_BankFrame` / `BankFrame` in `_forever_`) and, where a fact is still unproven, ship
  a probe BUTTON in `UI/DebugMenu.lua` plus a `/fac debug` line (feature-design.md §6b) — never
  guess an API name, never invent a bag id.
- `AuctionHouseFrame` is a LAZY global (read with `rawget`, built on its SHOW event — `UI/Auction.lua`
  head). Expect the bank frame to be the same shape until proven otherwise.
- Lua 5.1 / 16001: no `goto`, no bare `GetItemInfo`, `C_Item` for names, secret-value guard with
  `issecretvalue`, `.toc` is the loader, `## Interface: 16001`.

## 3. Data model — reuse, do not invent a second ledger
- A `bank` VERDICT in `ns.db.overrides` (the one override table `Judge:SetOverride` writes), with
  the existing `{ verdict, to, at }` shape. `to` stays nil: no mailbox, no toon destination.
- The panel reads the JUDGED ROWS the last pass left (`Judge.last.rows` / `Main`'s visible rows),
  exactly like `UI/Auction.lua` reads the `auction` pile and `UI/Vendor.lua` the `vendor` pile.
  No bank inventory table, no "bank ledger", no second copy of "how much of X should exist".
- "Stock for each character" already comes from `ns.Synd.Held` / `Judge.StockPass` (see QM-188);
  the panel must not re-derive it.

## 4. States
`bank` verdict possible / refused (equip-set item, bound item, in combat) / flag off / bank frame
closed / bank frame open but cache cold (item name unknown -> "item <id>") / a stack moved since
the last scan (re-check before any click) / partial retrieval (some stacks left) / no `bank` rows.
Unknown is never 0 and never "done".

## 5. UX (reading order)
A small panel beside Blizzard's bank frame (the AH/Vendor panel pattern: own frame, `UI/Skin.lua`
tokens, physical-pixel text, `GameTooltip` detail on hover, `/fac debug` line). Two groups, each
one row per item with stacks grouped like /fac:
- **STORE** — rows judged `bank` currently in this toon's bags, with count and the row's own
  reason sentence.
- **RETRIEVE** — rows judged `bank` currently in bank slots, with count and which toon/floor wants
  them (from the existing pass, never re-summed).
Each row's click moves ONE stack and says what it did; right-click reclassifies to `keep` through
`ns.ApplyVerdict` (the AH panel's verb), then redraws. Chips, header order and the /fac window's
summary line follow the house rules.

## 6. Edge cases
Soulbound and equipment-set items never get a `bank` override (the EQUIP floor already wins in
`Judge:SetOverride`; `Judge.DeliveryTo` refuses set items). No bank alt set / not the bank alt.
Combat refuses every click. Cursor occupied refuses. A slot that moved is re-read. A cold item cache
shows "item <id>" and fills on `ITEM_DATA_LOAD_RESULT`. Neighbour addons absent/off/throwing fail
closed to "no data". Partial retrieval reports what remains.

## 7. Decisions with recommendations (defaults the cards will use unless the player overrides)
1. `bank` is a VERDICT (a chip the player can cycle to), not a separate tab — recommended; a tab
   duplicates the ITEMS list and the nine-wirings rule already has a home.
2. The panel OPENS on the bank frame's own event and closes with it — recommended (AH/Vendor
   precedent); no always-on window.
3. Behind `ns.db.flags.bank`, **absent = OFF**, with a Settings button (buttons, not slash
   commands), `/fac debug` printing `bank: off`, and zero frames/reads while off.
4. One click = ONE stack moved, never "deposit all" — recommended; the player asked for a
   facilitator, and the automation boundary forbids the loop.

## 8. Implementation shape (two cards, one version)
- **QM-189 (Logic + category wirings)**: `Logic/Judge.lua` (`VerdictOf`, `SetOverride` whitelist,
  `DeliveryTo` remains refusing it — `bank` carries NO destination), and the `Main.lua` tables
  `COLOR`, `TAG`, `WORD`, `CYCLE`, `SECTION_LABEL`, `DEST_WORD`, `Main.NextVerdict`'s cycle, the
  summary line, `BuildSections`' `seq`, and the tooltip's word table. Nine wirings, one file order:
  grep the new verdict string across `src/` AND `tools/harness/` and re-pin every hit.
- **QM-190 (UI)**: new `UI/Bank.lua` (four wirings: `Facteur.toc`, `run.js`'s list, `runall.sh`'s
  loop, and `countall.sh`'s `SUITES` PLUS its scoring `for s in ...` loop), the flag + Settings
  switch, `UI/DebugMenu.lua`'s probe button, and the panel's own suite + mutant script.
- Files that must NOT change: the other panels' verdict logic, `ns.db.minPerToon` consumers,
  `Logic/Buy.lua`, the mail path. Both halves ship in ONE tagged version or neither ships.

## Mutants owed
flag ignored · a second bank ledger beside the judged rows · a guessed bag id / API · an
auto-move loop or a click that moves more than one stack · a partial result rendered as complete ·
`bank` carrying a mail destination · a bare `GetItemInfo`.
