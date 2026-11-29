# tools/qm002 -- AH-vs-vendor verdicts checked against the real Crafter's Journal scan (QM-002)

Needs `NODE_PATH` pointing at a `node_modules` with `fengari` + `luaparse` (same as `tools/harness`).
Nothing here writes to the game install; the save is only read.

| File | What it does |
|---|---|
| `cj-verdicts.js` | Loads the player's REAL `WTF/.../SavedVariables/CraftersJournal.lua` into a Lua VM, runs `Data/Prices.lua` + `Logic/Judge.lua` on it and checks them against an independent JS parse of the same bytes: (1) every priced item's cheapest unit buyout, (2) `Judge:Verdict` for every priced item that has a vendor price, as 1- and 20-stacks, Trade Good and plain loot, (3) a table of chosen items. Exit 1 on any disagreement. |
| `pricing.lua` | Harness add-on (`node run.js <addon> harness.lua pricing.lua`): 100 real signatures copied from the save, the verdict texts, house selection and the degraded cases (no CJ, no `time()`, other house). Generated, do not hand-edit. |
| `make-pricing-fixture.js` | Regenerates `pricing.lua` from a newer save (`node make-pricing-fixture.js <CraftersJournal.lua> > pricing.lua`). The `EXPECT` unit prices are computed in JS, not by the addon. |
| `survey.js` | Lists real examples in the scan where the vendor beats the AH, where the AH nets 1-3x vendor (the borderline), and where the AH wins big. |
| `cj-save.js` | Shared reader: pulls `packed`, `time` and `v` out of each `CraftersJournalDB.track` house record BY NAME. The game writes those fields in hash order and the order changes between writes (`packed,time,v` one write, `v,time,packed` the next), so nothing may match them by position. Used by the three tools above. |
| `cj-save.test.js` | No-dependency test for `cj-save.js`: all 6 field orders x LF/CRLF, extra/nested fields, brace-looking strings, a nested `track` elsewhere, two houses, incomplete and truncated files; given real files it checks they carry the same scan. `node tools/qm002/cj-save.test.js [save.lua ...]` |
| `run-real-data.sh` | The whole check on every save file given (test, `cj-verdicts.js`, fixture regenerated and compared to the committed `pricing.lua`). Run it on the live file AND the `.bak`. |
| `real-data-run.txt` | Output of the last `run-real-data.sh` run on the live save and its `.bak` (2026-11-29), which had different field orders. |

```
export NODE_PATH=<dir with node_modules>
W="C:/Program Files (x86)/Battle.net/World of Warcraft/_forever_"
node tools/qm002/cj-verdicts.js src/Quartermaster "$W/WTF/Account/112735769#1/SavedVariables/CraftersJournal.lua" "$W/Interface/AddOns" \
     2318:20 2459:20 279981:20 8212:1:15          # id:count[:classID]; class 7 = Trade Good (default), 15 = plain loot
cd tools/harness && node run.js ../../src/Quartermaster harness.lua ../qm002/pricing.lua
# everything on the real save in one go (run on the live file and on its .bak; the game flips their field order between writes):
bash tools/qm002/run-real-data.sh "$W/WTF/Account/112735769#1/SavedVariables/CraftersJournal.lua" "$W/WTF/Account/112735769#1/SavedVariables/CraftersJournal.lua.bak"
```

Where the other numbers come from (label them when quoting):
- **Prices**: the player's own scan (`track.packed`), exact cheapest unit buyout per item. CJ keeps only auctions within 10% of
  each item's minimum, so counts/averages derived from it are not market depth.
- **Vendor values** in `cj-verdicts.js` are CJ's shipped `ES.Data.SellPrices` (1923 items), what CJ itself falls back to when
  `GetItemInfo` is not cached. They are not read from the live client; in game `Scan.lua` uses `GetItemInfo`'s 11th return.
- **Item names**: `GoldwrightData_Names_enUS`.

Gotcha: `harness.lua autocomplete.lua` runs ONLY autocomplete's `RUN` (the last file assigned wins), so the routing/price checks
in `harness.lua` need `harness.lua` on its own; `pricing.lua` replaces `RUN` the same way.
