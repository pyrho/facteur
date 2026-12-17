# QM-252 evidence — the 16 "surviving" fast-tier mutants

Base: main `aeadffc` (0.29.49), 2026-12-17. Harness-only: no `src/`, no version bump, no tag.
Every run below reads a frozen export (`git archive HEAD src/Facteur` + this card's `tools/harness`),
through `QM_SRC` / `QM_HARNESS`; the live tree was never the tree under test.

## 1. What the QA record actually said

`scratch/qa-030345.md` + `.mut.log` (03:03:45, `--fast v0.29.23`) reported
`caught=606 survived=16 invalid=0`, and each survivor printed `PASS lines / 0 FAIL`.

The tell is in those numbers: ctafit was recorded at **928-937 PASS**, and *the same count* for
three different mutations (`qm070 B`, `qm070 E`, `qm071 B`, `qm071 E` = 928; `qm061 M10/M11` = 929).
A mutation does not delete 250 checks; a run that stops early does. The complete suite prints
`1197 passed, 0 failure(s)` (1196 before this card added one check).

`run.js` prints no end-of-run summary. The suites do: `ctafit.lua` / `ahpanel.lua` end with
`N passed, M failure(s)`, `orders.lua` with `orders: N passed, M failed`. None of the seven mutant
runners read that line, so **a suite killed mid-file left PASS lines, no FAIL — and scored SURVIVED.**
(The same window's journal shows two earlier `qa-release` scopes OOM-killed at 03:01:30 and 03:02:47;
the report is the third, serial attempt. That explains how a run gets truncated; it is not needed to
explain why a truncated run read as a pass.)

## 2. What changed (harness only)

Seven runners — `mutate-qm070/071/061/213/233/238/241.py` — now, in order:

1. run the **unmutated** suite first and refuse to score unless it reached its own end line with
   `0 FAIL` (prints `BASELINE IS NOT GREEN` + a `baseline:` line, which `mutations.sh` already
   handles as a refusal);
2. score a mutant run **only** when that end line is present. No end line ⇒ `INVALID`, checked
   *before* the FAIL branch, so a crash that printed a few FAILs first cannot read as CAUGHT either.

`ctafit.lua` gained one runtime check for QM-061's rule —
`[rule] Skin.Font's size fallback is a WHOLE physical pixel (never a .5 literal)` — because `M14`
was previously killed by the static source scan alone: the check drives the fallback with a string
whose `GetFont` answers no size and reads the number that reaches `SetFont`.

## 3. Guard proof (a truncated run is INVALID, not SURVIVED)

Three copies of the harness whose suite aborts immediately after its own `run(files)` header for
exactly ONE mutant (the trigger is that mutant's own source text):

| script | trigger | baseline | the truncated mutant |
|---|---|---|---|
| `mutate-qm070.py` (ctafit) | `__painted` in `UI/Main.lua` (E) | `1197 PASS / 0 FAIL` | `INVALID E ... (0 PASS, 0 FAIL)` + quoted `RUN error: ... simulated truncation` → `caught=5 survived=0 invalid=1 of 6` |
| `mutate-qm213.py` (ahpanel) | `if n < 0 then` in `UI/Auction.lua` (M2) | `623 PASS / 0 FAIL` | `INVALID M2 ...` → `caught=1 survived=0 invalid=1 of 2` |
| `mutate-qm233.py` (orders) | `local idx = 1` in `UI/Orders.lua` (MB) | `527 PASS / 0 FAIL` | `INVALID MB ...` → `caught=1 survived=0 invalid=1 of 2` |

Before this card all three of those read `SURVIVED`.

## 4. The seven scripts, on the frozen export

`bash tools/harness/mutations.sh mutate-qm070.py … mutate-qm241.py`
(8-way, 1031s):

```
ok    mutate-qm070.py   caught=6  survived=0 invalid=0 of 6
ok    mutate-qm071.py   caught=5  survived=0 invalid=0 of 5
ok    mutate-qm061.py   caught=13 survived=0 invalid=0 of 13
ok    mutate-qm213.py   caught=2  survived=0 invalid=0 of 2
ok    mutate-qm233.py   caught=2  survived=0 invalid=0 of 2
ok    mutate-qm238.py   caught=2  survived=0 invalid=0 of 2
ok    mutate-qm241.py   caught=2  survived=0 invalid=0 of 2
mutations: 7 scripts (SUBSET of 129: not the release gate), caught=32, survived=0, invalid=0
```

Per-suites baselines inside that run: ctafit `1197 PASS / 0 FAIL`, ahpanel `623 / 0`, orders `527 / 0`.

### The 16 survivors, one by one

| mutant | rule it breaks | name of the failing check |
|---|---|---|
| qm070 B | accent border on the REFRESH ghost | `[band *] the REFRESH border is C.borderControl -- four edges, one colour` (`n=4 col=1,0,0 @0.90`) |
| qm070 E | border painted once, never repainted | `[band *] hover takes the BORDER to ACT.hover (.90)` (`0.75`) |
| qm071 A | the filled accent rectangle restored | `[band *] there is no Solid behind the CTA in the accent (the removed fill)` |
| qm071 B | accent border on the ghost | as qm070 B |
| qm071 E | painted once | as qm070 E |
| qm061 M10 | re-size bypasses `Skin.Font` | `[routing 0.5] Skin.TextPx re-sizes THROUGH Skin.Font :: 0` |
| qm061 M11 | box rule loses the outline `+2` | `[rule 0.5] Skin.TextBox(an outlined string, 8) is ceil(PhysPx(8)) + PhysPx(2) = 20.0 :: 16` |
| qm061 M14 | a `.5` size literal | `[rule] Skin.Font's size fallback is a WHOLE physical pixel (never a .5 literal) :: 12.5` (new) **and** `[scan] no font size literal in src/ is a half pixel` |
| qm061 M15 | `Skin.Outlined` always false | `[rule 0.5] Skin.TextBox(an outlined string, 8) … :: 16` |
| qm213 M1 | pile caption never shown | `[17] (a) two captions…`, `[17] (c)`, `[17] (f)` |
| qm213 M2 | caption drawn on an empty pile | `[17] (b)`, `[17] (d) an empty panel draws no caption`, `[17] (e) … (never 0 items)` |
| qm233 MB | every dot paints ink index 1 | `[26] pin 4: the three drawn dots wear their inks … :: Camp Tent dot=missing ink=neutral` |
| qm238 MA | every dot paints the quiet ink | `[27] pin 1 @0.64 the three dots wear AMBER/CYAN/BLUE … :: Copper Ore dot 1.000/1.000/1.000, want 0.910/0.694/0.208` |
| qm238 MB | the name wears the state ink | `[27] pin 1 @0.64 … :: Copper Ore name 0.910/0.694/0.208, want primary 1.000/1.000/1.000` |
| qm241 MA | `quote <= cap` | `[18] (c) quote == cap is NOT listed -- strictly below, never equal` |
| qm241 MB | the five-row cut removed | `[18] (e) six qualifying orders -> five rows :: rows=6` |

No mutant was retired and no assertion was weakened: all 16 keep their intent, and every one is
killed by the check the script was written against.

## 5. Static gates (worktree `src/Facteur`)

```
node tools/harness/check.js <abs src>          36 ok, 0 failed; highest upvalue 40 (UI/Auction.lua)
bash tools/harness/compile51.sh <abs src>      compiled ok=36 FAIL=0
bash tools/harness/toccheck.sh <abs src>       OK toc: Facteur.toc, version pair 0.29.49, 36 files
```

No whole-tree `countall.sh` and no full sweep were run (the card forbids both).

## 6. Open item for the PM (not in this card's files)

The other ~122 mutation scripts share the hole this card closed in seven of them: none of them reads
its suite's end line, so any suite killed mid-file still reads SURVIVED there. A per-script fix is the
same 12 lines; a central one needs each suite's end-line format, which only the script knows.
