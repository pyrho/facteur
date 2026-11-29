# QM-017 evidence — Hairline chevron caret, spaced list, grouped stacks

Shipped as **0.18.0** (tree = install, `diff -rq -x '*.bak*'` = 0 differ / 0 missing).

Card: UI round 2 — the caret Polestar uses, margins, group stacks of the same item.
Display-only: no verdict, mail, scan or Fill behaviour changed.

## 1. The caret — Hairline's open chevron

Reference read on this install: `Polestar_Skins/Skins/Hairline/Hairline.lua`
(v0.4.3.1, GPL) registers `arrow = "halo"` (line 185) with `media.dart` /
`media.dartEdge` (line 76, `Media/dart.tga`, `Media/dart-edge.tga` 128×128).
Decoding those two files (stdlib TGA reader, see the `dart*_big.png` snapshots):

* `dart.tga` = an **open chevron** (two straight hairlines meeting at a sharp
  apex) **with a second, smaller chevron nested inside it** — the "dart tip".
* `dart-edge.tga` = the same dart as a single closed outline (rounded apex).

The **form** is copied, not the file. Downsampling the real 128px glyph to a
12px caret (box-filtered at 10 and 12px, `dart_12.png` / `dart-edge_12.png`)
turns the nested stroke into grey mush — at caret size the art cannot carry its
own detail. So `UI/Skin.lua` `Skin.Caret(parent, col)` draws the form from
Blizzard's `WHITE8X8` and the skin's own tokens:

* two 7-unit hairlines, one at +45° and one at −45° (`SetRotation`), 1px thick;
* the dart: a 2×2 square turned 45° sitting 2.2 units inside the apex;
* all three in `Skin.T.textDim` — no new palette entry (`Skin.tokenCount` stays 20).

Closed points right (`>`), open points down (`v`), the old reading. Both poses
are the **same pair of bars**: only their centres move round the apex, so the
glyph comes out right whichever sign the client gives a positive angle (no
guess about rotation handedness). Open arm 1 sits at (+2.47, −0.13) of the box
centre, folded at (+0.13, −2.47) — exactly the 90° turn.

Rendered simulation of both poses (12px, 24× zoom) is in
`caret_open.png` / `caret_closed.png`: "v" with the dart inside, ">" turned.

Header wiring: `Main.HeaderAt` builds `h.caret = ns.Skin.Caret(h)`; the old
FontString is kept as the fallback if `UI/Skin.lua` is ever absent.
`PaintHeader` calls `h.caret:SetOpen(not collapsed[key])`.

API check (forever, `wow_api_search`): `SetRotation(radians,
normalizedRotationPoint?)` exists on **SimpleTextureBaseAPI** (and
SimpleFontStringAPI). The strict harness stub now allows and records it
(`__rot`), with that citation in `tools/harness/harness.lua`.

## 2. Margins (padding + gaps only, no layout rewrite)

`UI/Main.lua`, constants and the two anchor sites:

| what | before | now |
|---|---|---|
| title band | 38 | 38 (unchanged) |
| summary bar | 22 (text at +5) | 26 (text at +7) |
| filter row | 28 | 32 |
| list top (`LIST_TOP`) | 38+22+28+2 = 90 | 38+26+32+4 = 100 |
| row height | 28 | 30 (name line + its subtext) |
| gap between rows | 0 | 2 |
| header → first row | 0 | 4 |
| section → next header | 0 | 8 |
| section header | 26 | 28 |
| bulk bar | 30 | 34 |
| list bottom inset | footer+22 | footer+26 |
| footer hint | footer+7 | footer+9 |
| row icon inset / chip inset | 7 / 8 px | 8 / 10 px |
| header caret → chip → label | 10 / 28 / 10 | 16 (box) / 30 / 12 |

The header's own accent rule no longer touches the first row, and one section's
ground no longer touches the next header — both were the "stacked touching
borders" the user saw.

## 3. Group stacks of the same item

`Main.GroupRows(rows)` runs inside `Analyze`: one display row per
**itemID + verdict + destination**, `group.stacks` (how many bag stacks) and
`group.total` (summed `entry.count`). The row keeps the first stack's `entry`,
so its icon, link, name and quality are that item's, once:

* name suffix `x<total>` (`x24` for 4 stacks of 6);
* subtext `"<total> total in <K> stacks"` when K > 1, appended after any
  QM-012 stock hint / QM-016 DE hint (`hint` line, same budget: the scan hint
  is still truncated at 46 and stays first).

What did **not** change, by design:

* `Judge` still emits one row per stack (`Judge.last`, `/qm debug rows`).
* `Fill mail` re-scans and mails stack by stack through the existing
  `Judge:FirstDeliveryFrom` + `Mail:Fill` path — aggregation is render-side.
* `Analyze`'s coin total still sums **every stack** (`PileValue(all)` runs on
  the ungrouped rows): 4 stacks of 6 at 5g still read `~114g 0s`, not the
  `~28g 50s` a grouped sum would show. Mutation #8 proves the suite sees this.
* Selection, chip clicks and drags stay keyed by itemID, so one group = one
  override, exactly what the chips already did.
* Section badges, the summary line and the debug `sections:` line now count
  **rows drawn** (groups), so badge, header and summary cannot disagree. The
  row itself reports the stack count, so both numbers are on screen.

## 4. Evidence

Harness: `C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck`
(`qm017.lua` re-run there: 35 PASS). Repo harness `bash tools/harness/runall.sh`:

```
== check.js (parse as Lua 5.1 + upvalue/locals counter) ==
16 ok, 0 failed; highest upvalue count in any function: 37 (UI/Main.lua; limit 60, target 40)
== lua51compile.py (REAL Lua 5.1 compiler via lupa) ==
compiled ok=16 FAIL=0
autocomplete 112/0 · debug 101/0 · mailmoney 63/0 · ux1 153/0 · ux2 148/0 · ux3 67/0
splitstack 48/0 · syndicator 38/0 · qm014 27/0 · qm016 48/0 · qm017 35/0 · harness 50/0
```

New suite `tools/harness/qm017.lua` (35 checks) — the card's case is section 1:
**4 Linen stacks of 6, split across bag 0 and bag 1 → one row reading
`x24` / `24 total in 4 stacks`**, while `#Judge.last.rows == 5` (display only),
the section badge reads 2 and the summary reads `2 items · mail 2 (Coppergate 2)`.
It also pins: the coin per stack (`~114g 0s`), the caret (two ±45° arms, 1px,
dart at 45°, open/folded/unfold anchors), the margin grid (28 / 4 / 30 / 2 / 8 /
`LIST_TOP` 100), muted groups, and single stacks unchanged.

Mutation sweep `bash tools/harness/mutate-qm017.sh` — **8/8 CAUGHT** (each copy
parsed, `check.js` runs first):

```
group: CAUGHT (9 FAIL)      total: CAUGHT (4)      subtext: CAUGHT (2)
caret: CAUGHT (1)           angle: CAUGHT (1)      sectiongap: CAUGHT (2)
rowgap: CAUGHT (2)          value: CAUGHT (1)
```

Re-pinned on purpose (my diff turned them red, the QM-016 fixtures are still
one-row-per-stack worlds): `ux1` 8→7 rows and the auction count 2→1, `ux2`
8→7 / 7→6 rows and row index 8→7, `ux3` 6→5 rows, `syndicator` accepts the
group subtext after its stock hint, plus the bulk bar 30→34 and hint +7→+9
anchors. Every re-pin is marked with a QM-017 comment at the check.

## 5. In-game acceptance (user runs it)

1. `/reload`, `/qm`. The two Linen stacks (or any 4 stacks of one item) are
   **one row**: `Linen Cloth x24` with `24 total in 4 stacks` under the name.
2. Click a section header's chevron: it **turns** (down → right) as the section
   folds and back when it unfolds; it is two hairlines with a small tip, not a
   `v` glyph.
3. Rows have air between them, each header has a gap under its rule, and
   sections are separated — nothing touches.
4. `Fill mail` still fills stack by stack for the same toon (aggregation is
   display only): paste back the chat line and `/qm debug`.

Not provable from disk: how the two hairlines actually look at his UI scale
(PixelUtil is 1 here) — if the chevron reads too small at 4K, the knobs are
`CARET_ARM` / `CARET_APEX` / `CARET_DART` at the top of `Skin.Caret`.
