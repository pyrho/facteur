# QM-004 — Mail only the surplus of a stack

Status: harness green; **nothing deployed** (install `_forever_\Interface\AddOns\Quartermaster` is still
0.13.2). In-game acceptance is the user's: see the last section. Tree version 0.14.1 (toc + `ns.version`).

## What changed (`src/Quartermaster`)

- `Logic/Judge.lua` — `ApplyKeepCounts`: a stack that straddles the cap gets `sendCount` (the surplus)
  and `keepCount`; `Keep 20` on a 47 stack is `mail 27`, reason `Keep 20, mail 27`. A stack already past
  the cap is mailed whole. The bank alt keeps everything. `FirstDeliveryFrom` hands `Mail:Fill` one entry
  per bag stack: `{ link, itemID, count = 27, stackCount = 47, split = true, bag, slot }`.
- `Logic/Mail.lua` — `Mail:Fill` splits before attaching, the way Blackthornes_Butler (`MailFill.lua:519-553`)
  does on this client: `SplitContainerItem(bag, slot, 27)` -> `PickupContainerItem(emptyBag, emptySlot)`,
  poll (0.1 s, 20 tries) until that slot shows the same `itemID`, `stackCount == 27` and `not isLocked`,
  then pick up the new stack and `ClickSendMailItemButton`. After the click, `GetSendMailItem(slot)` is read
  back; if the mail holds more than asked it is pulled back (`ClickSendMailItemButton(slot, true)`).
  The empty slot is chosen source bag first, then ordinary bags, then a specialty bag whose family matches
  the item (`C_Item.GetItemFamily`), never a bag that cannot take it. No free slot: nothing is split, chat
  says to free one. Mailbox closing or combat mid-split stops cleanly, clears the cursor and unlocks the driver.
- `Logic/Mail.lua` — attachment slots are the first free ones (`HasSendMailItem`), so a page that already
  holds items is never overwritten, and the 12-slot room is computed from what is already attached.
- `Logic/Debug.lua` — `/qm debug mail` prints `split 27 -> bag B slot S` per step (and the skip reasons).

## The Silk Cloth report on this card (0.13.2: "no unlocked stack found in the bags - skipped")

Root cause, reproduced: `Scan` reads bags `0..5` (bag 5 is `Enum.BagIndex.ReagentBag`, `Scan.lua:16-22`) but the
deployed `Mail.lua` finder loops `for b = 0, 4` (the install's `Mail.lua` is byte-identical to
`backups/QM-004/src/Logic/Mail.lua.bak`, line 66). Cloth is a crafting reagent, so a Silk Cloth stack that sits
in the reagent bag is counted by the scan and offered by the section, then never found by Fill. Harness
`splitstack.lua` [9a]/[9b] put 1x Silk Cloth only in bag 5: the pre-QM-004 `Mail.lua` fails both
(`14 passed, 34 failure(s)` on that run, [9a]/[9b] FAIL); the new code attaches it.

NOT proven: that his Silk Cloth actually sits in bag 5 (no file shows bag contents). If the next in-game
Fill still skips, the skip line now says why: `bag B slot S: the stack is locked ...` /
`no stack of item 4306 in bags 0,1,2,3,4,5` / `... it holds a different item now`, in chat and in
`/qm debug mail`. That separates a locked stack (aborted drag) from a missing one.

Two more fragilities removed in the same finder: the stack is matched by item ID (the link text carries the
player's level, field 9, and changes between scan and click: [9d]), and Judge's exact `bag`/`slot` is used
first so a locked mail stack never falls back onto a kept stack of the same item ([4]).

## Evidence (run from `tools/harness`; `NODE_PATH` = scratch `luacheck/node_modules`; also run from the scratch copy)

    node check.js $REPO                                   14 ok, 0 failed
    node run.js $REPO harness.lua autocomplete.lua        87 PASS, 0 FAIL  (card command; +2 keep-20-of-47 checks)
    node run.js $REPO harness.lua                         50 PASS, 0 failure(s)  (Judge-level 27/20 checks)
    node run.js $REPO harness.lua splitstack.lua          48 PASS, 0 failure(s)  (new, QM-004)
    node run.js $REPO harness.lua debug.lua               101 PASS, 0 failure(s)
    node run.js $REPO harness.lua mailmoney.lua           58 PASS, 0 failure(s)
    node run.js $REPO harness.lua ux1.lua                 149 PASS, 0 failure(s)

`run.js` exits 0 even with FAIL lines: count `^FAIL`. `autocomplete.lua` prints no total.
`wow_lua_lint` (flavor forever): `Mail.lua` and `Judge.lua` "no issues found".

`splitstack.lua` scenarios: [1] Keep 20 of 47 through the real Fill mail button -> `SplitContainerItem(0,1,27)`
once, mail slot holds 27 Linen Cloth, bag keeps 20, after Send 20 remain and judge `keep`; [2] 15+12+20 with
cap 20 (7 split from the middle stack, 20 whole, 20 kept); [3] exact cap / bank alt: no split; [4] exact-slot
targeting; [5] bag families (Herb Bag skipped for cloth, used for herbs, two splits in one fill); [6] full bags;
[7] oversized attachment pulled back; [8] mailbox closes / combat / never settles / existing attachment +
reagent bag source; [9] the Silk Cloth reproduction, skip reasons, level-up, slot swapped.

Mutation check (`tools/harness/mutate-split.sh m1`): 19 one-line mutants of `Judge.lua` and `Mail.lua`
(wrong keep arithmetic, whole stack mailed, split flag, `>=` cap, split amount off by one, attach before settle,
split of an exact stack, no pullback, any bag family, no timeout, close/combat ignored mid-split, exact slot
ignored, finder skips the reagent bag, item ID unchecked, locked stack taken, link text decides, mail slot
overwritten, skip reason dropped): 19 of 19 caught. Two harness bugs found on the way and fixed: a split
stack stayed `isLocked` forever (the suite could never settle), and scenario [8d] had a second mailable stack
in bag 0 taking mail slot 2.

## Not proven / limits

- Verified in the harness only. The harness models Blizzard's container/mail calls from Forever's own source
  (`MailFrame.lua:1297` `GetSendMailItem` -> `itemName, itemID, itemTexture, stackCount, quality`;
  `MailFrame.lua:1495` `ClickSendMailItemButton(id, rightButton)`; `C_Container.SplitContainerItem(containerIndex,
  slotIndex, amount)`), not the live client.
- After pressing Send the split-off 27 leaves; if he cancels the mail instead the 27 goes back as its own stack
  and the next scan judges it `mail` whole (idempotent).
- QM-009 (`t_ac3bc2f2`) was writing `UI/Main.lua` and `Logic/Debug.lua` in this tree while I ran; the runs above
  include whatever of its hunks were on disk at the time. I did not edit `UI/Main.lua`.

## In-game acceptance (user)

1. At a mailbox, on a toon that is not the bank alt, with the bank alt set in Who is who: right-click a stack of
   at least 21 of something in `/qm` -> `Keep N here...` -> 20.
2. `/qm` -> `Fill mail: <bank> (N)`. Expect the mail to hold the surplus (47 -> 27), the bag to keep 20, chat
   `1 attached for <bank>`. Press Send yourself.
3. `/qm debug mail` right after the fill: paste the block (expect `split 27 -> bag B slot S`, `done: 1 attached`).
4. Silk Cloth: Fill mail again with the 1x Silk Cloth section; if it still skips, paste `/qm debug mail`
   (the step line now names bag/slot and the reason).
