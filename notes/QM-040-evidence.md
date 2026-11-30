# QM-040 evidence — gold chart: y-axis toggle, start at 0 or at the minimum

Card: `t_d7247e12` (file spec `kanban/cards/QM-040.md`). Tree only: **no deploy, no commit, no tag, no
version bump** (`## Version` and `ns.version` stay `0.24.0`).

## 1. What ships

`UI/GoldGraph.lua`:

- **`GoldGraph.Scale(lo, hi, mode)`** — the one y-scale. `"min"` floors at `lo * 0.98` and ceils at
  `hi * 1.02`; `"zero"` floors at `0` and keeps the same ceiling. A series with no span (every value
  equal, or every purse zero) would divide by zero, so the ceiling always ends at least
  `GoldGraph.FLAT_PAD` (10,000 copper = 1g) above its floor — **in both modes** — and that is the only
  guard: `Heights` divides without a second one, so losing the pad is caught, not hidden.
- **`GoldGraph.Heights(bars, plotH, minH, mode)`** — every height is the bar's distance from that one
  floor, as a fraction of the one span, plus `minH` (the visible sliver a value sitting exactly on the
  floor still gets). Returns `heights, lo, hi, floor, ceiling, mode`. One floor/ceiling pair drives
  every bar **and** every stacked segment (QM-039's segments split the bar height, so there is no second
  scale — `[12] ...every segment still stacks to the bar's own height`).
- **`GoldGraph.Axis()` / `GoldGraph.SetAxis(mode)`** — the saved mode lives in
  `ns.db.goldGraph.axis = "min" | "zero"`. Only an exact `"zero"` selects zero-based; a missing key, an
  older save or a typo is `"min"` (today's look for existing users, no migration needed).
  `SetAxis` writes the key and calls `Draw()` **only when the page is shown** — the same one-path rule
  `SetRange` uses (Tabs.Select draws on reveal), so the page is not rebuilt, no second chart is created
  and the selected range is untouched.
- **The header control**: two 38×18 chips left of the range group, `MIN` then `0`, same `MakeChip`
  builder as `7d / 30d / all`, idle outline `C.borderControl` (white .30, the skin's control border
  token) with `.53` text, active the accent outline (`Skin.ChipActive`) with white text. No accent
  fill: it is a view switch, never the primary action. Anchors (TOPRIGHT x): `MIN -188`, `0 -146`,
  range group starts at `7d -94` (10px gap).
- **Labels**: the top label is the ceiling, the bottom label is the **base** — a literal `0` when the
  floor is 0, otherwise the padded floor in gold. On the fixture that is `1,316g / 980g` in min mode and
  `1,316g / 0` in zero mode. The chart has exactly one gridline (the plot baseline) and the bars' bottoms
  sit on it by construction, so the baseline **is** the floor in both modes.
- No `OnUpdate` anywhere (unchanged). The gold page has no scroll frame, so there is no scroll position
  to preserve; the page table and the frame count are pinned instead.

`tools/harness/goldgraph.lua`: re-pinned `[3]` and `[4]` to the scale rule (the old checks pinned
"lowest bar = 2px, tallest = plot height, labels = bare min/max"), and two new blocks:

- `[11]` the scale maths: min floor/ceiling, zero floor, missing and unknown modes, flat series, all-zero
  series, `Heights` monotonicity and the zero-mode lift.
- `[12]` the switch through the player path: build in MIN with no save key, the two chips exist, are
  38×18 and sit left of `7d` in `MIN | 0` order, the accent marks the mode in force, the bottom label
  states the base, pressing `0` writes the key + redraws **once** (same page table, no new frame, range
  `7d`, 30 bars kept), the floor becomes 0, the minimum bar stops being a sliver, pressing `MIN`
  restores `min*0.98`, a saved `"zero"` is read **on build**, an unknown saved value builds in MIN, and
  flat / all-zero series draw in both modes.

`tools/harness/mutate-qm040.py`: 6 mutants, one per promise.

## 2. The numbers (30-row fixture: min 10,005,600c = 1,000.56g, max 12,905,600c = 1,290.56g, plot 283px)

| | floor | ceiling | bottom label | top label | min bar | max bar |
|---|---|---|---|---|---|---|
| `min` (default) | 9,805,488 (min × 0.98) | 13,163,712 (max × 1.02) | `980g` | `1,316g` | 18.74 px | 261.40 px |
| `zero` | 0 | 13,163,712 | `0` | `1,316g` | 215.60 px | 277.46 px |

The switch therefore changes the plot, not the data: the same 30 bars, the same range, the same page.

## 3. Gate (tree at 17:47, after the sibling cards QM-037/038/041 stopped writing)

    bash tools/harness/countall.sh  ->  TOTAL ok=2012 fail=0
      (goldgraph 158/0, tabs 91/0, euitheme 87/0, ux1 167/0, ux2 148/0, ux3 68/0,
       autocomplete 119/0, debug 104/0, mailmoney 63/0, ... 26 suites + harness)
    node check.js <src>            ->  20 ok, 0 failed; highest upvalue count 38 (UI/Main.lua)
                                       UI/GoldGraph.lua 25/60 upvalues, 43/200 locals
    bash tools/harness/compile51.sh <src> -> compiled ok=20 FAIL=0   (real Lua 5.1 via lupa)
    bash tools/harness/toccheck.sh <src>  -> OK: 20 files listed, every one on disk, every .lua listed
    node tools/mcp-lint.js         ->  0 error(s), 0 warning(s), 5 note(s) (all in UI/Vendor.lua)
    python3 tools/harness/mutate-qm040.py -> 6 of 6 CAUGHT (baseline 158 PASS / 0 FAIL)
    python3 tools/harness/mutate-qm039.py -> 5 of 5 CAUGHT (the QM-039 promises still hold after the
                                            height mapping moved to the scale)

Suites were run from `tools/harness` with `NODE_PATH` pointing at the fengari `node_modules` in
`scratch/luacheck`, i.e. the repo's own suite files, not the scratch copies that drift.

## 4. Mutants (all six must be CAUGHT, and were)

    i   zero-still-floors-at-min        -> [11] 'zero' floors the same series at 0
    ii  setting-not-persisted           -> [12] pressing 0 writes ns.db.goldGraph.axis
    iii flat-series-no-span-guard       -> [11] an all-zero series still gets a positive span
    iv  click-does-not-redraw           -> [12] ...redraws in place
    v   base-label-names-the-minimum    -> [12] ...the bottom label states the base: 0
    vi  heights-ignore-the-axis          -> [12] zero mode draws the minimum bar off the floor

## 5. Sibling churn seen while gating (not this card's code)

- `UI/Settings.lua` and `UI/Main.lua` were being rewritten by the live QM-037 card between 17:31 and
  17:37. A gate run at 17:36 caught `UI/Settings.lua` mid-write (a `.hermes-tmp.*` file sat beside it):
  `Settings:Open()` returned false, so `goldgraph [4]`, `tabs [1..5]` and `euitheme [7]` went red for a
  fixture reason. The same suites read 158/0, 83/1 and 87/0 once that write landed; the one remaining
  `tabs [5]` failure named the settings page's gold readout, which is QM-037/QM-038's hunk.
- Proof my file is not the cause: the whole suite tree was run against a scratch copy of `src` with
  `UI/GoldGraph.lua` swapped for `git show HEAD:...` (the 0.24.0 file, no QM-039, no QM-040) — the same
  checks failed for the same reason, with 2 fewer buttons found (my two chips are exactly the delta:
  29→31 own, 25→27 named).
- The final gate in §3 was taken after QM-037, QM-038 and QM-041 had all finished and `src/` had been
  quiet for 4 minutes: 2012/0.

## 6. Not validated in game

The player's own look: that `MIN | 0` reads as a quiet view switch next to the range chips at 618px
wide, and that the zero-based chart is the one he asked for. Structure, numbers and the click/redraw/
persist path are pinned by the suite.
