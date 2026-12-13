# QM-235 — Facteur drawn in the player's real face

The player runs **EllesmereUI with Expressway as his global font**, and Facteur's
skin takes its face from that suite (`UI/Skin.lua`: `S.GetFont()`, then
`EllesmereUI.GetFontPath` / `EllesmereUI.EXPRESSWAY`). Before this card the
emulated client had no EllesmereUI, so every render — and every text-width pin —
measured **FRIZQT**, a face his client never draws.

Regenerate everything here with:

```sh
bash tools/media/render-qm235.sh
```

That stages the test-corpus stub (`tools/wowlua/stub/EllesmereUI`, never in
`src/`) plus his real `Expressway.TTF` and writes 16 PNGs:

| set | face | what it is |
|---|---|---|
| `qm235-expressway-*.png` | Expressway | what his client draws |
| `qm235-frizqt-*.png` | FRIZQT | what the harness measured before this card |

`064` is his own UI scale (0.64, set through the `uiScale` CVar inside the tests;
the world profile only accepts slider values, 0.65+), `100` is UI scale 1.0.
`ORDERS / STOCK / ITEMS / SETTINGS` are the four pages.

## What to look at

Compare `qm235-expressway-064-orders.png` with `qm235-frizqt-064-orders.png`:

- the faces are visibly different — Expressway is the flat-terminal geometric
  sans, FRIZQT is the wider book face;
- the columns move with the face: in the FRIZQT render the **NEED** header is
  clipped (`NE…`), and the Expressway render (his real client) draws the same
  header whole. Item names clear the HAVE column in both (the widest row,
  `Heavy Silk Bandage`, ends well left of `HAVE (Coppegate)`), so the header is
  the whole visible defect here — but it is the right class: whether a label
  fits depends on the face, and FRIZQT was never his.

Measured on 2026-12-13 (wowlua 0.13.17) on the drawn row, at the row's own size
12.3077 px: **`Heavy Silk Bandage` is 111.5898 px in Expressway and 122.2564 px
in FRIZQT** — 10.6667 px, 8.7 % narrower in his face. A path in the same addon
folder that holds no file answers FRIZQT's width (122.2564), so the number comes
from the staged TTF, not from the name. The pins in
`tools/wowlua/tests/qm235.test.wowlua` hold both the path (`GetFont()`) and that
width difference, and go red when the stub is removed (`STUB_ELLESMERE=0`).

## The checkerboard squares

The magenta/black squares where a solid fill should be (the state dot, chips,
edit boxes, buttons) are the emulator's **missing-texture** placeholder for
`Interface\Buttons\WHITE8X8`: this machine has no client texture data (QM-224
closed not-needed). The dot is therefore drawn as a checker at the dot's own
7-device-px slot — its SIZE and POSITION are what the render proves here; its
amber ink is proven by the harness pin in `tools/harness/orders.lua`
(`[26] pin 5 (QM-235)`), not by this PNG.

A golden blessed from these PNGs is not a golden: pixel truth stays on the game
PC (QM-221).
