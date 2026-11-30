# QM-032 evidence — one window, three tabs (ITEMS / SETTINGS / GOLD)

Card: `kanban/cards/QM-032.md` · DB task `t_f9bd8d00` · tree only: **not deployed, not committed, not
tagged, no version bump** (`Quartermaster.toc` / `ns.version` stay at what HEAD carries, 0.22.0; the toc
gains one line, `UI\Tabs.lua`).

## What changed

| File | Change |
|---|---|
| `UI/Tabs.lua` (new) | `ns.Tabs`: `Install(frame, headH)`, `Select(key)`, `Show(key)`, `Toggle(key)`, `Current()`, `Info()`. The 24px tab bar under the 38px title band, a marker page for ITEMS, and the SETTINGS / GOLD pages (built by their own modules, raised to frame level +60, opaque and mouse-enabled). The window's OnShow / OnHide are wrapped by hand (the stub has no `HookScript` behaviour): OnHide resets to ITEMS, OnShow re-asserts the current page. |
| `UI/Main.lua` | `ns.Tabs.Install(frame, HEAD_H)` at the end of `Main:Build`; the summary line, the filter row and `LIST_TOP` move down by `ns.Tabs.H` (24). No new chunk local, no new upvalue. |
| `UI/Settings.lua` | `Settings.BuildPage(parent)` replaces `Settings:Build` as the builder (`Settings:Build()` now just ensures the window exists and returns the page). Own `CreateFrame` top-level, drag handlers, close button, title band, version chip and `SetBackdrop` fallback gone. Re-laid out for 618x497 (one button row along the bottom, one chip column, narrower floor rows, gold ledger 8 rows). `Settings:Open(where)` = `Tabs.Show("settings")`; new `Settings.RefreshPage()`. |
| `UI/GoldGraph.lua` | `GoldGraph.BuildPage(parent)`; page 618x497 (`MAX_BARS` 56 -> 89); no drag, no close button, no OnShow draw (Tabs redraws on reveal); `Open()` = `Tabs.Show("gold")`, `Toggle()` = `Tabs.Toggle("gold")`, `Close()` = back to ITEMS. |
| `Logic/Debug.lua` | frames line gains `tab=<key>`. |
| `UI/DebugMenu.lua` | comment only. |
| `tools/harness/tabs.lua` (new) | 85 checks. `run.js` list and `runall.sh` / `countall.sh` loops carry `UI/Tabs.lua` / `tabs`. |
| `tools/harness/mutate-qm032.py` (new) | 11 mutants. |

## Entry points (one sentence each)

- `/qm` and the minimap **left**-click: `Main:Toggle()` -> the window opens on **ITEMS** (OnHide resets, so it is always ITEMS).
- `/qms`, `/qm s`, the minimap **right**-click, the footer **Settings** button: `Settings:Open()` -> **SETTINGS**.
- `/gold`: **SETTINGS** with the Gold column header lit for 2 s (the ledger lives on that page).
- `/qm gold graph` (and `GoldGraph.Open()`): **GOLD**; a second `/qm gold graph` while GOLD is up closes the window.
- `/qm rescan | clear | who | mail | gold`: no tab change (checked starting from GOLD and SETTINGS). `/qm mail` was left alone (not switching to ITEMS): Fill mail prints its own chat lines.

## Gate

- `countall.sh` (own prefix `scratch/qm032-d.txt`): 23 suites, **TOTAL ok=1742 fail=0** (HEAD baseline 1661: +85 `tabs`, −4 net from re-pins).
- `check.js`: 20 files ok, **upvalue max 38 (UI/Main.lua)**, limit 60, target 40; `UI/Tabs.lua` 7. Real Lua 5.1 compile 20/0. `toccheck.sh` OK (20 listed, all on disk).
- Lint (`mcp-lint.js`): 0 error / 0 warning on 20 files.
- Mutants (`mutate-qm032.py`): **11 of 11 CAUGHT** by named FAILs — (i) two pages shown at once, (ii-a/b/c) `/qms`, `/qm gold graph`, `GoldGraph.Open()` land on the wrong tab, (iii) gold does not redraw, plus settings does not repaint, window reopens on the last tab, page level under the rows, OnUpdate on the graph, settings page a top-level frame again, `tab=` missing from `/qm debug`.

## Re-pins (suite · what · why)

- `qm017` [4]: scroll anchor `-100` -> `-(100 + ns.Tabs.H)` (read live): the tab bar sits above the summary line.
- `goldgraph` [4]: "nothing built at load" -> "the graph is a page of the one window, hidden until its tab is picked" (+ parent == `QuartermasterFrame`); `/qm gold graph` opens the window on GOLD and the same line closes the window; the Graph button switches (second press keeps GOLD); `win():Show()/Hide()` -> `Tabs.Select`; `<= 56` bars -> `<= 89` (MAX_BARS 89 on the 618-wide page).
- `ux1` [7]: the `_G.QuartermasterSettings = nil` rebuild trick is gone (the page is built with the window); the Settings button now pins "SETTINGS tab of THIS window".
- `ux3` [13]: page ground/title band/accent rule/version chip/700x620 pins -> an opaque ground (alpha 1) + no band/rule/chip of its own + positive control on the window's + 618x497 child of the window. Footer band, accent underlines, bank box and "no profession" checks kept.
- `ux4` [12]: the settings page and graph no longer have close buttons -> "none of its own" + positive control (the diagnostics menu's close button is found) + window Hide takes the page; the EUI-skin close-glyph check moved to the diagnostics menu's button (the surviving close button).
- `qm022` [1] button position (-178,68 -> -128,30); [5] drop `Main:Toggle()` (the window is already up); [7] "works with the /qm window hidden" -> "moves neither the window nor the tab" (the page is inside the window now); [8]/[9] page closed by its X -> tab switch / window close, the menu follows the page; dump survives the window closing (QM-028 pin kept) and goes with the page on a tab switch.

## What the suites cannot see (the player's checks)

- The rendered layout: the stub records no geometry. On paper (page coordinates) the left column ends ~370 and the right column ~430, both above the button row (445); the graph plot is 536x403 at the page bottom.
- That the pages really sit above the list in the client (frame level +60 vs the highest list popup +40) and that clicks on SETTINGS / GOLD never reach a row under them.
- Whether `SetFrameLevel` on a page after its children are created re-levels them (the builders set the level before the children exist, so it does not matter).
- ESC from every tab, and the dump window surviving the window closing.

In-game acceptance (the player): `/reload`, `/qm` (lands on ITEMS), click SETTINGS (one Bank alt box, gold ledger, toon chips, Everyone needs, one button row), click GOLD (bars, 7d/30d/all), press ESC from GOLD, `/qm` again (ITEMS), `/qms` (SETTINGS), `/qm gold graph` (GOLD), minimap right-click (SETTINGS). Not validated in game.
