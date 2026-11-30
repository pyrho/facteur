# QM-026 — account gold history + bar graph window

Card: `t_0f0fa978` (`kanban/cards/QM-026.md`). Worker: mcnabb. No deploy, commit, tag or version bump
(toc/Core stay 0.20.0).

## What shipped (working tree)

| File | Change |
|---|---|
| `Logic/Gold.lua` | `Gold.Total/Sample/History/Bucket/Coin/Stamp`, constants, `Gold.sampleInfo` counters |
| `UI/GoldGraph.lua` (new) | `QuartermasterGoldGraph` window, its own event frame (PLAYER_LOGIN / PLAYER_MONEY / PLAYER_REGEN_ENABLED), `/qm gold graph` |
| `UI/Settings.lua` | one `Graph` button on the GOLD title row (reads `ns.GoldGraph` at click time) |
| `Logic/Mail.lua` | `SampleGold()` after a finished Fill (items attached, or the gold-only branch) |
| `Logic/Debug.lua` | `goldgraph  :` section (samples/cap, oldest + newest age, sampler counters, window state) |
| `Quartermaster.toc`, `tools/harness/run.js` | `UI\GoldGraph.lua` after `UI\Main.lua` |
| `tools/harness/goldgraph.lua`, `mutate-goldgraph.{py,sh}`, `runall.sh`, `countall.sh`, `debug.lua` | suite, 22-mutant sweep, wirings, new debug header |

`UI/Main.lua` is untouched.

## Sample math

* **15 min between samples.** PLAYER_MONEY fires on every loot, sale and quest turn-in; a row per event
  buries the series. 15 min still catches the shape of a farming session. Measured from the last row's
  `t`, which a roll-up refreshes, so it is a true gap between samples.
* **One row per clock hour** (`floor(t/3600)` equal to the last row's -> replace). The hour's row keeps its
  LAST value (the closing balance). Hourly is the finest resolution a 7-day chart can use anyway
  (168 rows -> 56 bars).
* **720 rows.** 720 hourly rows = exactly 30 days, so the `30d` chip is the whole store and `all` is at
  most 30 days. A row is ~50 bytes in the save file; 720 rows is ~35 KB.
* **Bars:** rows are cut into `n <= 56` runs by position and each run draws its LAST row; the right-most
  bar is therefore always the current balance. Bar height is NOT zero-based: lowest bar on screen =
  minimum, tallest = maximum, labelled at the left. A flat series draws every bar at half height.
* **Bars are rectangles.** Every bar is a flat `WHITE8X8` texture with `SetVertexColor`; no `SetRotation`
  anywhere in the file, so there is no rotated-line caveat to report.

## Things the reader should know

1. **The ledger is a per-toon snapshot, so a mail between two of your own toons shows as a dip.** The
   sender's purse drops at Send (PLAYER_MONEY); the recipient's record only updates when that toon next
   logs in / earns. The graph then shows the gold "missing" until the recipient is played. That is the
   ledger's nature (`Gold.Record`), not the sampler's; fixing it would need the mail itself in the ledger
   and is a separate card. `chars` in the tooltip says how many purses contributed.
2. **Login now writes the ledger.** Nothing recorded this toon's purse at PLAYER_LOGIN (only PLAYER_MONEY
   did), so a toon you log in and never earn on stayed stale. `GoldGraph.Take()` calls `Gold.Record()`
   before every sample, so login, money and mail samples all read a fresh purse regardless of whether
   Main's own PLAYER_MONEY handler ran before or after.
3. **A sample refused in combat is not lost:** `Gold.pendingCombat` is set and PLAYER_REGEN_ENABLED takes it.
4. `/qm gold graph` is answered by a wrapper around `SlashCmdList.QUARTERMASTER` installed when
   GoldGraph.lua loads (it loads after Main.lua); every other line goes to Main's handler unchanged
   (`/qm gold` still prints the ledger — pinned by a check).
5. The card said "only QuartermasterFrame may be in UISpecialFrames"; the tree already registers the
   settings page and the diagnostics popup. What this card pins is that the graph is NOT registered.

## Not provable offline (in-game acceptance, the player's)

* The window actually draws: `/qm gold graph` shows the title, the chips and the empty state first. Bars
  need TWO rows, and rows are one per clock hour (a same-hour sample replaces), so the first bars appear
  once a sample lands in a second clock hour (play across an hour boundary, e.g. 14:50 -> 15:10).
* `/qm debug` carries `goldgraph  : samples=N/720 oldest=... window built=... shown=...`.
* Hover tooltip text, and that a click on a bar slot is not eaten (frame occlusion cannot be seen offline:
  the hit frames are children of the plot only, the header/close button sit outside it).
