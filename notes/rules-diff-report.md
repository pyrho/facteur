# The new decision model vs 0.29.33 — the differential run (QM-202)

Measured 2026-12-10 on the tree at version **0.29.33** (branch `wt/t_187eba86`),
headless, twice in a row with the same table. Nothing in the addon was changed to
get this result: the old decider is `Logic/Judge.lua` as it ships, the new one is
`Core/Rules.lua` (`ns.Rules.Resolve`), and both were fed the same rows, floors,
overrides, ledger and stock. The table below is the whole run — 20 cases seeded
from your `/fac debug` of Brinwen (44 hunter, bank alt Amelia Bankerson) plus the
arrangements the card asked for.

**Result: 20 cases. 12 agree in the decision (1 word-for-word identical, 11 differ
only in wording). 8 differ in the decision. 0 differences that no rule explains.**

One caveat that decides how rows 19–20 read: **this tree already carries QM-200**
(the fix you approved today). If the 0.29.33 on your PC is older than that, the
old side *there* would still say "Keep 32" on your bandages; in this tree both
deciders mail the same 12 units, which is the fix proved rather than a change.
Everything below is measured on this tree, branch `wt/t_187eba86`.

In one sentence: **the new model differs from 0.29.33 in exactly 8 places, and
here they are** (one line each, then what they mean in game):

| # | case | item | old decider | new resolver |
|---|---|---|---|---|
| 1 | bound | 211527 Cozy Sleeping Bag | keep 1 — "BoP" | keep 1 — "Bound" |
| 2 | quest | 268824 The Friz Special | keep 1 — "Quest item" | keep 1 — "Quest item" |
| 3 | equip-set | 9842 Banded Pauldrons (set Holy) | keep 1 | keep 1 |
| 4 | bank alt playing | 211527, floor 20, bags 1 | keep 1 — "BoP" | keep 1 — "Keep 1 here (bank alt)" |
| 5 | keep, no floor | 8544 ×5 | keep 5 — "You set this" | keep 5 — "Keep 5" |
| 6 | plain, no floor | 1645 ×7, 40 on bank + 3 in mail | vendor 7 (42c) | vendor 7 |
| 7 | sent here, no floor | 279981 ×5 from Amelia | keep 5 — "Sent here by Amelia Bankerson" | keep 5 — "Sent here by Amelia" |
| 8 | exactly at the floor | 16971 ×20, floor 20 | keep 20 — "Keep 20 here" | keep 20 — "Keep 20" |
| **9** | **vendor override + floor** | **1645 ×32, floor 20** | **vendor 32** | **keep 20, vendor 12** |
| **10** | **mail override + floor** | **1710 ×32, floor 20** | **mail 32 → Amelia** | **keep 20, mail 12 → Amelia** |
| **11** | **auction override + floor** | **16971 ×32, floor 20** | **auction 32 → Amelia** | **keep 20, sell 12** |
| **12** | **under the floor** | **279981 ×19, floor 20** | **keep 19 — "Keep 20 here"** | **demand 19 — "Keep 19, short 1"** |
| **13** | **under the floor, keep** | **3928 ×5+5, floor 20** | **keep 10 — "Keep 20 here (you set keep)" ×2** | **demand 10 — "Keep 10, short 10"** |
| **14** | **ledger, no floor** | **1710 ×5 sent here by Amelia** | **keep 5 — "Sent here by Amelia Bankerson"** | **vendor 5** |
| **15** | **floor, automatic vendor** | **8544 ×20+12, floor 20** | **keep 20, mail 12 → Amelia** | **keep 20, vendor 12** |
| **16** | **under the floor, keep (juice)** | **1645 ×5, floor 20** | **keep 5 — "Keep 20 here (you set keep)"** | **demand 5 — "Keep 5, short 15"** |
| 17 | split 20+12 | 279981 ×32, floor 20 | keep 20 / mail 12 (two rows) | keep 20, mail 12 → Amelia |
| 18 | split 12+20 | 279981 ×32, floor 20 | keep 20 / mail 12 (two rows) | keep 20, mail 12 → Amelia |
| 19 | your own case 20+12 | 8544 ×32, floor 20, `keep` | keep 20, mail 12 → Amelia "(you set keep)" | keep 20, mail 12 → Amelia |
| 20 | your own case 12+20 | 8544 ×32, floor 20, `keep` | keep 20, mail 12 → Amelia "(you set keep)" | keep 20, mail 12 → Amelia |

Bold rows are the 8 places where the **decision** changes. Rows 12, 13 and 16
change only the route word (`keep` → `demand`): both sides keep the same units,
but the new row marks the toon as *short* of its floor instead of claiming the
floor is met. The other 12 rows agree in the decision — the 8 classes that
**must** agree (bound, quest, equipment set, bank alt, a `keep` with no floor, a
plain item with no floor and no override, `Sent here by` with no floor, and an
item held exactly at its floor), plus the 2 split rows and the 2 QM-200 rows,
which agree by declaration. They do agree, 8/8 classes and 8/8 cases, on every
run. Only case 2 is word-for-word the same as the old row; the other 11 say the
same thing in a different dialect (see the last section). That is the suite's
`identical=1 wording-only=11` in its TOTALS line.

## What the 8 places mean in game

1. **A route you named no longer switches the floor off (rows 9–11).** You said
   "vendor/sell/mail these" and you also keep 20 of them. 0.29.33 read your
   override as "and sell the lot" (it skipped the floor entirely); the new model
   keeps 20 and sends only the extra 12 down the route you named.
2. **A toon under its floor is told the truth (rows 12, 13, 16).** 0.29.33 said
   "Keep 20 here" to a toon holding 19. The new row says "Keep 19, short 1" and
   marks the row as an *incoming* need instead of pretending the floor was met.
3. **The bank's letter only stops a letter (row 14) — please confirm this one.**
   The QM-100 ledger used to sit above the whole ladder, so anything Amelia
   mailed you was kept even when the ladder said "vendor". The new model says
   the ledger only stops a *mail* going straight back: your Greater Healing
   Potions from Amelia would now be **sold** (5c each) instead of kept. That is
   what `notes/model-v2.md` §4 says the ledger owns, and it is the only change
   here that can lose you items — if you would rather "what Amelia sent, I
   keep", that is a one-line rule change and it needs a card of its own.
4. **The floor's surplus follows the route (row 15).** 0.29.33 always mailed the
   extra home to the bank alt, whatever the item was going to be sold to. The
   new model hands the surplus to the route: 12 spare Mageweave Bandages are
   now **vendored**, not mailed to Amelia. Same numbers, different destination —
   confirm you want the surplus to follow the route rather than always go home.

## Why the other differences are words, not behaviour

The old row and the new answer are not written in the same dialect, so the run
compares the DECISION (route, units moved, units kept, mail destination) and
prints the words for you:

- money vs units: old "Vendor 42c", new "Vendor 7";
- the bind word: old "BoP"/"Soulbound", new "Bound";
- old says "Keep 20 here" (this row), the new answer says "Keep 20" (the item);
- the sender: old "Amelia Bankerson", new "Amelia";
- **QM-200's own annotation**: old rows that met your `keep` and the floor both
  say "… (you set keep)"; the new answer does not. This is the *only* trace left
  of the bug you hit live — QM-200 already landed in this tree, so the two
  deciders now mail the same 12 units. That is the fix being proved, not a
  difference (rows 19–20: decision identical, wording differs);
- the quantity split: on a straddling pair the old pass writes one sentence per
  stack ("Keep 20 here" + "Keep 20, mail 12 to Amelia"), the new answer writes
  the item once. Same numbers, both stack orders (rows 17–18).

## How to re-run it

    bash tools/harness/rules-diff.sh            # writes scratch/rules-diff.txt
    python3 tools/harness/mutate-rules-diff.py  # 6 mutants, all caught

The suite (40 checks) is wired into `runall.sh`, both `countall.sh` lists and
`mutations.sh`; the corpus is `tools/harness/fixtures/qm202-corpus.lua` and every
case declares the class it must fall in, so a class that silently stops differing
fails by name. The `model` classes also pin the numbers they move, not just "some
number other than the old one".

## What this does not prove

It is not an in-game run: the bags, Syndicator's answer and the client's item
cache are fixtures shaped like the shipped reads, and the corpus is your debug
plus the arrangements the card listed — not a whole account. It proves the
decision halves agree or differ where declared; it does not prove the window,
the mail fill or the click paths, which are untouched by this card.
