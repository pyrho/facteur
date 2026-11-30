# QM-035 evidence -- the EllesmereUI skin contract

Tree: working tree on top of 0.24.0 (HEAD). Not deployed, committed, tagged or version-bumped.

## What changed
- `UI/Eui.lua`: ONE skin callback (`OnSkin`) -- stores `ns.Eui.S`, registers
  `S.OnLooksChanged -> Skin:RefreshTheme()` inside a pcall, replays the shell skin, refreshes once.
  Registration is `pcall(EllesmereUI.RegisterSkin, "Quartermaster", OnSkin)` (EUI dedups by name, so
  the old callback was extended, not duplicated).
- `UI/Skin.lua`: the one `FALLBACK` table at the top; reader layer `Skin.Accent / Panel / FontPath /
  TextAlpha` (pcall + type check each, fallback = 0.24.0); `Skin.Derive` rewrites the 22 tokens of
  `Skin.T` IN PLACE; `Skin.Tint / Skin.Text` paint and remember a widget (weak tables);
  `Skin:RefreshTheme()` = Derive + repaint every remembered widget + re-font + hooks, once.
- `Core/Core.lua`: `ns.PaintText / ns.PaintTex / ns.Ink / ns.Shade` -- call-site helpers, so
  `UI/Main.lua` gains no local (upvalue max stays 38).
- Call sites (`Main, Tabs, Vendor, GoldGraph, Settings, DebugMenu, Logic/Debug`) paint through them.
  Verdict washes, quality borders, money gold and black scrims are deliberately NOT theme-bound.
- Accent rule is written at the top of `Skin.lua`: selection, on-states, primary action. Section headers
  take `textSection` (white .41); the title / section / title-rule underlines are `divider` hairlines.

## Deliberate deltas from 0.24.0 (spec item 4, applied with or without EUI)
Tokens that are byte-identical to 0.24.0 without EUI (14): bg panel panelAlt footer divider rowLine hover
selBg catch badge thumb thumbHi accent accentPress. The ramps moved on purpose:
text f4f5f7 -> white 1.00 | textDim c2c5cc -> white .53 | textMuted 91959e -> white .53 |
border ffffff2e -> white .05 | `stripe` white .04 on even rows -> `stripeOdd/Even` black .1/.2 on every row |
new: textSection white .41, borderControl white .30 (chips, bulk/footer buttons, filter box).
Removed: `stripe`, `accentRule`. Tooltip lines flatten alpha through `ns.Shade` so dim stays dimmer.

## Remaining colour literals
- `UI/Skin.lua`: none outside `FALLBACK` (`CARET_APEX = 2.6` is geometry).
- Fallback tables for "UI/Skin.lua absent" (never read in a shipped install, kept so a window still builds):
  `UI/Main.lua` (C), `UI/Tabs.lua` (C), `UI/Vendor.lua` (C), `UI/GoldGraph.lua` (C).
- Not theme colours: money gold `1,.82,.25` (Settings, GoldGraph), black scrims (`SetBackdropColor 0,0,0,.9x`,
  Debug.lua backdrop), item-quality borders, verdict chip colours.
- GoldGraph bars stay accent (the plotted series); say so if the player reads that as a fourth accent use.
- Minimap button: draws Blizzard textures only and caches no colour; its tooltip lines are literals read at
  hover time. Nothing to repaint.

## Gate
`bash tools/harness/countall.sh` TOTAL ok=1852 fail=0 (1778 before + 74 `euitheme`). ux3 re-pinned (22 tokens,
stripes, hairline underlines). `node tools/mcp-lint.js` 0 error / 0 warning. `check.js` 20 ok, highest upvalue
38 (`UI/Main.lua`, same as HEAD). Real Lua 5.1 compile 20 ok / 0 FAIL. `toccheck.sh` OK.
`python3 tools/harness/mutate-qm035.py`: 12 of 12 mutants CAUGHT by a named FAIL.

## In-game acceptance (the player's)
`/reload`, open `/qm`. With EllesmereUI's skin on: the tab bar, Fill outline and mute-chip boxes wear the EUI
accent; change the accent in EUI's options with `/qm` open -- they change colour with no reload.
