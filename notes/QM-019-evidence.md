# QM-019 — vendor side panel: VEND rows at the vendor, one click sells one stack

Card: QM-019 (t_15dbb766). Shipped as **0.19.0**, installed in
`C:\Program Files (x86)\Battle.net\World of Warcraft\_forever_\Interface\AddOns\Quartermaster`.

## What it does

At a merchant the addon opens a small panel beside the vendor's own window
(`UI/Vendor.lua`, frame `QuartermasterVendorPanel`). It lists **only** the rows
Judge classifies `vendor`, grouped one row per item exactly like `/qm`
(name `xTOTAL`, the stack split and the verdict reason underneath, the pile's
coin on the right). Clicking a row sells **one stack**; the row decrements and
disappears when that item has none left. `BAG_UPDATE` keeps it live while open;
`MERCHANT_CLOSED` takes it down; it never opens in combat.

## API facts on this client (Forever 16001) — the card's names did not exist

| Card said | Reality (verified, flavor forever) | Where |
|---|---|---|
| `VENDOR_SHOW` / `VENDOR_CLOSED` | **`MERCHANT_SHOW` / `MERCHANT_CLOSED`** (system MerchantFrame, no payload). `VENDOR_SHOW` returns "No event matching". | `wow_api_event_search` |
| `SellItem` | **No `SellItem` global at all.** An open merchant turns `C_Container.UseContainerItem(bag, slot)` into a SELL — the client's own routing. | `wow_api_search`; Blizzard `Blizzard_UIPanels_Game/Mainline/ContainerFrame.lua:1503-1541` (bag left-click → `C_Container.PickupContainerItem` in merchant context); installed `EllesmereUIQoL.lua:438` — "An open merchant turns UseContainerItem into a SELL"; installed `Polestar/QoL/Vendor.lua:121` sells through `C_Container.UseContainerItem` on MERCHANT_SHOW |
| — (unguarded) | The client also refuses to sell while the **buyback tab** is selected: `MerchantFrame.selectedTab == 2`. | `ContainerFrame.lua:1544-1548` |

So the sale is `ns.PCall({ "C_Container.UseContainerItem", "UseContainerItem" }, bag, slot)`,
called from the row's `OnClick` and nowhere else. Guards, in order: not in combat
→ `MerchantFrame:IsShown()` and `selectedTab ~= 2` → cursor empty
(`GetCursorInfo`) → **re-judge now** and take the first stack of that itemID
that is still `vendor` and still in its slot → call → redraw.

`GetWidth` was missing from the strict harness stub; every frame has it on
16001 (Blizzard's own `ContainerFrame`/`Trinket` read `frame:GetWidth()`), so it
was added to `WIDGET_METHODS` — the panel measures the vendor window before it
chooses a side.

## Positions

Right of `MerchantFrame` if the panel fits on screen, else its left; both
anchored outside the vendor frame, so the vendor's item list is never covered.
`SetClampedToScreen(true)`. If `/qm` is open and the chosen side would land on
top of it, the panel takes the other side. If the merchant rectangle cannot be
read (a vendor UI that hides the stock frame), it parks at the screen's right
edge and says so in `/qm debug` (`anchored=screen`).

## Evidence (real output)

`bash tools/harness/runall.sh` — tree:

```
check.js        17 ok / 0 failed; highest upvalue count 38 (UI\Main.lua, from the
                in-flight QM-018 hunks; target 40). UI\Vendor.lua: upvalues 20/60,
                locals 38/200.
lua51compile    compiled ok=17 FAIL=0   (REAL Lua 5.1 via lupa)
autocomplete 112/0   debug 101/0   mailmoney 63/0   ux1 153/0   ux2 148/0
ux3 67/0   splitstack 48/0   syndicator 38/0   qm014 27/0   qm016 48/0
qm017 35/0   qm019 52/0   harness 50/0
```

`bash tools/harness/mutate-qm019.sh qm019a` — **12/12 CAUGHT**:

```
filter     15 FAIL (every verdict listed)      combat      5 FAIL (sells mid-fight)
vendoropen  4 FAIL (sells with the vendor shut) cursor      3 FAIL (held item swapped)
rejudge     2 FAIL (a keep stack would sell)   twostacks   2 FAIL (two stacks a click)
side        2 FAIL (right always)              cover       1 FAIL (covers /qm)
total       7 FAIL (stacks not summed)         redraw      8 FAIL (row never decrements)
close       2 FAIL (panel stays after close)   live        2 FAIL (BAG_UPDATE ignored)
```

The suite (`tools/harness/qm019.lua`, 52 checks) drives the real handlers:
`MERCHANT_SHOW` fired through the addon's own event frame, the row's
`__scripts.OnClick`, and a fake client whose `UseContainerItem` takes the stack
out of the bag. Fixture: 3 rag stacks of 5 (vendor 40c each), a bound plate chest
on a hunter (vendor 90c), a quest macguffin, an upgrade ring, cloth + ore.
Asserted: only the two vendor items are listed (quest / upgrade / mail never are),
the group reads `x15` / `15 in 3 stacks` / `6s`, the header reads `2 items · ~6s 90c`,
clicks sell bag 0 slot 2 then the next stack (15 → 10 → 5 → gone), the plate
follows, `/qm debug` prints
`vendor     : shown=true side=RIGHT vendRows=2 value=… sold=5 merchantOpen=true`
plus `lastSale: Tattered Rag x5 bag 0 slot 2 worth 2s 0c took=true`.

`bash tools/harness/deploy-qm0190.sh` — install:

```
versions in:  0.18.0   -> installed 0.19.0 (toc + ns.version read back)
backups:      Quartermaster.toc.bak-0190, Core/Core.lua.bak-0190, Logic/Debug.lua.bak-0190
shipped:      UI/Vendor.lua (new), Quartermaster.toc (its toc line), Core/Core.lua,
              Logic/Debug.lua (installed 0.18.0 copy + the QM-019 section only)
evidence on the INSTALL dir: check.js 17 ok / 0 failed (Main.lua 37 = the
              installed 0.18.0 file), lua51compile ok=17, every suite as above,
              qm019 52 PASS / 0 FAIL
```

**Why not a whole-tree deploy:** QM-018's worker (`t_4235d565`) is live in the
same working tree and its hunks sit in `Main.lua`, `Skin.lua` and `Debug.lua`.
The install is a targeted copy of QM-019's own files; `Main.lua` and `Skin.lua`
in the game are still 0.18.0 (the diff proves it: those two files, and only
those two, differ from the tree). QM-018 will bring its own files on its deploy.

## Decisions

* The panel is its own frame/module (`UI/Vendor.lua`), not a mode of the main
  window: it needs no `Main.lua` hunk, so QM-018's live edits to that file were
  never touched by this card, and the panel cannot be confused with the /qm
  window (which stays closed unless the player opens it).
* Grouping lands in `Vendor.Collect` (one row per itemID, stacks summed), so the
  panel and `/qm`'s Vendor section read the same Judge rows and cannot disagree.
* One click = one stack, always: the row is a group, the sale is a stack.
* Coin shown is the **client's** vendor price (`entry.sellPrice`, what the vendor
  actually pays). CraftersJournal is the AH price source; no CJ number is used
  here — the card's "vendor price from CJ" is a naming slip, not a source.
* No Syndicator hint (card §8: no destination at a vendor).
* `/qm debug` gained a read-only `vendor` section (panel state + last sale);
  `tools/harness/debug.lua`'s header list was extended with it.

## Owed in game (the user's click, not the harness)

1. `/reload`, then open any vendor — the panel appears beside the vendor's
   window, filled with the VEND items (keep/quest/upgrade rows are absent).
2. Click one row — one stack is sold, the row decrements (or disappears), and
   the coin total in its header drops.
3. `/qm debug` paste + a screenshot of the panel beside the vendor.
