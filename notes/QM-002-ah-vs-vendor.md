# QM-002: AH vs vendor verdicts on the real Crafter's Journal scan

Checked 2026-11-29 against `WTF/Account/112735769#1/SavedVariables/CraftersJournal.lua` (one record, `gm14-Alliance`,
v3, scanned 2026-11-28 21:52, 26,757 listings, 2,171 priced items). Reproduce with `tools/qm002/README.md`.

## What was verified (client data = the player's own save; no game run)
- `Prices.lua` vs an independent JS parse of the same bytes: **2171/2171 items identical** (cheapest unit buyout).
- `Judge:Verdict` vs an independent JS statement of the rule (5% cut, net >= 10s, net >= 3x vendor), on every priced item that has a
  vendor price: **5704/5704 identical** (1426 items x 1- and 20-stacks x Trade Good / plain loot).
  Result mix: AH 2662, vendor 1521, look 1521.
- The same 5704 verdicts come out of the untouched 0.11.0 sources: this card changes the text of the verdict and which scan is
  read, not what the verdict is.

## What was wrong / missing
1. **A verdict could not be checked by hand.** `AH 14s 82c` is the NET for the whole stack after the cut; a manual check shows the
   price per unit (78c). Nothing in the row said so. Now: `AH 14s 82c (78c ea, 3h)` and, when the vendor wins,
   `Vendor 1g 15s (AH 1g 9s)`. The row shows the first 24 characters (`UI/Main.lua` Truncate); the tooltip shows the whole line.
   Known limit: `Vendor 5g 47s (AH 13g 25s)` is cut to `Vendor 5g 47s (AH 13g 2` in the row, which reads like a wrong
   number, and the `other AH` flag falls past character 24 so it is tooltip-only. Read the tooltip, not the row, when comparing.
2. **House selection.** CJ files each scan under `gm<GetCurrentGameModeRecordID>-<UnitFactionGroup>` (CraftersJournal/Keys.lua) and
   the AH is per game mode and faction. Quartermaster read "the newest scan of any house". It now reads this client's own house
   first and only falls back to the newest of any house (flagged `other AH` in the text, `Prices.Source().exact == false`).
   Only one house exists in the save today, so this is hardening, not a fix of a visible bug.
3. Doc fix: CJ stores only auctions within 10% of each item's minimum (`History.NearMin`), so the cheapest price is exact and
   `listings`/`quantity`/`avgUnit` are not market depth.

## Re-running it on the live save (field order)
The game rewrites `CraftersJournal.lua` in hash order, and the order of `packed` / `time` / `v` inside a house record changes
between writes: the same scan (time 1795899123) was seen as `packed,time,v` and as `v,time,packed`, and the live file and its
`.bak` were observed with different orders at the same moment. The first version of the tools matched the record with a regex
that hard-coded `packed,time,v`; on the live file after a rewrite `cj-verdicts.js` exited 2 ("no track record found") and
`survey.js` / `make-pricing-fixture.js` threw a TypeError. All three now read the fields by name through `tools/qm002/cj-save.js`
(a small Lua-table reader for `CraftersJournalDB.track`; any order, LF or CRLF, extra fields allowed, truncated file = error, not
an empty result). `tools/qm002/run-real-data.sh <save> [<save> ...]` runs the whole check on each file given; run it on the live
save and the `.bak`. Result: `tools/qm002/real-data-run.txt`.

## Left for the player to decide (not changed)
- **VENDOR_RATIO = 3.** The AH must net 3x the vendor price to win. In this scan 369 items with a vendor price of 2s or more net
  between 1x and 3x vendor and get a `vendor` verdict: Thorium Poleaxe 13g 25s on the AH vs 5g 47s vendor, Truesilver Champion
  6g 84s vs 3g 85s. If that is too timid, the constant is the one-line change in `Data/Prices.lua`.
- **Deposit is still not modelled.** CJ's own planner (`Planner.AuctionCosts`) uses 5% of vendor price per 2 h on the faction AH
  (60% for 24 h), lost if the auction does not sell, 15% cut / 5x deposit on the neutral AH. Quartermaster assumes the 5% cut only.

## User decisions (2026-11-29, recorded by PM)
- VENDOR_RATIO is 2 (was 3): a full buyout stack must net at least twice its vendor sale before QM suggests the AH.
- Deposit stays unmodelled (the 5% sale cut remains the only assumption) -- deposit is refunded when the listing sells, so it is an unsold-risk, absorbed by the 2x headroom.
- **The scan is a snapshot.** It only moves when CJ scans (an AH visit). At check time it was 3 h old.

## The manual check (the card says `/ag`)
No installed addon registers `/ag` (searched every `.lua`/`.toc`/`.xml` under `_forever_\Interface\AddOns`). Closest real commands:
Auctionator `/atr`, Goldwright `/gw`, Crafter's Journal `/cj`. Treated as "a manual price check on the same item". In game, one line:

    /run local i=279981 local m for _,r in pairs(CraftersJournalDB.track) do for c,b in r.packed:gmatch(";"..i..":(%d+):(%d+):") do b=b/c if not m or b<m then m=b end end end print(m,Auctionator.API.v1.GetAuctionPriceByItemID("q",i))

229 characters; run offline against the real save it prints `64` for 279981 (Basic Campfire Kit), `78` for 2318, `549` for 279978.
Compare that with the unit price in the row tooltip (`/qm`, hover the item) and with the lowest buyout per unit on the AH itself.
Differences of a few copper are scan age, not a bug; a different order of magnitude is.
