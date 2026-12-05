# Market insights — spec and research (2026-12-05)

> **Partly superseded the same day by `market-pricing-proposal.md`**: the player wants CJ removed as a dependency and the best
> pricing engine possible, so D1 below (read CJ's data) no longer holds. §2 (what CJ does), §5 (UX surfaces) and §6 (edge cases)
> still apply.

Player ask: "I really like what Crafter's Journal is doing with market insights, spec out a similar feature in Facteur."
Reference screenshot: CJ's *To sell on the AH* panel + its row tooltip (verdict `good (0 of 3 warning signs)`,
three signal lines with ✓/✗ icons, a competition line, a reference-price line, "Up 48%: the last days it was ~1g").

This file is research + design, not a card. Decisions the player must make are at the bottom (§8).

Provenance tags: **[V]** read on this machine (CJ 0.75.1 source, Auctionator v357 source, his SavedVariables,
`wow_api_diff` flavor forever); **[R]** not verified here.

---

## 1. What Facteur can and cannot do — read first

- **Facteur never scans, posts, buys or bids.** The AH panel's contract (QM-094) is *display + drag + recategorize*.
  Market insights are **advice on a row**, nothing more. No `C_AuctionHouse.*` call anywhere in `src/` (guardrail test, §7).
- **Facteur does not start a full scan.** Forever refuses a second `ReplicateItems` inside 15 min of the previous
  one, and the limit is per ACCOUNT, not per character [V: CJ Scanner.lua:36-49]. A second addon asking would burn the
  player's one scan. Auctionator (his `replicate_scan_3 = true` [V: Auctionator.lua SV:51]) and CJ already scan.
- **So the feature is a reader.** It computes signals from data two neighbours already store.

## 2. What CJ actually does (the thing he likes) — [V] source read

CJ's insight is NOT magic; it is four cheap signals computed from *snapshots between scans*, with no attempt to count
sales (it states why: an auction that disappears may have sold, expired or been cancelled — the client gives no id).

| signal | rule (CJ constants, Market.lua) | flag means |
|---|---|---|
| **Stuck** | of the cheapest auctions (≤ +10% of the min) in scan N, how many are still there in scan N+1; survival model → expected life of a cheap auction; needs ≥ 24 auction·hours exposure and ≥ 6 h between scans | life ≥ 24 h: the cheapest listings don't sell |
| **Floor price (nailed)** | min unit price moved < 3% for ≥ 1 day **and** ≥ 5 auctions sit within 5% of the min | can't undercut any more |
| **More supply** | units for sale now vs the snapshot ≥ 20 h older: ≥ +50% **and** ≥ +10 units | the market is filling |
| **Competition** | auctions / units within +5% of the min (info only, never flags alone) | how crowded the floor is |
| **Reference price** | median of the daily minimums of the last 3 days with a scan, ignoring the last 6 h | min > 1.5× ref = *inflated*; < ref/1.5 = *dumped*; shown as "Up 48%: the last days it was ~1g" |

Verdict (Market.lua:526): `avoid` = stuck, or (floor-nailed AND more supply); `watch` = any one flag; `good` = ≥ 2
signals known and none flagged; otherwise `unknown` ("few data"). TSM regional demand is a 4th optional signal.

**Where CJ keeps the data** [V, sampled from his `CraftersJournal.lua`, 3.3 MB, 19 scans, 12-03 → 12-05]:
- `CraftersJournalDB.history[house]` = list of `{ time, elapsed, snap, stuck }`
  - `snap = ";itemID:minUnitBuyout:auctions:median:units;..."` (~50 KB/scan, ~2,500 items)
  - `stuck = ";itemID:stillThere:cheapOnes;..."` (present only when the previous scan was 15 min – 24 h earlier)
- `CraftersJournalDB.track[house]` = `{ time, v = 3, packed = ";itemID:count:buyout:seller=packedTimeLeft;..." }`,
  the last scan's auctions within +10% of each item's min.
- **Only profession items are tracked** (reagents, crafted outputs, scrolls, his invest list — History.lua:43).
  A random bag item has no CJ history.
- `house` key = `"gm14-Alliance"`: **Facteur already computes it** (`Prices.HouseKey()`) and already reads
  `CraftersJournalDB.track` (`Data/Prices.lua:Track()`), so the dependency is not new.

**The other store**, Auctionator v357 [V: Source/Database/Mixin.lua:154]: `Auctionator.Database:GetPriceHistory(dbKey)` →
rows `{ rawDay, minSeen, maxSeen, available }` per scan DAY (21 days default). Not a public API (the public v1 has
price + age only) → pcall + shape check, fail closed, like `Logic/Auctionator.lua`. Covers *every* item Auctionator
has scanned, tracked by CJ or not. `dbKey` = `tostring(itemID)` or `gr:<id>:<suffix>` — `Prices.lua` already resolves
which key answers.

## 3. Signal coverage by source

| signal | CJ history | Auctionator history only |
|---|---|---|
| Stuck (survival of the cheap ones) | yes | **no** (needs per-auction data) |
| Floor nailed | yes | min-unmoved only — **no wall count**, so it cannot flag |
| More supply | yes (scan-resolution) | yes (day-resolution, `available` today vs yesterday) |
| Competition | yes (`track`) | no |
| Reference / inflated / dumped | yes | yes (daily mins) |

Consequence: CJ-tracked items get the full four; everything else gets a **partial** read (2 of 4 signals) and says so.

## 4. Data model (all derived, nothing new persisted in v1)

`ns.Market` (new `Logic/Market.lua`, loads after `Data/Prices.lua`):

```
Market.Index()                    -- lazy, coroutine-sliced; stamp = house .. #history .. lastTime .. track.time
Market.Signals(itemID, link)  ->  {
  verdict   = "good" | "watch" | "avoid" | "unknown",
  source    = "cj" | "auctionator" | "none",       -- "auctionator" = partial
  known     = n, flags = n, total = 4,
  stuck     = { known, flag, lifeHours, rem, tot },
  floor     = { known, flag, days, listings },
  supply    = { known, flag, from, to, growth, hours },
  wall      = { known, listings, units, price },   -- info only
  ref       = { price, days, ago, inflated, dumped },
  scanAge   = seconds since the newest data point,
}
Market.Lines(sig) -> { { text, flagged|nil, info|nil }, ... }   -- one place that composes every sentence
```

- Pure functions over parsed data; the readers (CJ SV, Auctionator DB) are the only impure part and live in one
  function each, `pcall`-wrapped. Cost rule: build the index **only for the item ids the AH panel/tooltip asked for**
  (a set), one pass over ≤ 200 history entries, sliced with `debugprofilestop` (≤ 3 ms per frame). CJ needed a
  coroutine for 56,000 auctions / 61 scans (~350 ms in one go [V: its Market.lua:51-57]); his 19 scans × ~2,500 items
  is smaller, but **measure in game** — `/fac debug` prints build ms (§6), no guessing.
- Reads the **live global** `CraftersJournalDB` (not the file on disk).
- Constants: same thresholds as §2 (the values are CJ's published comments), written as Facteur's own code; credit CJ in
  the release note. Do not paste CJ's source.
- `ns.db.flags.market`, absent = off, account-wide (feature-design §5): off = no reads, no strings, no tooltip lines.

## 5. UX — where it shows, in reading order

1. **AH helper panel row** (`UI/Auction.lua`, the panel QM-094 made): a small verdict tag on the name line, between the
   name and the chip — `good` / `watch` / `avoid` / `partial` (grey = few data). The row's second line keeps the price
   sentence. **This card must wait for QM-120** (same file, row geometry being rewritten right now).
2. **Row tooltip** (the existing `OnEnter`): append the block CJ shows — header `Market  watch (1 of 3 warning signs)`,
   one line per signal with the ReadyCheck ✓/✗/? textures (client art, no new asset), the competition line in dim grey,
   the reference line (`Cheapest now 1g47s; the last 3 days ~99s (+48%)`), and one closing sentence only for `avoid`.
   A partial item prints the missing signals as `needs a full AH scan` rather than hiding them.
3. **Facteur item tooltip block** (`UI/Tooltip.lua`, cap is 4 lines): ONE extra line `Market: watch - stuck` for items
   whose Facteur verdict is `auction`. Full text stays on the panel. (Decision D4.)
4. **`/fac debug` section `market`** (house rule: the player gets diagnostics, not another guess): flag state, house key,
   CJ scans used + age of the newest, items in the index, build ms (worst frame, total), per-source counts
   (`cj=n auc=m none=k`), and for one item `/fac debug market <itemID>` the raw numbers behind each signal.
5. Out of v1: the main window rows, the Gold tab, Orders. (An insight on an order's price ceiling is a good v2.)

## 6. States and edge cases

- **No CJ** → every item is `auctionator` (partial) or `none`. **No Auctionator either** → feature draws nothing.
- **Stale data** (newest point > 24 h): signals still compute, the tooltip says `last data 22 h ago`; `stuck` needs the
  last *comparison* inside the 24 h gap rule, so a 22.7 h gap (his latest, 12-05 23:17) is borderline — show it.
- **House key** pending / mismatch: use `Prices.HouseKey()`, fall back to the newest house exactly like
  `Prices.Track()`, and say so (`other house's scans`).
- **Random-suffix gear**: CJ keys by plain item id (conflates suffixes). v1 scope = trade goods, consumables, crafted
  items. Gear → Auctionator read by link, partial only.
- **One-auction market** (min *is* the item): `wall.listings = 1`, flags nothing; never claim "stuck" below the
  exposure floor (24 auction·h) — print `few data`.
- **Secret values / combat**: not involved; the data is SavedVariables strings and Auctionator tables.
- **Cold item cache**: name comes from the row, not the signal; nothing here calls `C_Item`.
- **Index still building**: serve the previous index (or "few data") and repaint once on completion — CJ's own pattern.

## 7. Implementation shape and proof

Files: `src/Facteur/Logic/Market.lua` (new; toc after `Data/Prices.lua`; `run.js` list; `runall.sh` loop — the three
wirings), `UI/Auction.lua` (tag + tooltip), `UI/Tooltip.lua` (one line), `Logic/Debug.lua` + `tools/harness/debug.lua`
`SECTION_HEADERS` (the section). Must NOT change: `Logic/Judge.lua`, `Data/Prices.lua`, `UI/Main.lua`.

Proof the cards owe:
- **Fixtures are production shapes, not hand-made strings**: lift 2–3 items × all 19 snapshots from his real
  `CraftersJournal.lua` (ids + numbers only) into a harness fixture, plus a `stuck`/`track` pair. A fixture that
  encodes the author's belief is how QM-077/QM-054 shipped wrong; here the strings come from the client's own writer.
- One suite per signal with the boundary cases (23.9 h vs 24 h life, 2.9% vs 3.1% price move, 4 vs 5 listings, +49% vs +50%
  supply, 9 vs 10 units) and one mutant per rule, each CAUGHT with a named FAIL.
- **Fail-closed readers**: a CJ DB with a different shape, an Auctionator without `GetPriceHistory`, a row with a string
  price → `none`, never a throw.
- **Guardrail test**: grep built `src/` for `ReplicateItems`, `GetReplicateItem`, `PostItem`, `StartCommoditiesPurchase`,
  `PlaceBid`, `C_AuctionHouse.` → zero hits.
- Window: a `wowlua` screenshot test for the panel row tag at uiScale 0.64 (the gate sees no pixels otherwise).
- In game, the player's close: `/reload`, open the AH, hover a row, `/fac debug market` paste-back.

## 8. Decisions only the player can make

| # | question | recommendation |
|---|---|---|
| D1 | Source of data | **Read CJ + Auctionator history; no scanner of Facteur's own.** A scanner doubles the 15-min budget fight and writes ~18 KB per scan to his SavedVariables on top of CJ's. |
| D2 | Does a verdict ever change a Facteur decision? | **v1 advisory only.** Judge integration is its own release: today `Judge` prices the AH from the current minimum, so an inflated min (the Westfall Stew case CJ documents) can flip *sell on AH* for an item that really sells at a third of that. That is the most valuable part and the riskiest — gate it behind a week of seeing the tags agree with what actually sells. |
| D3 | Items CJ does not track | **Show `partial`, never `good`.** Two signals out of four cannot clear an item; say so on the row. |
| D4 | Item-tooltip line | **Yes, one line, only on `auction` rows.** More than that fights the 4-line cap and CJ's own hover. |
| D5 | TSM regional demand as a 4th signal | **Skip.** It is the only signal that needs another addon's *app* data, and CJ already shows it. Revisit if `TSM_API` is loaded and he asks. |

**Pushback worth hearing:** CJ already prints these exact lines on its own row hover. What Facteur adds is (a) the tag on
the row you are already dragging from, so you stop hovering, (b) partial coverage for items CJ never tracks, and (c) — only if
D2 goes the long way — a verdict that does not trust a spiked minimum. If (a)+(b) are not worth a release to you, the
cheaper move is to turn off CJ's sell panel (option "Sell on the AH from your bags", `noAuctionSellWindow` in CJ's Options.lua [V]) and keep only Facteur's.

## 9. Card ladder (proposed, nothing created yet)

| card | what | tier | gate |
|---|---|---|---|
| QM-121 (Logic) | `Logic/Market.lua`: readers, index, signals, verdict, `Lines`, `/fac debug market`, flag, fixtures + mutants | complex (sonnet) | none |
| QM-122 (UI) | panel row tag + row tooltip + item-tooltip line + wowlua screenshot test | complex (sonnet) | parents: **QM-120**, QM-121 |
| QM-123 (Logic, later) | Judge uses the reference price: an inflated min is priced at ref × 1.15 for the AH-vs-vendor gate; a stuck item prefers vendor/DE | complex | parent QM-122 + a week of play; ships alone |

Release shape (house rule: Logic half and UI half ship in ONE version): **0.30.0** = QM-121 + QM-122, advisory;
**0.31.0** = QM-123 (a verdict change ships alone).
