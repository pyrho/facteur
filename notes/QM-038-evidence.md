# QM-038 evidence — the Settings GOLD column keeps only its two inputs

Player ask: *"In the Settings tab, under the GOLD header, remove the gold details (but keep the settings
inputs for 'keep on each toon' and 'keep on this toon'). The details will be moved to the Gold tab."*

Working tree only: **no deploy, no commit, no tag, no version bump** (`Quartermaster.toc` and `ns.version`
stay 0.24.0).

## What changed — `src/Quartermaster/UI/Settings.lua`

**Removed (display only):**

| gone | was |
|---|---|
| the per-character ledger rows (`LedgerRow`, `ledgerRows`, `GOLD_STEP`, `GOLD_ROWS`) | one frame per purse: `<name>` left, `<exact purse>` right, banded `.10/.20`, `(you)` marker, "no character recorded yet" placeholder |
| `goldTotal` | `total 1,234g 56s across 7 toon(s) (+N more)` |
| `goldStatus` | the surplus sentence: `you carry …, … over the keep (this toon's amount / the account amount), for <bank>`, the `set a keep amount…` / `set a bank alt above…` prompts, and `Gold.BankLine()` on the bank alt |
| the `sub` subtitle | `each character's purse, richest first` |
| the `foot` line | `nothing is sent until you press Send in the mailbox` |
| the account hint's example | `e.g. 500 / 5g 41s / 1c` → now `blank clears it` |

**Kept, untouched in behaviour:** both labels (`keep on each toon`, `keep on this toon`), both EditBoxes
(globals `QuartermasterKeepGold` / `QuartermasterKeepToon`, `InputBoxTemplate`), their `OnEnterPressed` /
`OnEscapePressed` handlers, their validation chat lines, `RefreshGold`'s call sites
(`Settings.RefreshPage`, `Main`'s `PLAYER_MONEY`), the `GOLD` header + its accent `TitleRule`, the Graph
button (the switch to the GOLD tab — still pinned by `tabs` [8]), and every `ns.db.goldKeep*` key.

**Layout (spec 4):** the rows moved to `GOLD_ROW_TOP = 76` (the left column's `ROW_TOP`) with
`GOLD_ROW_STEP = 52`: label at −76, box at −92, toon label at −128, box at −144. The ledger used to push
them to −258/−310 with the sentence at −362 and the footnote at −402; the column now ends at −166. The
rows keep their anchor *targets* (`TOPLEFT` of the page at `COL_G`); only the Y offsets follow the header,
which is what "shrinks to fit the two inputs, no trailing gap" needs. Page height, the divider hairline,
the footer band and the left column are untouched.

**Hint text rationale:** the acceptance rule is "no fontstring in that section renders a formatted gold
value (`\d+g`, `\d+s`, `\d+c`)". The old example (`5g 41s`) *is* such a value, so it had to go; the chat
refusal on a bad parse (`type 500, 5g 41s, 150s20c or 1c`) still teaches the accepted forms. The toon hint
(`blank = the account amount`) survives — it renders no amount.

No new client API is used: the change is deletions plus two text literals; `check.js`, the real Lua 5.1
compile and `mcp-lint` (flavor forever) were the client-side checks.

## Test re-pins (old checks pinned the removed display — a fixture reason, not a code reason)

| suite | old check | new check |
|---|---|---|
| `tabs` [5] | "the ledger shows the known toons" / "a purse recorded while it was hidden is there" (Mara-Zed) | "the keep box is empty: nothing saved yet" + "no recorded purse is on this page any more" (`(you)` marker) + **the repaint is now read from the keep box**: `ns.Gold.SetKeep("777")` while on ITEMS → `777g` on switch (the refresh-counter check is unchanged) |
| `tabs` [8] | (did not exist) | 6 new checks: both labels present; **no fontstring renders `\d+g`/`\d+s`/`\d+c`**; the money pattern is not vacuous (it does match `178g 70s 50c`); no purse / `toon(s)` / `(you)` / "over the keep" / "set a keep amount" / "nothing is sent until" text; the rows sit −60…−120 (no ledger-sized gap) and are 52px apart for a 22px box (no overlap) |
| `ux3` [11] | "both ledger rows are drawn" + their odd/even `__qmStripe` bands + "the ledger still names the purses" + "the total line is still there" | "the GOLD column draws no ledger row any more" (0 striped page children), "names no purse and no total", **positive control** "the GOLD header is still drawn", both keep boxes still EditBoxes. The `.10/.20` banding rule is still pinned on the ITEMS rows in `ux3` [8]/[9] |
| `qm014` [5] | "the ledger shows a character and its exact purse", "marks this character as you", "the gold section names the surplus rule" | "no fontstring on the settings page renders a gold value" (FontStrings only — the boxes' text is an EditBox value), pattern-not-vacuous control, "the ledger is not on this page any more", **both keep labels are still there**, the account box still reads `100g`, and **the readout moved**: `Tabs.Select("gold")` → the graph page draws `Nocturne` and `178g 70s` |
| `autocomplete` | "the settings page lists this character's purse" (scanned page children for a `name`+`money` row) | "the settings page draws no ledger row any more", **positive control** the `GOLD` header is on the page, and "the GOLD tab draws this character's ledger row" (recursive text walk of `QuartermasterGoldGraph`) |

Nothing else moved: the inputs' own save/reload checks in `autocomplete` (`300g`/`200g`/`0`/junk,
Escape-refill from the account amount) are untouched and green.

## Anti-vacuity — `tools/harness/mutate-qm038.py`

Baseline: `tabs` 91/0, `qm014` 30/0, `autocomplete` 119/0. **8 of 8 mutants CAUGHT, each by its named check:**

| # | mutant | caught by |
|---|---|---|
| i | the `total … across N toon(s)` line comes back | [8] no fontstring renders a gold value (`total 0c across 0 toon(s)`) |
| ii | the surplus sentence comes back (no money in it) | [8] no purse/total/surplus sentence is left |
| iii | **the second INPUT is deleted instead of the display** (the card's own bad fix) | [8] the gold keep box and the per-toon keep box are on the page |
| iv | `RefreshGold` returns before filling the boxes | [5] switching to SETTINGS repaints the page (keep amount while hidden) |
| v | the inline hint shows `5g 41s` again | [8] no fontstring renders a gold value |
| vi | the account box is never refilled from saved state | `autocomplete`: "settings gold shows the account row as 300g" |
| vii | `toonY = accountY` (the rows land on top of each other) | [8] the two rows do not overlap (52px pitch) |
| viii | the GOLD tab's details stop naming purses (display deleted, not moved) | `qm014` [5]: the GOLD tab is where the purses are drawn |

Mutant ii survived the first sweep because the sentence I injected did not carry the `over the keep`
phrase; the injected text now uses the real sentence, and the check also looks for `set a keep amount` /
`set a bank alt above`, so the whole removed family is pinned.

## Gate (real output, not exit codes)

```
check.js       20 ok, 0 failed; highest upvalue 38 (UI/Main.lua); UI/Settings.lua 22 upvalues / 47 locals
compile51.sh   compiled ok=20 FAIL=0        (real Lua 5.1 via lupa: the 60-upvalue cap is a compile check)
toccheck.sh    OK toc: 20 files listed, every one on disk, every .lua listed
mcp-lint       0 error(s), 0 warning(s), 5 note(s) across 812 lines (notes/lint-forever.txt)
countall       TOTAL ok=2012 fail=0   (prefix scratch/qm038-gate.txt; per suite: autocomplete 119, debug 104,
               mailmoney 63, ux1 167, ux2 148, ux3 68, splitstack 48, syndicator 41, qm014 30, qm016 61,
               qm017 35, qm018 58, qm019 109, qm020a 83, qm020b 69, ux4 125, api16001 26, qm021 63,
               qm022 80, qm029 53, prices 38, goldgraph 158, tabs 91, font 29, euitheme 87, harness 59)
```

A sibling card (QM-040, gold y-axis) is live in `UI/GoldGraph.lua` in the same tree; no file I touched is
in its set (`Settings.lua`, `tabs.lua`, `ux3.lua`, `qm014.lua`, `autocomplete.lua` were quiet for the
whole run) and `goldgraph` is 0 FAIL at the time of this gate.

## Not done / open

- **In-game acceptance is the player's**: open `/qm` → SETTINGS, the GOLD column should read `GOLD`
  (header) / the two labelled boxes / `Graph`, with no purse list, no total and no sentence, and both boxes
  should still hold the saved amounts after `/reload`.
- The surplus sentence (`you carry X — Y over the keep …`) and the bank-alt `Gold.BankLine()` line no longer
  render **anywhere on screen**; they were Settings-only. `/qm gold` still prints both in chat, and the GOLD
  tab's details section (QM-039) shows each purse, its share and the account total. If the player wants the
  surplus sentence on the GOLD tab, that is a new card (this one must not build Gold-tab UI).
- The `Graph` button in the column stays: it is the same switch the tab bar carries, and `tabs` [8] pins it.
