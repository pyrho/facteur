# QM-023 — professions affinity off: materials sell on the AH

Player instruction (verbatim): **"Drop the professions affinity entirely for now. I want to sell all
my mats on the AH."**

Tree only: nothing committed, tagged, deployed or version-bumped (toc + `ns.version` still 0.20.0 in
this tree when the card ran; a sibling card owns the next bump).

## What changed in the code

`Logic/Judge.lua` — `Judge:Verdict`, in order:
1. `TradeRoute()` deleted, and with it step 3 (`ns.Alts:Toon(roleKey)` / `"Material for your %s"`).
   No verdict reads `Professions.SUBCLASS_TO_ROLE` any more (the Data tables stay, per the card —
   `ROLES` still drives the who-is-who page and `ns.db.roles` still feeds the bank alt, the floor
   roster and the mail candidates).
2. The mail-to-the-enchanter route is gone: `Enchanter()` and `DEReason()` are deleted. A DE value
   above the vendor/AH now only sets the row hint, `DE ~X` (the old
   `DE ~X (bound: enchanter can't get it)` / `DE ~X (no enchanter set)` wordings are gone with it).
   The bound branch keeps the normal rules: vendor (or keep) plus the hint.
3. A trade good is SOLD or left alone. `entry.classID == Professions.TRADE_GOODS` came out of the
   step-5 bank-alt catch-all; after the AH compare fails, `if tradeGood then return "look",
   "No AH price yet" end` sits before step 5, so a material can never reach the vendor branch or the
   bank alt. Priced material that beats the thresholds -> `auction` (unchanged code path).

`UI/Main.lua` — `MailTargetFor` (the destination a chip's MAIL click picks) no longer reads
`SUBCLASS_TO_ROLE`: a material the player mails by hand goes where every other item's MAIL click
goes (bank alt, then first assigned toon). Spec 1/5 read literally — "trade goods get no profession
destination at all" — and it was the last `SUBCLASS_TO_ROLE` read outside `Data/`.

`UI/Settings.lua` — one small grey line above the who-is-who boxes:
`Profession routing is off - materials go to the auction house.` The boxes and `ns.db.roles` are
untouched (a "for now" switch, not a data migration). The page grew 700x600 -> 700x620 and
`ROW_TOP` 96 -> 112 so the line sits above the boxes without moving the gold column; the footer is
bottom-anchored, so the floors block keeps its gap.

## Suites re-pinned (deliberate, each renamed to the new rule)

* `tools/harness/harness.lua` — `leather/ore/herb -> profession toon` and `cloth -> bank alt` became
  `... is not routed ... (no AH price -> look)`; `profession routing still beats selling` ->
  `priced ore is sold, never routed to a profession toon`; `no price source -> bank alt` ->
  `look 'No AH price yet'`. NEW: `cloth with a tailor set is sold on the AH, not mailed to the tailor`
  and `cloth with a tailor set and no price -> look ... never her`. The CJ fixture now prices ore at
  20g each (the old 50c never cleared `MIN_NET`, so a "material is sold" check would have been
  vacuous). "never routes to the toon you are on" now pins "materials are not mailed at all".
* `tools/harness/qm016.lua` — blocks [3]/[4]/[5] rewritten: a DE number never picks a destination.
  [3] now pins `auction` + `DE ~1g 23s` hint (and vendor + `DE ~5s 0c` when the AH has no price),
  [4] the same without an enchanting role, [5] "the enchanting box changes nothing" (bound ->
  vendor + hint, unbound -> auction + hint, whoever is in the box).
* `tools/harness/ux1.lua` — the 7-row drawing fixture keeps its three MAIL rows as PLAYER
  classifications (`openWindow`), so header/sort/chip/summary/mute coverage is unchanged; two chip
  checks re-pinned to "the bank alt" (no profession mail target). The card's 58-item bag block [10]
  is re-pinned to the new truth: `keep=12 auction=4 vendor=6 look=36`, `Fill mail` with no name,
  4 headers when folded, `look=13` under the "ore" filter.
* `tools/harness/ux2.lua` — same fixture overrides (identical sections/row order, so every selection
  index is unchanged); the three blocks that COUNT overrides clear the fixture's first.
* `tools/harness/ux3.lua` — the settings-page pin is `700x620`, plus a positive check that the
  QM-023 line is drawn and the role boxes are still there.
* `tools/harness/qm017.lua` — non-priced worlds keep their two MAIL rows by classification (a priced
  world is left alone: there linen is an AH group, which is what block [2] measures).
* `tools/harness/syndicator.lua` — the hint scenarios plant `SetOverride(2589, "mail", "Coppergate")`;
  the reason column now reads `You set this`.
* `tools/harness/splitstack.lua` — the reagent-bag delivery to Amelia is a classification of 4306
  instead of the tailoring role.
* `tools/harness/qm018.lua` — the drop-target mail section comes from classifying the fixture's cloth
  (and ore, for block [9]); the "writes nothing" checks compare override COUNT before/after instead
  of "the table is empty". Block [9] now proves the Felcloth is NOT routed to the tailor even with
  Threadbare set.
* `tools/harness/debug.lua` — the dump's mail rows are a player classification of the ore in blocks
  [3]/[6]/[7]; block [3] pins `[You set this]`.
* `tools/harness/mutate-qm023.py` — NEW, 4 mutants, all CAUGHT (see below).

## Gate (all run against this tree, C:/Users/black/wow-addons/quartermaster/src/Quartermaster)

* `countall.sh` — 21 suites, **TOTAL ok=1530 fail=0** (harness 50, ux1 153, ux2 148, ux3 69,
  splitstack 48, syndicator 41, qm016 51, qm017 35, qm018 58, api16001 26, ...). `goldgraph` (75) and
  `qm022` are a live sibling card's files in the same tree, counted but not mine.
* `check.js` — **19 ok, 0 failed**, highest upvalue count 38/60 (UI/Main.lua), locals 156/200.
* `compile51.sh` (real Lua 5.1) — **compiled ok=19 FAIL=0**.
* `node tools/mcp-lint.js` — **0 error / 0 warning** (notes/lint-forever.txt).

## Mutants (`python tools/harness/mutate-qm023.py`, copies in scratch/qm023/mut)

    A1 the material -> profession route is back (step 3 mails a trade good)
       harness  CAUGHT pass=44 fail=6 :: FAIL leather is not routed to a profession toon
                 (no AH price -> look) :: mail/Material for your craft/Zephyrine
       ux1      CAUGHT pass=147 fail=6 :: FAIL [10] 4 sections ... :: keep=12 mail:Brigid=13 ...
    A2 a trade good is parked on the bank alt again (the step-5 catch-all)
       harness  CAUGHT pass=44 fail=6 :: FAIL ore ... :: mail/bank alt/Coppergate
       ux1      CAUGHT pass=147 fail=6 :: FAIL [10] ... :: mail:Coppergate=31 ...
    A3 a DE number above the vendor/AH mails the item to the enchanter again
       qm016    CAUGHT pass=46 fail=5 :: FAIL [3] DE above both does not mail the item ... :: mail
    A4 a bound item is kept for disenchanting when the enchanter is this toon
       qm016    CAUGHT pass=49 fail=2 :: FAIL [5] a bound item is vendored ... :: keep

## Still open / not done

* No deploy, no commit, no tag, no version bump (card instruction). The PM ships it.
* The player still has to accept it in game: `/qm` with cloth in the bags and a tailor set should
  read `AH ...` (priced) or `LOOK ... No AH price yet` (unpriced), never `Mail to <tailor>`.
* `Professions.SUBCLASS_TO_PROF` / `SUBCLASS_TO_ROLE` are now dead data. Kept on purpose (the card
  says leave the tables); if the switch ever comes back on, the route is one function plus one step.
* Row MENU/prompt wording that still says "mail to the tailor"? No — the row menu lists verdicts, not
  professions; only `MailTargetFor` named one and it is gone.
