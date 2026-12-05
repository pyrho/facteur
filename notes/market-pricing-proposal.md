# Facteur price engine — proposal (2026-12-05)

Supersedes the data-source decision in `market-insights-spec.md` (that spec assumed CJ stays; it does not).
Player brief: *"the best possible market analysis to correctly price my items — maybe there's an even better way than what CJ does."*

Provenance: **[V]** read on this machine (sources, his files, `wow_api_*` flavor forever). **[R]** reported / not yet proven here.
**[P]** needs an in-game probe before anything is built on it (probes in §9).
Nothing in this file has run in game.

---

## 1. Restating the job

"Price correctly" is four decisions per stack in the bags, not one number:

1. **Where**: AH, vendor, disenchant, or hold. (Facteur's Judge already does this from a single price.)
2. **At what price** to list.
3. **How many, and for how long** (stack split, 12/24/48 h).
4. **How sure are we**, and why.

The target quantity is **expected net gold per unit of the player's time**, not "the cheapest minus 1c".
Net of the AH cut (0.95), the deposit lost on expiry, and what vendoring/DE would have paid already.

## 2. What CJ does, and where it is weak [V]

CJ turns scan snapshots into four threshold flags (stuck / floor-nailed / more supply / competition) and a median-of-3-daily-mins
reference. It is a good *alarm*. As a *pricing* engine it has structural limits:

| CJ limit | why it matters for pricing |
|---|---|
| Works on the **minimum** | One 1-unit bait listing, or one dump, moves the minimum and every signal built on it. The price a stack of 20 will actually face is the *depth* of the ladder, not its first rung. |
| "Stuck" counts every disappearance as a sale | An auction that vanished may have **expired**. CJ says so itself: its life estimate is "at most the real one". So its *stuck* flag is trustworthy; its *not stuck / good* is optimistic. |
| Four independent thresholds (24 h, 3%, 5 listings, +50%) | No single number answers "if I list at X, when does it sell?". Thresholds also disagree at the edges (49% vs 50%). |
| Counts **your own** listings as competition | Your auctions are on the ladder. A signal that includes them tells you to undercut yourself. (CJ reads the owner, Scanner.lua:726, but its signals don't exclude yours.) |
| Never sees an outcome | It never learns whether its advice sold. |
| Only profession items, 7 days, ~18 KB/scan | No longer memory, no weekday pattern, nothing for gear/consumables outside crafting. |
| Demand only via TSM region numbers, used raw | Region-wide sold/day is not your realm's sold/day. |

## 3. What can and cannot be known (the honest limits)

- **Cannot know**: whether another seller's auction sold, expired or was cancelled. The client gives no outcome and no auction id in a replicate scan.
- **Can know, exactly**: every listing at scan time — `itemID, count, buyout, owner, ownerFull, timeLeft band` [V: `C_AuctionHouse.GetReplicateItemInfo` + `GetReplicateItemTimeLeft`, forever]. Whether `owner` is non-nil at runtime is **[P]**.
- **Can know, exactly, for YOUR auctions**: `C_AuctionHouse.GetOwnedAuctions()` → `auctionID, status, quantity, buyoutAmount, timeLeftSeconds, timeLeft` [V: `OwnedAuctionInfo`]. An auction that leaves the owned list is a sale, an expiry or a cancel; the sale/expiry **mail** (and `GetInboxInvoiceInfo`, a legacy global that exists [V]) names which, with the price and the deposit/cut. That is the only ground truth available, and it is *yours*.
- **Can bound**: others' disappearances, using the time-left band. If an auction's *remaining time at the last scan* exceeds the gap to the next scan, it cannot have expired in between → its disappearance was a sale (or a rare cancel). Band edges are **[R]** (Classic: <30 min / 30 min–2 h / 2–12 h / >12 h) and **[P]** — but your own `OwnedAuctionInfo` carries both `timeLeft` and `timeLeftSeconds`, so Facteur can *measure* the band edges from your own posts.
- **Server limit**: a full scan is refused inside 15 min of the previous one, per account [R, CJ Scanner.lua:36-49]. Facteur must never request one. It only listens.

## 4. Data layers, ranked by trust

| layer | what | trust | where from |
|---|---|---|---|
| L1 | **your** posts and their outcomes (sold at p, expired, cancelled) | ground truth, sparse | `GetOwnedAuctions` diffs + sale/expiry mail + chat system messages [V APIs] |
| L2 | **the ladder**: every listing at scan time | exact, no outcomes | passive listener on Auctionator's full scan (`replicate_scan_3 = true` on this machine [V]) |
| L3 | **ladder dynamics**: diff of consecutive ladders, expiry-censored by time-left | inferred | L2 pairs |
| L4 | **external demand prior**: TSM region `regionSoldPerDay`, `regionSalePercent`, `regionMarketValue`, realm `minBuyout/marketValueRecent` | day-old, region-wide | `TradeSkillMaster_AppHelper` data, 12-04 01:14–12:17, present for `Forever-EU` + `PvP-Alliance` [V: `AppData.lua`] via `TSM_API.GetCustomPriceValue` |
| L5 | daily aggregates (min, max, units for sale, 21 d) | coarse, already stored | `Auctionator.Database:GetPriceHistory` [V, non-public: pcall + shape check] |

Facteur never needs CJ. L5 + L4 alone is a *partial* engine (§8, phase A).

## 5. The model: a queue, not four thresholds

For goods that are fungible (trade goods, consumables, most crafted items), buyers take the cheapest listing first. So the one number that
decides your sale time is **how many units are ahead of you**, and how fast that queue drains.

```
ladder   L(p)   = units listed at unit price <= p                (your own listings excluded)
demand   D      = units/day that leave the cheap end             (estimated, §5.2)
inflow   S(p)   = units/day newly appearing at <= p              (from ladder diffs)
drain    R(p)   = D - S(p)                                       (<= 0 means the queue never clears: "stuck")
wait     T(p)   = L(p) / R(p)    days until the units ahead of you are gone
sell     P(p,d) = 1 - exp(-d / T(p))   probability to sell within the duration d   (first model; calibrated in §6)
```

This one structure *contains* CJ's signals: stuck = `R <= 0` or `T` huge; floor-nailed/competition = `L(p)` just above the minimum;
more supply = `S` rising; inflated/dumped = the ladder's *depth price* far from its history.

### 5.1 Reference price from depth, not from the minimum
`depthPrice(k)` = the unit price where the ladder reaches `k` units, `k = max(your stack, one day of D, 5)`. Track it per day as a
robust level (median/EWMA over 14 days, spikes judged against its own MAD, not a fixed 1.5x). Bait listings (<= 2 units far under the
ladder, repeated by one owner) are shown but never move the level. *Up 48%* then means "the depth price is 48% over its 14-day level".

### 5.2 Demand, three ways, combined
1. **Observed**: units that vanished from the cheap end between two scans, **excluding** those that could have expired (time-left censoring), divided by the gap in hours. Pool all scan pairs with exposure weights (Gamma-Poisson posterior: gives a number *and* an interval, and says "unknown" below a minimum exposure rather than guessing).
2. **TSM prior**: `regionSoldPerDay` × a **realm factor** learned from the items where both exist (median of `D_obs / D_tsm`). The factor is the answer to "region numbers are not my realm". No TSM → no prior, the observed number stands alone.
3. **Your own sales** (L1): the best evidence for the items you actually sell; tightens the posterior for those items.

### 5.3 Recommendation, not a verdict word
For each candidate price on a grid (min-1c, depth prices, round numbers) and each duration, expected value:

```
EV(p,d) = P(p,d) * 0.95 * p  -  (1 - P(p,d)) * deposit(d)  -  holdCost
pick    = argmax EV per day, subject to the player's patience preset (Fast / Standard / Patient)
```
compared against vendor net and DE value. Output on the row: **"list at 1g47s x 2, 24 h — ~9 h to sell (4-18 h), net 1g39s"**, the units ahead, and `low confidence` when the exposure is thin. A stack bigger than the daily demand gets a split suggestion (sell 6 now, the rest tomorrow), because dumping 20 units into a queue that drains 6/day sells the last ones at the bottom.

### 5.4 Things CJ does not do that are cheap here
- Exclude **your own** listings from `L(p)` (owner / `GetOwnedAuctions`).
- **Seller concentration**: one owner holding most of the units under your price = an undercut war; the estimate widens and the row says so.
- **Seasonality**: with >= 14 days of daily depth prices, a weekday/time-of-day factor (post Thursday evening, not Tuesday morning). Only shown when the data supports it.
- **Anchors** for crafted goods: reagent cost (Facteur's `Recipes.lua` already knows reagents) is a soft floor, vendor-sell a hard floor for raws; a depth price under both is flagged "dumping".

## 6. How we will know it is better than CJ (and when it is not)

The proposal is only worth building if it can be **measured**. Three measurements, all on his own data:

1. **Backtest** (offline, Python on his SavedVariables, as a PM research script): at scan *t*, predict for each ladder unit whether it is gone by *t+1*; score with Brier / log-loss against the censored truth. Baselines: CJ's rule, "undercut the minimum", Auctionator's price. Ship the engine only where it beats the baseline.
   - **His current CJ file cannot do this**: CJ keeps only the *last* scan's near-minimum auctions plus per-item aggregates [V]. The per-auction ladder history does not exist anywhere yet, so recording must start first (§8 phase B). Aggregate-level variants (supply, depth-less reference) can be backtested on the 19 snapshots today.
2. **Own-sales calibration** (online): every post is a prediction (`T`, `P`) logged *at post time* next to the realized outcome. The row shows `model: predicted 9 h, your last 12 posts of this item: 14 h`. A calibration factor per item class corrects the model; a class whose error stays large is downgraded to `low confidence` in the UI automatically.
3. **Shadow mode**: the engine runs and writes its predictions to SavedVariables for a week, drives nothing, and the report says how often it was right. Only then does a row show advice.

## 7. Cost, risk, and what the player pays

| cost | estimate | note |
|---|---|---|
| SavedVariables | **[P] measure on his real scan.** CJ's budget is ~18 KB/scan for near-min listings of profession items [V]. Proposed: full ladder (price band to +50%, <= 40 units) only for a **watchlist** (what any of his characters holds or has ordered: Syndicator knows alts' bags), per-item aggregates for the rest; 14 days; owner stored as a 16-bit hash | grows with scans, bounded by pruning |
| CPU | slicing like CJ's coroutine builder (<= 3 ms/frame); processing 56,000 auctions was ~350 ms in one go for CJ [V] | `/fac debug` prints worst-frame ms, never assumed |
| Complexity | recorder + store + estimator + calibration + UI; ~the size of CJ's Scanner+History+Market | the reason for phasing |
| Wrong confident numbers | worse than no number | shadow mode, confidence bands, "unknown" below an exposure floor |
| Rules | passive reader only. No `ReplicateItems` call, no posting, no buying, no clicks. A grep guardrail test fails the build on `ReplicateItems(`, `PostItem`, `PlaceBid`, `StartCommoditiesPurchase` | same boundary as QM-094 |

## 8. Phasing (each phase ships alone; nothing waits on a guess)

| phase | what | player sees | tier |
|---|---|---|---|
| **0** | drop CJ from `Data/Prices.lua`: Auctionator is the only price source (QM-107's link-aware path is the better one anyway) | nothing changes; `/fac debug` loses the CJ tally | trivial |
| **A** | partial engine on L5 + L4: depth-less reference, supply change, TSM sold/day, `partial` tag, row tooltip | tags + lines on AH panel rows | complex |
| **B** | **recorder**: passive listener (hook + `REPLICATE_ITEM_LIST_UPDATE`), watchlist ladder store, own-post/outcome log (L1), `/fac debug market` | nothing, except a debug section; **data starts accruing** | complex |
| **C** | offline backtest + parameter fit (PM script, his real data) → written report; decide go/no-go per item class | a report | research |
| **D** | engine in shadow mode, calibration log | nothing | complex |
| **E** | advice on the AH panel row: price, units ahead, ETA band, presets; then Judge uses the depth reference and EV (a verdict change: ships alone) | the feature | complex |

**Do B early, even before A is polished**: the ladder history is the one input that cannot be reconstructed later, and every day without it is a day the backtest cannot use.

## 9. In-game probes (run once before phase B; paste results back)

Open the AH after a full scan has completed (Auctionator's Scan button), then:

```
/run local n=C_AuctionHouse.GetNumReplicateItems(); local t={C_AuctionHouse.GetReplicateItemInfo(1)}; print(n, t[14], t[15], t[10], C_AuctionHouse.GetReplicateItemTimeLeft(1))
```
→ expect a count, an **owner name that is not nil**, a buyout, a band 0-3. If `owner` prints `nil`, seller concentration and own-listing exclusion fall back to `GetOwnedAuctions` (own) only.

```
/run local o=C_AuctionHouse.GetOwnedAuctions(); for i,a in ipairs(o) do print(a.auctionID,a.status,a.quantity,a.buyoutAmount,a.timeLeft,a.timeLeftSeconds) end
```
→ with one auction posted: the band and the seconds side by side (calibrates the band edges).

```
/run print(TSM_API and TSM_API.GetCustomPriceValue("DBRegionSoldPerDay","i:2589"), TSM_API and TSM_API.GetCustomPriceValue("DBMarketValue","i:2589"))
```
→ TSM region sold/day (needs the x1000 trick CJ uses for decimals) and realm market value; `nil` means the AppHelper data is not loaded this session.

```
/dump (GetBuildInfo())
```
→ the build every claim above rests on (CJ source read on 0.75.1; the checks above ran against the forever flavor index of this machine).

## 10. Decisions for the player

| # | question | recommendation |
|---|---|---|
| D1 | Build the recorder (Facteur listens to Auctionator's scans and keeps its own compact history)? | **Yes.** It is the only way to get ladder history, which both CJ-parity signals and the better model need. Cost: SavedVariables growth, measured in the probe/phase B and capped. |
| D2 | Shadow mode first (a week of predictions with no UI)? | **Yes.** It is how "better than CJ" becomes evidence. |
| D3 | Watchlist scope: what gets the full ladder | Everything any character holds or has ordered, plus anything he has ever posted. Everything else aggregates only. |
| D4 | TSM as a demand prior | **Soft dependency only (player, 2026-12-05): used when present, never required.** See §11. When absent the engine runs on observed demand alone and says so (`no TSM prior`). |
| D5 | Default patience preset | **Standard** (~1 day to sell), one click to Fast/Patient. |
| D6 | Does the engine ever change a Judge verdict? | **Only in phase E, alone in its release**, after the calibration report. |

**Pushback, once:** this is a serious engine, not a polish card. If "good enough" means *a tag next to each row*, phase A alone does it
in about a card and a half, with no recorder. The recorder, backtest and calibration are what turn *a tag* into *a price you can
trust*, and they only pay off if you will actually follow the recommended price for a few weeks so there are outcomes to learn from.

## 11. TSM is a soft dependency (player decision, 2026-12-05)

Invariants the cards must test, not just state:

1. Facteur never lists TSM in `## Dependencies`; at most `## OptionalDeps` (load order only).
2. Every TSM read goes through ONE function: `TSM_API` missing, `GetCustomPriceValue` not a function, a throw, a non-number, or `nil`
   all mean "no prior". Nothing else in the engine mentions TSM.
3. The suite runs the whole engine three ways: `TSM_API = nil`, `TSM_API` present but throwing, `TSM_API` answering. The first two must give
   identical output to each other and a valid (observed-demand-only) recommendation; a mutant that makes TSM required must be CAUGHT.
4. The row says which demand source it used (`observed`, `observed + TSM prior`, `own sales`) so a missing prior is visible, not silent.
5. Do NOT parse TSM's `AppData.lua` directly: it is TSM's private packed format (values like `8O4`), unsupported and fragile. `TSM_API` is the only door.

**Is running the TSM desktop app enough? No** [V, this machine]. The path is:
`TSM app -> writes TradeSkillMaster_AppHelper\AppData.lua -> AppHelper calls TSM_APPHELPER_LOAD_DATA -> (defined by the TradeSkillMaster addon) -> TSM_API`.
- `TSM_APPHELPER_LOAD_DATA` only exists when the **TradeSkillMaster addon is loaded**; AppHelper drops the data silently otherwise
  (`if not TSM_APPHELPER_LOAD_DATA then return end`).
- Per-character `AddOns.txt`: TradeSkillMaster and TradeSkillMaster_AppHelper are **disabled on Brinwen, Amelia and Nocturne**; Demetrius has
  no entry. TSM's own SavedVariables were last written Nov 19, so it has probably not loaded in game since.
- New data only enters the game at addon load: a fresh `AppData.lua` needs a `/reload` or a relog.
- His `AppData.lua` is from 12-04 (region tables 01:14-01:52, realm table 12:17), about 46 h old on 12-05 23:44: the app has run recently, which is the app half only.

So the demand prior needs the app running **and** TSM + AppHelper enabled on the character playing **and** a reload after a refresh. Recommendation:
do not enable TSM just for this. The recorder's observed demand (phase B) replaces the prior once it has a few days of scans; the prior only helps the cold start.
