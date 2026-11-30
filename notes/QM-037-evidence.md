# QM-037 — ITEMS tab loses Settings + Copy debug; Fill becomes the primary action

Card: `kanban/cards/QM-037.md` · DB `t_46d5bf5f` · parent QM-036 · version untouched (0.24.0)

Nothing was deployed, committed, tagged or bumped. The tree carries the change; the PM ships it.

## What changed

| File | Hunk |
|---|---|
| `UI/Main.lua` | `Main.BuildFooter` rebuilt: the Settings button and the Copy-debug button are **deleted** (locals, handlers and anchors gone, not hidden). It now builds **FILL (CTA)** → **REFRESH (ghost)** → **`QuartermasterFooterNote`** (mail summary, right aligned). New `MakeAction`/`ActionStep` paint the CTA. `PaintMailButton` owns the CTA's state (label, enabled, accent/disabled surfaces, ink, count) and the note's text; `ShortName` is gone with the only button label that used it. `Render` publishes `layout.footNote` and `layout.mailEnabled` beside `layout.mailButton`. |
| `UI/Skin.lua` | token `onAccent` (23rd): **derived** in `Skin.Derive` as `accent * 0.086` at alpha 1 — `#04120e` over the `0cd29d` accent — so the ink moves with a live accent and can never go light-on-light. `Skin.ACTION` carries the numbers (`fill .75 / hover .90 / press .65 / off .11 / offInk .41 / ghostInk .70 / size 10.5 / spacing .63`). `Skin.FontFlags` + `Skin.ActionFont` apply the theme face at 10.5px (and EUI's own outline flag). The accent-rule comment now says job 3 is a FILL. |
| `UI/Settings.lua` | comment only: this is now the **one** Copy debug (payload unchanged: `ns.Debug.Run()`, the same dump `/qm debug` prints and the Diagnostics popup lists). |
| `tools/harness/harness.lua` | stub gains `FontString:SetSpacing` (recorded as `__spacing`). |
| `tools/harness/ux1.lua` | instrument records a fontstring's `SetTextColor` (`__tc`) and `SetPoint`/`ClearAllPoints` (`__pts`); block [7] rebuilt around the new footer; block [5]/[10] re-pinned. |
| `tools/harness/{tabs,qm014,qm016,qm021,qm029,splitstack,ux3,euitheme,font}.lua` | re-pinned to the new footer rules (list below). |
| `tools/harness/mutate-qm037.py` | new: 13 mutants, 13/13 CAUGHT. |

## Client facts (checked, not remembered)

* `FontString:SetSpacing(spacing)` **exists** on 16001 — `SimpleFontStringAPI`, unit = **pixels**
  (`wow_api_search flavor=forever`; `wow_api_diff` documented on every flavor). So `letter-spacing: .06em`
  of a 10.5px label is `0.63`, not `0.06`.
* `Button:SetEnabled` / `IsEnabled` exist on 16001 (`SimpleButtonAPI`), and the stub's `Click` already
  refuses a disabled button the way the client does.
* **16001 has no font-weight API.** "600" is carried by (a) the uppercase + letterspacing + the accent
  fill behind the text, and (b) EUI's own outline flag (`S.GetFont()` → `fontPath, outlineFlag`), which
  `Skin.ActionFont` applies. EUI ships one face per module (`EllesmereUI_Fonts.lua:410`,
  `media/fonts/EUI Highway.ttf`), so there is no bold variant to pick.
* No new colour literal: the fill is the `accent` token at the `Skin.ACTION` alphas, the ink is the
  `onAccent` token, the ghost is `panelAlt` + `borderControl` + white at `.70`. `euitheme` [6] (no hex /
  no `0.x,0.y` literal outside the fallback table, accent hue written exactly twice) still passes.

## Behaviour

* `FILL · <n>` while a pile exists (count = stacks Fill will attach, the number the old label carried in
  parentheses); `FILL MAIL`, disabled, when nothing is due. The recipient moved to the footer note
  (`to Brigid · 2 items`), which is what the CTA no longer has room for.
* Hover `.90`, press `.65`, release `.75`; the button is 32px against the ghost's 26px and is the only
  accent surface in the footer.
* Disabled: `SetEnabled(false)`, white `.11` surface, white `.41` ink, **no accent at all**. `/qm mail`
  still refuses in words (`Nothing to mail right now.`) for the macro path.
* The note is chained `LEFT ← (ghost RIGHT +12)` and `RIGHT → footer RIGHT -16`, and the CTA's width is
  fixed at 132, so a 3-digit count cannot push the summary.
* `Refresh` is a redraw of the same `Refresh()` path (`/qm rescan` unchanged); QM-014 removed the old
  *Rescan* button, and this one is the ghost the card asks for.

## Gate (run from the repo, `tools/harness/`)

```
node check.js <src>     20 ok, 0 failed; highest upvalue count 38 (UI/Main.lua, unchanged
                        from QM-036); locals 157/200 (was 158 — ShortName deleted)
bash compile51.sh <src> compiled ok=20 FAIL=0        (real Lua 5.1 via lupa)
bash toccheck.sh <src>  OK 20 files listed, every one on disk, every .lua listed
node tools/mcp-lint.js  0 error / 0 warning (notes unchanged; Main.lua 16 pre-existing notes)
bash tools/harness/countall.sh <src> <prefix>   TOTAL ok=1964 fail=3
```

Per suite (all 0 FAIL except the last): autocomplete 117, debug 104, mailmoney 63, ux1 167, ux2 148,
ux3 70, splitstack 48, syndicator 41, qm014 28, qm016 61, qm017 35, qm018 58, qm019 109, qm020a 83,
qm020b 69, ux4 125, api16001 26, qm021 63, qm022 80, qm029 53, prices 38, tabs 84, font 29,
euitheme 87, harness 59. **goldgraph 119 ok / 3 fail.**

**The 3 goldgraph failures are not this card.** They are QM-039's live hunks in `UI/GoldGraph.lua`
(stacked bars): `[3] the lowest bar is the minimum height and the tallest fills the plot`,
`[4] the tallest drawn bar is the plot height`, `[4] the axis labels carry max and min in gold`. Those
checks call `GG.Heights(bars, 100, 2)` / read `ns.GoldGraph.PLOT_H` / walk the drawn bars
(`tools/harness/goldgraph.lua:400-505`) — no window footer, no skin token. `GoldGraph.lua` was written
at 17:18:54 while this card was running, and goldgraph's failure set changed between two runs of the same
tree (7 FAIL in [1]/[4] → 3 FAIL in [3]/[4]). `Data/Prices.lua` and `Logic/Gold.lua` are also live from
QM-041; its `prices` suite is green (38/0).

## Mutants — `python3 tools/harness/mutate-qm037.py` → 13 of 13 CAUGHT

`i` fill flat (dark, like the ghost) · `ii` Settings button back on ITEMS · `iii` Copy debug back on ITEMS
· `iv` ink painted white · `v` disabled keeps the accent · `vi` disabled never disabled · `vii` hover step
dropped · `viii` CTA as tall as the ghost · `ix` note anchored to the CTA · `x` no letterspacing ·
`xi` count off the button · `xii` ghost wears the accent · `xiii` `onAccent` becomes white.

Two notes on the sweep, because a survivor must say WHY:

* The first draft mutated the CTA's **creation** (`Solid(... C.accent ...)`, `ns.PaintText(b.label, ...)`,
  `MakeAction`'s `OnEnter`) and those three SURVIVED **legitimately**: `PaintMailButton` repaints the fill,
  the ink and the hover step on every `Render`, and the live Fill button's own `OnEnter` replaces
  `MakeAction`'s. They are equivalent mutants of a creation default, so the sweep now mutates the painter
  and the live handler — the lines a regression would actually go through.
* `xii` first targeted `AddBorder(b, C.borderControl, px)`, which appears **twice** in `Main.lua` (the bulk
  bar's `MakeBulk` at 2819 and the footer's `Make` at 2939); `str.replace(...,1)` hit the bulk bar, which is
  hidden in the fixture, and the mutant "survived". The anchor now carries the footer's
  `CreateFrame("Button", nil, footer)` line, and the mutant is caught (`accents=5`).

## Re-pins (each one is a rule that moved, not a test massaged)

| Suite | Old pin | New pin |
|---|---|---|
| `ux1` [5] | `mailButton == "Fill mail"` | `FILL MAIL` **and** `mailEnabled == false` |
| `ux1` [7] | "Fill mail, Settings, Copy debug" in the footer + their handlers | two controls (CTA, ghost), no Settings/Copy debug anywhere the ITEMS tab builds, accent fill/ink/type/spacing/height/hover/press/disabled, note chaining, 3-digit count |
| `ux1` [10] | `"Fill mail: Coppergate (4)"` | `FILL · 4` + note `to Coppergate · 4 items` |
| `tabs` [4] | the footer Settings button lands on SETTINGS | the footer carries **no** Settings button; the tab bar is the door (positive control: the tab click) |
| `qm014` [6] | control text "Fill mail" | control text "FILL" (the CTA) |
| `qm016` [2b]/[2c] | `"Fill mail: Coppergate (1)"` | `FILL · 1` |
| `qm021` [2] | label contains `Fill mail: Nocturne` | label `FILL · n` + note `to Nocturne` |
| `qm029` [1]/[3]/[4] | `Fill mail: Amelia (1)` / `Fill mail` | `FILL · 1` + note, and `FILL MAIL` **with `IsEnabled() == false`** |
| `splitstack` [1] | `Fill mail: Coppergate (1)` | `FILL · 1` + note |
| `ux3` [1] | 22 tokens | 23 tokens; new check that `onAccent` is near-black **and** `0.086 × accent` |
| `euitheme` [1]/[3] | "the Fill's outline is the accent" (4 edge textures) | "the Fill **is** the accent" (bg at `ACT.fill`) + its ink, and it follows a live accent change; the euitheme world now plants one mail pile so the CTA is in its LIVE state (a disabled CTA answers white `.11`) |
| `font` [1] | every string at its template size | every string at its template size **except** the CTA label, with the exemption pinned to `Skin.ACTION.size` and a positive control that exactly one string answers it |

## Unvalidated

* In-game acceptance is the player's: `FILL · n` reads as the only action, `Settings`/`Copy debug` gone
  from ITEMS, Copy debug still dumps from SETTINGS, and the footer note survives a 3-digit count on his
  own bag.
