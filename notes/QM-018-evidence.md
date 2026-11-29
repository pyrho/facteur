# QM-018 — drag an inventory item onto a section header to classify it

Shipped as **0.19.1** and installed (`_forever_/Interface/AddOns/Quartermaster`):
0 differ / 0 missing against `src`, `## Version` + `ns.version` read back 0.19.1,
`Core.lua`, `Quartermaster.toc`, `Logic/Debug.lua`, `UI/Main.lua`, `UI/Skin.lua` all
backed up as `.bak-0191`. QM-019's Vendor panel shipped 0.19.0 into the same tree a
few minutes earlier, so this deploy was file-scoped (its own 5 files), not a
whole-tree copy.
Card: CLASSIFICATION v2 — "Allow to drag and drop an item from the inventory onto a
header to classify it" (user, 2026-11-29 ~17:40).

## What it does

While /qm is open, pick an item up in the bags and release it over a section header:
that item gets the header's verdict, written through the same
`ns.ApplyVerdict -> Judge:SetOverride` path the verdict chips use. Never a mail,
never a scan, never a bag write.

| drop on | override written |
|---|---|
| `Keep` | `keep` |
| `Mail to <toon>` | `mail` -> that toon (refused when the toon is you, or the header has no real name) |
| `Auction house` | `auction` |
| `Vendor` | `vendor` |
| `Look` | `look` |
| `Muted` | **nothing** — see below |

After the write the window refreshes, so the aggregated QM-017 grouped row re-sections
by itself (a 2-stack Linen group stays ONE row `x12` and moves whole).

### The Muted header is deliberately not a drop target

`Muted` is display state, not a destination: `mutedVerdict` only *files* rows of some
other verdict there, and `Judge:SetOverride` refuses `"muted"` ("unknown verdict").
Writing the row's underlying verdict instead would silently mutate the mute filter's
input, which is not what "drop it in Muted" can mean. So `Main.DropVerdict` returns nil
for it, the header does not light up, and a drop there says so once and hands the item
back. (`Look` *is* a target — it is a real verdict.)

## API ground (house rules: verified before writing, flavor `forever`)

| claim | result |
|---|---|
| bare `GetCursorItem()` | **does not exist** on 16001. `wow_api_search` returns only `C_Cursor.GetCursorItem()` -> `item: ItemLocation` (mixin `ItemLocationMixin`) |
| `GetCursorInfo()` | exists (`GameCursor`). The client's own `Blizzard_ArtifactUI/Blizzard_ArtifactPerks.lua:762` reads it as `local type, itemID, itemLink = GetCursorInfo();` -> used as the primary read |
| `OnReceiveDrag` | not an API function: a **frame script**. 16001's own XML wires it (`Blizzard_ActionBar/Mainline/ActionButtonTemplate.xml:180`, `Blizzard_AuctionHouseUI/Shared/Blizzard_AuctionHouseSharedTemplates.xml:85`, `Blizzard_AzeriteRespecUI.xml:45`, ...) |
| the exact receive pattern | `Blizzard_AzeriteRespecUI/Blizzard_AzeriteRespecUI.lua:162-165`: `function ...:OnReceiveDrag() self:GetParent():SetRespecItem(C_Cursor.GetCursorItem()); ClearCursor(); end` — copied |
| `ClearCursor()` | exists (`GameCursor`) |
| `CURSOR_UPDATE` event | **does not exist** on 16001 (`wow_api_event_search`: only `WORLD_CURSOR_TOOLTIP_UPDATE`) -> the highlight needs a poll |
| `ItemLocationMixin:GetBagAndSlot` | exists (`Blizzard_ObjectAPI/Mainline/ItemLocation.lua`) -> the fallback read path |

So `Main.CursorItemID()` reads `GetCursorInfo()` first and falls back to
`C_Cursor.GetCursorItem():GetBagAndSlot()` + `C_Container.GetContainerItemID`.

### The bags are read-only

`Main.ReleaseCursor()` calls `ClearCursor()` — what Blizzard's own handlers call. A
cursor item picked from a bag returns to **its own slot**; the addon never calls
`PickupContainerItem` / `SplitContainerItem` / `UseContainerItem` on the drop path, and
the suite counts all six of those entry points (C_Container + globals) and requires 0.

### Two delivery paths, on purpose

1. the header's `OnReceiveDrag` (the stock path);
2. a 10 Hz `OnUpdate` poll (`Main.BuildDropTargets`) that (a) repaints the highlight
   when what the cursor holds changes and (b) **backstops** the drop: an item that
   leaves the cursor without a `HeaderDrop` call is resolved from the frames under the
   mouse (`HeaderUnderCursor`), so a client that does not deliver `OnReceiveDrag` to a
   plain Button still classifies. A drop the script already handled disarms the
   backstop (`Main.Drop.armed`), so nothing is written twice (proved in the suite).

## Guard rails

- **Combat**: `InCombatLockdown()` checked before the write; the item still goes back to
  its slot, the player is told **once** (`Main.Drop.warnedCombat`), `/qm debug` says
  `drop=ignored: combat (key)`.
- **Highlight**: only headers whose verdict `SetOverride` would accept. A 1px
  `Skin.Border(T.accent)` outline plus a flat `T.accentPress` wash, built once per
  header and toggled (`Skin.DropTarget`) — no gradient (`SetGradientAlpha` is absent on
  every flavor).
- **No new state**: `ns.db.overrides` only, through `Judge:SetOverride`.
- **Upvalues**: highest in the tree is 38 (`Render`/`Main.lua`, limit 60, target 40);
  new helpers hang on `Main`, new chunk locals are two (`cursorWatch`, `DROP_POLL`).

## /qm debug

`sections:` now ends `... drop=<what the last drop did> curs=<what the client sees on the
cursor right now>` — e.g. `curs=item 9999 Felcloth`, `curs=none`, `curs=spell`. A drop
that does nothing therefore says whether the client saw an item at all.

## Evidence (real output)

    bash tools/harness/runall.sh            (tree, and the same counts against the INSTALL dir)
    check.js 17 ok / 0 failed; upvalues max 38/60 (UI/Main.lua; target 40); locals 157/200
    lua51compile.py (REAL Lua 5.1) ok=17 FAIL=0
    autocomplete 112/0, debug 101/0, mailmoney 63/0, ux1 153/0, ux2 148/0, ux3 67/0,
    splitstack 48/0, syndicator 38/0, qm014 27/0, qm016 48/0, qm017 35/0,
    qm018 58/0 (new), qm019 52/0, harness 50/0

    bash tools/harness/mutate-qm018.sh    -> 10/10 CAUGHT
      script 9, verdict 18, combat 4, release 4, highlight 3, muted 6,
      bagwrite 2, poll 3, once 1, cursortype 1

The qm018 suite pins, case by case: the drop script on the headers; the cursor item
parked over Mail-to-Amelia -> override `mail/Amelia Bankerson` + the row re-sections +
`ClearCursor` once + zero bag writes + one chat line; Keep -> `keep` with the 2-stack
group still ONE row `x12`; AH (priced fixture) -> `auction`; Muted -> nothing, told once;
highlight on/off incl. the accent token and the Muted header staying dark; combat ->
nothing, once, and working again out of combat; empty cursor / spell on the cursor ->
nothing; the poll backstop resolving an undelivered drop and NOT double-writing a
delivered one; and the card's Felcloth case end to end (`/qm debug` overrides block +
`drop=Felcloth -> mail Amelia Bankerson via header mail:Amelia Bankerson`).

Two mutants were replaced after review rather than counted as equivalent misses:
`muted` (a bare removal of the `muted` guard still returns nil because `DEST_WORD` has no
`muted` — the guard is belt-and-braces) and `bagwrite` (the first mutant called the bare
global `PickupContainerItem`, which nothing on this client resolves — it was re-aimed at
`C_Container.PickupContainerItem`, the call Mail.lua itself uses).

## In game (user-run, owed)

1. `/qm`, pick a Felcloth (or any item) out of the bags, drop it on
   `Mail to Amelia Bankerson`: the row moves into her section, the chat says
   `Felcloth -> MAIL Amelia Bankerson`.
2. `drop=` in `/qm debug` (sections block) names the drop; `curs=` names what the client
   sees on the cursor while you are dragging.
3. While dragging, the eligible headers carry a 1px blue outline; `Muted` stays dark.
4. Paste `/qm debug` here if the row does not move — `curs=` alone says whether the
   client delivered the item to the window.
