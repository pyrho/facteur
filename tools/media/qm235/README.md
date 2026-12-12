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
  clipped (`NE…`) and the item names run into the HAVE column, while the
  Expressway render (his real client) shows the same labels whole. That is the
  defect class this card exists to close: a label that "fits" in FRIZQT does not
  fit on his screen, and one that clips in FRIZQT may be fine for him.

Measured on 2026-12-13 (wowlua 0.13.17), the label `Heavy Silk Bandage` at 12 UI
px: **110 px in Expressway, 123 px in FRIZQT**. The pins in
`tools/wowlua/tests/qm235.test.wowlua` hold both the path (`GetFont()`) and the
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
