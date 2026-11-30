# QM-041 evidence — Auctionator as the fallback AH price source

Card: `kanban/cards/QM-041.md`, DB `t_15fbcc66`. **No deploy, no commit, no tag, no version bump**
(`Quartermaster.toc` and `ns.version` stay 0.24.0).

## What shipped in the tree

| file | change |
|---|---|
| `Data/Prices.lua` | `AuctionatorUnit(itemID)` (public v1 API → `Database:GetPrice` → nil, each read `pcall`ed, 0/string/nil rejected); `Prices.Quote` = the one priority chain (CJ → Auctionator → nil) returning `{unit, source, ageDays}`; `Prices.Provenance`, `Prices.TriedText`, `Prices.Tally`/`ResetTally`, `Prices.AuctionatorReady`; `Prices.Unit` now reads the quote; `Compare` returns `worth, net, vendor, unit, source, ageDays`; `Detail(unit, source, ageDays)` adds `, Nd old` past 7 days **only** for Auctionator; `Status()` gains `cj/auc/none/auctionator`. |
| `Logic/Judge.lua` | `Compare`'s two new returns are threaded into `Detail`; the `look` reason is `"No AH price yet" .. Prices.TriedText(itemID)` (→ `No AH price yet (CJ -, Auctionator -)`); `Verdicts` calls `ResetTally` at pass start and puts `row.priceSource` on every `auction` row (display only — `GroupRows` copies it). |
| `Logic/Debug.lua` | the `prices:` line is `source=… entries=… cj=n auc=m none=k auctionator=yes|no cache=…`. |
| `tools/harness/prices.lua` | new suite, 38 checks, blocks [1]–[7]. |
| `tools/harness/mutate-qm041.py` | 7 mutants, all CAUGHT. |
| `tools/harness/harness.lua`, `debug.lua` | re-pinned: the `look` wording (exact new string + prefix-shape for the four profession rows) and the two `prices:` debug lines. |
| `tools/harness/countall.sh`, `runall.sh` | `prices` added to the suite loop (last element before `goldgraph`, so `harness.lua` stays final). |

Backups of every file I touched: `backups/QM-041/` (`Prices.lua.bak`, `Judge.lua.bak`, `Debug.lua.bak`,
`harness.lua.bak`, `debug.lua.bak`, `countall.sh.bak`, `runall.sh.bak`).

## Which access path is live, and the registration myth

**The public v1 API is live; there is no registration step to perform.** The card (and the file card)
say the caller "must be registered (see `Source/API/v1/` for the registration entry point)". In the
installed Auctionator **v357** there is no such entry point:

```lua
-- AddOns/Auctionator/Source/API/Internal.lua:9
function Auctionator.API.InternalVerifyID(callerID)
  if type(callerID) ~= "string" or callerID == "" then
    error("Invalid callerID. Use the name of your add-on.")
  end
end
```

So `Auctionator.API.v1.GetAuctionPriceByItemID("Quartermaster", itemID)` answers for any non-empty
string. The direct `Auctionator.Database:GetPrice(tostring(itemID))` is kept as the fallback for a
shaved/older build with no `API.v1` table (it is the exact function the API wraps,
`Source/API/v1/GetAuctionPrice.lua:11-17` → `Source/Database/Mixin.lua:82`), and `Database:GetPriceAge`
supplies the age.

**Second correction:** `GetPriceAge` returns **days**, not "seconds ago" as the card says —
`Source/Database/Mixin.lua:183` is `return GetScanDay()-days[#days]`. The 7-day staleness rule is
therefore an integer day comparison, and `Prices.Detail` prints `("%dd old")`.

Known limitation (out of scope here): a *geared* item whose Auctionator price lives under a
level/suffix key (`gr:<ilvl>:<suffix>`) is only reachable through the link-based API. QM asks by
itemID, so the plain `tostring(itemID)` key is what answers. Materials (the reported case) use the
plain key.

## Evidence (this tree, at the end of the run)

Tree fingerprint of my three files:

```
cbb76ad89b6a  src/Quartermaster/Data/Prices.lua
563a9d2f7ad0  src/Quartermaster/Logic/Judge.lua
74a7405eb382  src/Quartermaster/Logic/Debug.lua
```

- `bash tools/harness/countall.sh C:/…/src/Quartermaster …/qm041-gate2.txt` → **TOTAL ok=1967 fail=0**
  (26 suite lines + TOTAL; `prices ok=38 fail=0`, `harness ok=59 fail=0`, `debug ok=104 fail=0`).
- `node check.js` → **20 ok, 0 failed; highest upvalue count 38 (UI/Main.lua, unchanged)**.
  `Data/Prices.lua` max upvalues 5 / locals 16 (one more chunk local than before: `tally`).
- `bash tools/harness/compile51.sh <src>` (real Lua 5.1 via lupa) → **compiled ok=20 FAIL=0**.
- `node tools/mcp-lint.js` → **0 error(s), 0 warning(s)** (`notes/lint-forever.txt`).
- `python3 tools/harness/mutate-qm041.py` → **7 of 7 mutants CAUGHT**:

```
i auctionator-before-cj    CAUGHT  [1] CJ wins: the row's priceSource is CJ, not Auctionator
ii unguarded-api-throw     CAUGHT  [3] a public API that throws is swallowed and the database answers
iii zero-is-a-price        CAUGHT  [4] GetPrice returning 0 is not a price
iv look-loses-sources      CAUGHT  [3] the row falls back to look, naming both sources
v age-always-shown         CAUGHT  [5] a 3-day-old price reads exactly like a fresh one (no age tail)
vi provenance-lies         CAUGHT  [2] its row carries priceSource == Auctionator
vii tally-never-reset      CAUGHT  [7] a second pass counts the new bags only (the one item left is CJ)
```

`vii` was a SURVIVOR on the first sweep: the first version of the check asserted "a second pass
re-counts instead of doubling", which a map-keyed tally cannot fail (same keys rewrite themselves).
The check was replaced with the behaviour the reset actually exists for — an item that leaves the
bag stops being counted — and the mutant then died. The first check was dropped, not counted as caught.

## Acceptance, assertion by assertion (`tools/harness/prices.lua`)

| card acceptance | check |
|---|---|
| Fake Auctionator `GetPrice` 1234 for an item CJ lacks → `auction`, `priceSource == "Auctionator"`, counted in debug | `[2] a CJ-less item Auctionator prices becomes auction`, `[2] its row carries priceSource == Auctionator`, `[2] reason: net first, then the unit buyout -- 'AH 11s 72c (12s 34c ea)'` (the *net* is `floor(1234*0.95) = 1172`; `12s 34c` is the unit, exactly as the card's wording intended), `[7] Status counts the pass by source: cj=1 auc=1 none=1` |
| Both sources have the item → CJ wins, CJ's number | `[1] CJ wins…`, `[1] the value is CJ's number (AH 19g 0s, 20g 0s ea)`, `[1] Auctionator was never asked once CJ answered` (api=0 db=0) |
| No Auctionator → identical record shape and values | `[6] no Auctionator: the CJ row keeps its number and its source`, `[6] … an unpriced item is look, and the reason names both sources`, `[6] no Auctionator: no price record at all`, `[6] the dump says it is not readable` |
| An accessor that throws → `none`, no error, no partial price | `[3] a public API that throws is swallowed and the database answers`, `[3] both accessors throwing = no price`, `[3] the row falls back to look, naming both sources`, `[3] a throwing age read leaves the price standing and says no age` |
| `0` / `"1234"` / `nil` → all "no price" | `[4] GetPrice returning 0/string/nil is not a price` + the three `… stays look with no AH number` lines |
| Age > 7d → reason contains the age; ≤ 7d → unchanged | `[5] a 9-day-old Auctionator price shows its age` (`AH 11s 72c (12s 34c ea, 9d old)`), `[5] a 3-day-old price reads exactly like a fresh one`, `[5] exactly 7 days is not yet 'old'`, `[5] an unknown age adds nothing` |
| Priority CJ → Auctionator → none, never blended | `[1]` + `[1] Prices.Unit still reads CJ's unit price` + mutant `i` |

## Tree state during this run (honest note)

Two sibling cards were live in the same working tree while this card ran — **QM-037** (`UI/Main.lua`,
`UI/Settings.lua`, `UI/Skin.lua`: the Fill-button/CTA restyle) and **QM-039** (`UI/GoldGraph.lua`).
An early `countall` snapshot (17:12) showed `ux3 1 / qm029 1 / euitheme 2 / font 5 / splitstack 1`
FAILs; those are theirs, proved by running the same suites against a snapshot with my three files
swapped back to `backups/QM-041/*.bak` (same named FAILs, e.g. `[1] the Fill mail button IS the fake
accent`, `[1] the token set is complete … :: 23`). After they landed, the final gate above is 0 FAIL.
I touched no file they own and committed nothing.

## In-game acceptance (the player's, still open)

1. Reload. Open `/qm` on a toon whose bags hold a material Auctionator prices but CraftersJournal
   does not → the row must be `auction` with `AH … (… ea)`, not `look`.
2. `/qm debug` → the `prices:` line must read `cj=<n> auc=<m> none=<k> auctionator=yes`.
3. A material neither addon prices still reads `look / No AH price yet (CJ -, Auctionator -)`.
