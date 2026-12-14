# tools/harness -- Facteur test runner

Copied (2026-11-29) from the QM-006 scratch harness so the evidence commands on the cards
run from the repo. Nothing here touches the game install.

    cd tools/harness
    export NODE_PATH=<dir containing node_modules with fengari + luaparse>
    node check.js  <repo>/src/Facteur                       # parse, Lua 5.1 (luaparse) + compile-limit counter
    node run.js    <repo>/src/Facteur harness.lua autocomplete.lua   # behaviour (fengari = Lua 5.3)
    bash runall.sh [<repo>/src/Facteur]                     # everything below, with PASS/FAIL counts

- **Lua 5.1 compile limits (QM-009 round 2 / QM-011).** fengari is Lua 5.3 and never enforces the limits the
  WoW client does (60 upvalues per function, 200 active locals), so 148/0 green once shipped a `UI/Main.lua`
  the client refused to load (`Main.lua:2237: function at line 1824 has more than 60 upvalues`; `/qm` dead).
  - `upvalues.js` (used by `check.js`; also `node upvalues.js [--names] [--trace] file.lua`): resolves every
    identifier to its declaring variable (a shadowed name is a different variable; chunk locals count as
    upvalues for every function that uses them or encloses a function that does), FAILs a function over
    60 upvalues or a scope over 200 active locals, WARNs over 40 (the target: one more feature must not put us
    back at the wall). `check.js` runs `upvalues-synth.lua` first (known answers ok60=60, bad61=61,
    outer/inner=3, shadow=1/2, globals=0, method=0) and fails if the counter cannot reproduce them.
  - `lua51compile.py`: compiles files with a REAL Lua 5.1 (`lupa`'s bundled lua51, `loadstring` only, nothing
    runs). On the 12:21 `Main.lua` it prints the client's own message, same line numbers. Needs
    `python3 -m pip install --target C:/Users/black/.local/facteur-tooling/lupa51 lupa` (durable: never under
    cache/scratch, which Hermes prunes after 24 h); `runall.sh` uses it when that folder exists.
  - Rule: any file that fails either check is not deployable, whatever the suites say. `mutate-*.sh` count
    SYNTAX / LOAD FAILED as caught, so run `check.js` first.

- `prunecheck.sh` (bash, QM-068): the deploy gate. `bash prunecheck.sh` proves `deploy.sh` makes the
  install a MIRROR of the tree -- a file the release dropped is copied into `backups/installed-<suffix>/`
  and then removed, the report names it (`pruned Logic/Ghost.lua -> backups/installed-0.27.0/...`), and the
  verify `diff` is a GATE (`exit!=0` fails the deploy). 36 checks on throwaway fixtures under
  `scratch/qm068/`: prune + backup + diff 1->0, a deletion-free release prunes nothing, `*.bak-*` and
  `backups/` survive untouched, a junction and a `../` candidate are REFUSED (never read through, exit 7),
  a second run is a no-op exiting 0, and a leftover still reads diff=1 and fails. Four mutants must be
  caught (prune without backing up, prune following `..`, the diff forced to 0, the backup dir written
  outside `backups/`). Wired into `runall.sh`; `deploy.sh --src/--dst/--prune-list` are the fixture hooks,
  so the real install is never read or written by it. `ln -s` COPIES on this host -- the link fixture is a
  `mklink /J` junction, which MSYS `find` reports as `-type l` and does not descend. Because a deploy now
  leaves `backups/installed-<suffix>/` INSIDE the install, `check.js` and `toccheck.sh` skip `backups/`,
  `scratch/` and `*.bak*`: proved on a fixture carrying an unparseable rollback `.lua` -- HEAD's `check.js`
  says `22 ok, 1 failed` and HEAD's `toccheck.sh` says "not listed in the toc", both now read `22 ok, 0
  failed` / `OK`. A post-deploy gate run against the install must judge the shipped bytes, not the
  rollback of the previous release.
- `mutations.sh` (bash, QM-084): the mutation GATE. `bash mutations.sh` runs every script in its
  `SCRIPTS` array (`--list` prints them, `mutations.sh <script>...` runs a subset) and parses the final
  `caught=N survived=M invalid=K of T` line. It FAILS on `invalid > 0` (a mutant whose `old_string` no
  longer exists -- the pattern moved, nothing was proven), on `survived > 0`, on a script that prints no
  summary at all (a crash must not read as a skip), and on a script that exits non-zero with a clean
  summary. The old `INVALID` counted as a pass is exactly how QM-070's footer proof fell from 5 working
  mutants to 1 without anyone noticing. Every script also carries `-- anchors: <file>: <symbol>` header
  lines naming the code its mutants patch; the sweep greps those FIRST and reports
  `FAIL ANCHOR MISSING <script> :: <file>: <symbol>` instead of a pile of APPLY FAILED lines. A
  canonical-summary script that is not in `SCRIPTS` fails as UNREGISTERED, so a new proof cannot be
  silently left out. QM-086 brought the whole pre-QM-062 generation in: every legacy script was re-read,
  its dead mutants were retired in-file with the retiring card written above `MUTANTS` (and two scripts
  whose suite or code was gone -- `mutate-qm042.py` with QM-070's CTA outline, `mutate-qm060.py` with
  0.27.0's `Logic/Transfers.lua` -- were deleted with the reason in `notes/thinking/QM-086.md`), and
  each converted to this dialect. Nothing is counted-and-skipped any more; `note:` is 0.
  `MUTATIONS_SCRIPTS="..."` narrows the sweep for local iteration and the last line says so.
- `qa-release.sh` + `selftest-qa-release.sh` (bash, QM-207): the release gate and its pin.
  `qa-release.sh [--fast REF] [--publish]` runs ensure-tooling, countall, compile51, toccheck and the
  sweep, writes `<prefix>.md`, and exits 0 only when that file exists and its LAST line is a
  `VERDICT:` line (an early exit records `VERDICT: NO-GO the gate exited N before reaching a
  verdict`). The verdict names the sweep it actually ran: `-- sweep: full tier, M of M scripts` or
  ` -- sweep: fast tier, N of M scripts selected by REF`, with the fast sentence
  `GO (FAST TIER — K scripts NOT run)` in front -- a subset can never read as a whole inventory, and
  a full run that swept fewer than the inventory NO-GOs. The report also carries the last
  whole-inventory sweep (`scratch/last-full-sweep.stamp`, written by any run that covered every
  script) with its age, and -- on a fast run -- the exact sentence `notes/<version>-release.md` must
  carry. `--publish` is the only way it pushes (branch + tags + main ff); the block used to sit after
  an `exit 0` and never ran. `--fixture DIR` is the self-test seam: the pin swaps in stub harness
  scripts, runs the REAL `mutations.sh --changed REF` for the selection numbers, and asserts 17
  checks on the four verdict paths (full GO, fast GO, gate-red NO-GO, sweep-red NO-GO) in ~11 s with
  no sweep and no push.
- `harness.lua`: strict WoW API stub + module wiring/routing checks.
- **A file that throws at LOAD (QM-085).** Every loader in this folder goes through `LoadFile()` in
  `harness.lua`. A throwing file is named once -- `LOAD error: <file>: <why>` -- the remaining files
  still load so the rest of the suite reports, and the run is marked failed: `run.js` exits non-zero
  and `countall.sh` counts the line, so a TOTAL cannot be green while a module never loaded (before:
  the suite said `type=nil` 300 lines later and a gate that died read `ok=0 fail=0`). A module must
  also register itself before its file-scope work (`ns.Credits = C` sits directly under `local C = {}`)
  so a missing dependency costs a feature, not the module. Proved by `bash prove-loadfail.sh`: it
  copies `src/Facteur` to a fixture, injects `error(...)` on line 3 (never touching `src/`), and
  asserts the named LOAD error, the non-zero exit, the red TOTAL and a clean real tree.
- **A file that loads and defines NOTHING, and a list that is too short (QM-086).** A module that
  compiles, runs and leaves `ns` untouched is the third way to be broken and it used to be the silent
  one: `LoadFile()` now diffs the `ns` keys across the chunk and fails the file by name --
  `LOAD error: Logic/Recipes.lua: loaded but defined no module (ns unchanged)` -- so a truncated or
  emptied copy costs one line, not a `type=nil` three hundred checks later. A file that legitimately
  only EXTENDS a module (no new key) says so in its source: `-- harness: no-module`. All 26 shipped
  files go through that one function: the 40 suites that still carried their own `loadFresh` loop now
  call `_G.LoadFile` too (the fallback keeps the same contract when a suite is run without
  `harness.lua`). Two flags make the funnel readable:
  - `--trace-load` -- one line per file, `loaded Logic/Credits.lua -> ns.Credits=table`, after the
    list it was handed (name + bytes) and the manifest agreement line;
  - `LOAD=Logic/Credits.lua` -- load ONE file, trace on, and every other file named as
    `skipped <file> -> not selected by LOAD=...` (the hand-check QM-085 did by hand).
  And `run.js` refuses to run at all when its file list and the shipped `Facteur.toc` disagree
  (`RUN error: the file list and Facteur.toc disagree` + `never loaded (N): <names>`), which is the
  QM-086 failure mode: the run had been handed a frozen 21-name list that predated five modules, so
  nothing failed and nothing was skipped -- the files were never loaded. Proved by
  `bash prove-nomodule.sh` (16 assertions, all on fixture copies: a no-op module, a two-name-short
  list, the full trace, and a clean real tree).
- `autocomplete.lua`: the behaviour suite (replaces RUN; includes the gold / per-toon keep checks).
- `debug.lua`: the `/fac debug` suite (QM-006; replaces RUN, so run it on its own):
  `node run.js <repo>/src/Facteur harness.lua debug.lua`
- `mailmoney.lua`: the mail money path (QM-007; replaces RUN, run it on its own):
  `node run.js <repo>/src/Facteur harness.lua mailmoney.lua`. It models the Send Mail page from
  Forever's Blizzard source (`MoneyInputFrame_*`, the Send Money / C.O.D. radios, and `pressSend()`, a
  transliteration of `SendMailButtonMixin:OnClick`), so it reports what Send would mail, not what the
  addon believes it set. Block [29] (QM-159) drives the conjured refusal at the Fill gate; blocks
  [60]-[62] (QM-210) drive it at the DECISION (`Scan -> Verdict -> ApplyKeepCounts` plus a real Fill
  of a mixed pile) and assert the gate counter stayed 0 -- nothing was attempted.
- `ux1.lua`: the grouped window (QM-008; replaces RUN, run it on its own):
  `node run.js <repo>/src/Facteur harness.lua ux1.lua`. Every scenario loads the addon into a fresh
  namespace over a fake bag world, then wraps `CreateFrame` so the strict stub's blind spots can be read:
  vertex colours, alpha, size, anchor points and who created which frame. It drives the real handlers
  (`OnClick` on a chip / header, `OnTextChanged` on the filter box) and reads what was drawn, the way
  `debug.lua` does. Only the pure cycle-order checks call `Main.NextVerdict` directly.
- `splitstack.lua`: keep-cap stack splitting (QM-004; replaces RUN, run it on its own):
  `node run.js <repo>/src/Facteur harness.lua splitstack.lua`. Models Forever's container, split,
  cursor, bag-family, and `GetSendMailItem` / `ClickSendMailItemButton` mechanics (including delayed split
  settling, no-free-slot abort, oversized attachment pullback, and combat/close-mailbox guards), plus the
  "1x Silk Cloth skipped" reproduction (an item that lives only in the reagent bag, bag 5; the old finder
  looked in bags 0-4) and the skip reasons (locked stack, absent stack, slot now holds another item).
  `mutate-split.sh <fresh-tag>` breaks one line of `Judge.lua` / `Mail.lua` per copy (19 mutants, all caught).
- `ux2.lua`: multi-select, the bulk bar, `ns.ApplyVerdict` and drag-and-drop (QM-009; replaces RUN, run it
  on its own): `node run.js <repo>/src/Facteur harness.lua ux2.lua`. Drives the real handlers
  (`OnMouseDown`/`OnMouseUp` on a row, `OnClick` on a bulk button, `OnDragStart`/`OnDragStop`, `OnKeyDown` on
  the window) with the cursor (`GetCursorPosition`), modifier keys, `InCombatLockdown` and "what is under
  the mouse" (`GetMouseFoci`, or the legacy `GetMouseFocus`) stubbed, and spies on `Judge:SetOverride`,
  `Main.Refresh` and `ns.ApplyVerdict`. `mutate-ux2.sh <tag>` breaks 28 lines in scratch copies; all 28 must
  FAIL the suite. QM-247: the stub now models the CLIENT's shown semantics (verified in the emulator's own
  engine source, `wowlua-engine-core/src/widgets.rs`): `Hide()`/`Show()` set a frame's OWN flag and fire its
  descendants' `OnHide`, `IsShown()` answers that own flag, and `IsVisible()` is the one that walks the
  parents. So "is it on screen" for a child (the bulk bar buttons, the hint) is `IsVisible()` -- asserting
  `IsShown()` there says only "nobody called Hide() on it".
- `media.lua`: the addon's own mark on the minimap button (QM-056; replaces RUN, run it on its own):
  `node run.js <repo>/src/Facteur harness.lua media.lua`. Asserts the icon texture path, that the
  Blizzard ring/border overlays stay hidden (one border, one owner), and parses the shipped
  `Media/FacteurIcon32.tga` as 32x32/32-bit/type 2. fengari has no `io.open`, so `run.js` hands the
  suite every text file (`SRC_TEXT`) and the texture bytes as hex (`MEDIA_HEX`).  `mutate-qm056.py`
  breaks one thing per copy (4 mutants: old ICON, ring shown again, missing .tga, a Media line in the
  toc); all 4 must be caught.
  [6]/[7] are the window's title-band badge (QM-059/064/069: the shipped `.tga`, >= 16 PHYSICAL px at
  every scale, inside the band Skin.HeaderBar drew, right + 6 <= the title's left). [8] is QM-075:
  the mark hangs on its OWN host frame (frame level + 6, inset to the band, `EnableMouse(false)`,
  OVERLAY/7) because a texture on the window's ARTWORK is under whatever a skin paints one level up.
  [8] also runs a hit test at the centre of the title band (the WINDOW must win, or the drag dies),
  builds the synthetic EUI sheet at window+1 over the band and asserts the mark still draws above it,
  and reads the coverability fields of `/fac debug`'s `header` line.
  `python tools/harness/mutate-qm075.py` proves it: 5 mutants (mark back on the window's ARTWORK,
  host level not raised, host mouse-enabled, host over the whole window, debug line without
  layer/level), all caught.
  NOTE: `media.lua` still overrides `Hide`/`Show`/`IsShown` on the worlds it builds, making `IsShown` walk
  the parent chain INSIDE THAT SUITE ONLY. QM-247 measured the client (emulator `widgets.rs`): `IsShown` is
  the frame's own flag and `IsVisible` is the ancestor-walking one, which is what `harness.lua` now models --
  so that local override is a divergence this suite carries, not the rule for the others.
- `ctafit.lua`: QM-042/061's Fill-CTA fit (each replaces RUN, run on its own). `ctafit` runs FIVE
  scales -- 0.5 / 0.64 / 0.75 / 1.0 / 1.25 -- because the player runs
  3840x1600 and tried 0.5 and 0.75 before settling on 0.64, and pins QM-062's outline headroom per label:
  `box >= ceil(PhysPx(px)) + (outlined and 2 or 0)` and `GetStringHeight <= box - (outlined and 2 or 0)`;
  the same block asserts which scales CATCH a box authored at 1.0-scale height (0.5/0.64/0.75 do, 1.0/1.25
  do not -- that is the card's "it may pass at 1.0" kept as a fixture fact). The VERSION PAIR guard
  (`## Version:` in the toc == `ns.version`, both `x.y.z`, never a literal) now lives in `harness.lua`
  itself, where every suite runs it; `python tools/harness/mutate-qm062.py` proves both guards: a toc-only
  and a core-only bump must FAIL, both bumped together must stay GREEN, the ink model losing its `+2` must
  FAIL at all five scales, and a CTA box frozen at the 1.0-scale height must FAIL at 0.5/0.64/0.75 only.
  That script reads the version out of Core.lua, so it does not rot at the next ship.
  QM-061 round 2 adds four blocks to `ctafit`: `[pages]` (the SETTINGS page's 22 strings and the VENDOR
  panel's 7 -- built by `Tabs.Select("settings")` and a `MERCHANT_SHOW` fire -- must each state a physical
  size whose product with the scale is whole), `[routing]` (the re-size goes THROUGH `Skin.Font`, proven by
  wrapping the field and by a stub that DROPS a string's shadow on `SetFont`), `[rule]`
  (`Skin.TextBox(outlined, 8) == ceil(PhysPx(8)) + PhysPx(2)`, a plain face gets the line box and no more),
  and `[scan]` (static: no font-size literal in `src/` ends in `.5`, and `SetFont` is called only at
  `UI/Skin.lua` + `UI/Main.lua`). `mutate-qm061.py` carries 16 mutants, all of which must be caught.
  QM-063 finishes the job on the page that was still excluded: `ctafit`'s `[audit]` block has NO skip list
  any more (`converted == seen`, the GOLD page's six chip labels included), and a new `[gold]` block walks
  `FacteurGoldGraph` as a TREE at every scale -- the window walk only ever reaches labels attached as
  `.label`, so the page's other 35 strings were invisible to it. It asserts all 41 strings the page's 16
  creation sites build state a physical size, that size * uiScale is whole, and that the 8 strings owning an
  explicit box reserve the line box (`box >= ceil(PhysPx(px))`). `python tools/harness/mutate-qm063.py`
  proves it: a site reverted to the bare template size and the page's `FS()` helper made a no-op must both
  FAIL at all five scales, and freezing the box helper at the old 12 UI units must FAIL at 0.5 / 0.64 (where
  12 is under the line box) and pass above.
  QM-070 adds `[band]` -- one text rule per band: FILL and REFRESH share face, flags and physical size at
  0.5/0.64/0.75/1.0, each label's box fits its own button, both sit on the button's centre, and the theme's
  published flag reaches neither string. QM-071 takes the block to its end state: the two controls are ONE
  shape (same `panelAlt` ground, same 26 px height, same ink `ghostInk`, same letterspacing 0) and the ONLY
  difference is the border -- accent at .75/.90/.65 for the CTA, `borderControl` and never moving for the
  ghost -- plus the assertion the player asked for: no filled accent surface anywhere behind the CTA, and a
  disabled CTA that comes back to accent @ .75 when there is something to mail again.
  `python tools/harness/mutate-qm071.py` proves it with the card's five mutants (the filled rectangle
  restored, the accent border on the ghost too, letterspacing back on the CTA, the CTA back to 32 px, and a
  border painted once at build so hover leaves it at .75): every one must FAIL the named assertion.
- `goldprojection.lua`: the time-to-target projection (QM-063 time-to-target; replaces RUN, run it on its
  own): `node run.js <repo>/src/Facteur harness.lua goldprojection.lua`. Block [1] fits the card's 1g/day
  fixture (8 days) and the irregular 0h / 1h / 25h fixture, asserted against the HAND-COMPUTED least-squares
  slope (979080/1202 copper an hour) and against "not the bucket-index answer". [2] the guards: three
  samples, six hours, "reached", "falling", a 24-hour hole in the series, an empty history, no target, and
  the one-silver-per-character-per-day noise floor (1 silver/day is ABOVE it, 2c over three days is not).
  [3] `GoldGraph.ProjectionText`'s words: "~" + "rough" under five samples, hours under two days, "over a
  year" past 365 days (never a 5,000-day count). [4] the page: the line exists ONLY with a target, sits
  right-aligned in the footer band in the meta role, is recomputed on a range switch (7d / 30d / all),
  on a new sample, on a `PLAYER_MONEY` sample and on a `Skin.RefreshTheme` (the UI-scale path), draws no
  second line on the plot, and fits beside the stats with a six-toon six-figure account.
  `python tools/harness/mutate-goldprojection.py` proves it: 7 mutants (index fit, no sample/span
  guard, sign error, noise floor removed, ETA text cached, line drawn with no target, a second dashed
  line on the plot), all seven caught. The plot one is caught by an A/B texture count on two fresh
  pages -- a texture is created once and never destroyed, so counting two draws on ONE page cancels.
- `goldgraphgeom.lua`: the bar row's horizontal geometry (QM-073; replaces RUN, run it on its own):
  `node run.js <repo>/src/Facteur harness.lua goldgraphgeom.lua`. Everything here reasons in DEVICE
  pixels -- a slot floored in UI units is a fractional device pitch at uiScale 0.64 (1 UI unit =
  1.5625 px), and that is the player's "the gaps between the stacked bars is inconsistent" report.
  [1] the pure layout (`GoldGraph.RowLayout`) at uiScale 0.5 / 0.64 / 0.75 / 1.0 for n = 1, 2, 3, 7, 12
  and MAX_BARS: the pitch is a whole device-pixel count, the bar is the pitch MINUS a 1 device px gap,
  the group is centred on its EXTENT (the pitch's trailing gap is not drawn) and nothing leaves the
  plot; plus the squeeze path below the design floor (1 px column, no gap, still inside). [2] the DRAWN
  row at the same 24 combinations: every hit frame's left edge and width converted back to device px is
  whole, all widths are equal, EVERY gap is exactly 1 device px, the row is centred, `right[n] <= plotDev`
  and `hit.__slot` is the pitch it was drawn on. [3] the hover outline through the bar's real OnEnter
  script hugs the bar (pitch - 1). [4] 7d -> 30d -> all re-lay the row. The card asked for a "24h"
  range: this tree has none (`Gold.RANGES` = 7d / 30d / all) and the drawn bucket count is
  range-independent above the 89-bar cap, so [2] is the sweep that moves n.
  `python tools/harness/mutate-goldgraphgeom.py` proves it: 8 mutants (the row planned in UI units, slack
  on the last bar only, gap 0, gap 2, flush-left, the bar keeping the whole pitch, the projection's start
  re-derived from the pitch, `__slot` carrying the bar), all eight caught.
- `goldaxis.lua`: the GOLD page's graded y-axis (QM-074; replaces RUN, run it on its own):
  `node run.js <repo>/src/Facteur harness.lua goldaxis.lua`. The plot drew two labels (ceiling + base)
  and nothing between; the player asked for "y axis marks every 10g". [1] the pure rule
  (`GoldGraph.AxisMarks`): 0..90g -> 10g..80g (8, exact), 0..30g -> 10g/20g, 0..900g -> the 100g grid
  (<= 8), a 0.87g span -> the 1g step-down, a span with no round gold -> NO mark, a 30-device-px plot
  -> the 14-px label rule forces the step up; every mark is k * step (never span / N) and none sits on
  floor or ceiling. [2] the DRAWN fixtures (printed): 8/2/8 labels, the 90g / 0 ends still the axis'
  own. [3] MIN mode, stated honestly: with floor 21g44s and ceiling 22g21s the card's "10g and 20g"
  cannot exist (both are below the floor) -- the rule's answer is printed, and the 4g90s..22g21s span
  shows the 5g grid (5g/10g/15g/20g, the card's 10g and 20g among it) with no mark on the padded floor
  or the 21g78s reading. [4] every hairline is 1 DEVICE px and every label 7 physical px at uiScale
  0.5 / 0.64 / 0.75 / 1.0, labels centred on their line, no two closer than 14 device px. [5] the
  order in layers: marks BACKGROUND on the PLOT, bars ARTWORK of child FRAMES (a gridline cannot cover
  a bar), the target's dashes ARTWORK -1 on the plot (the dash wins -- the card's preferred answer).
  [6] the pool is 8 textures + 8 labels built once, reused by 7d -> 30d -> all (Forever has no 24h
  range; the card's "7d -> 24h -> 30d" is run as the three ranges the tree has). [7] an empty and a
  no-source page show no marks.
  `python tools/harness/mutate-goldaxis.py` proves it: 9 mutants (equal divisions, a mark at the
  ceiling, 2-px hairlines, gridlines over the bars, a texture per redraw, 10g kept on a 900g span,
  the label sized body, no step-down, the ends' text not protected), all nine caught.
- `goldfoot.lua`: the GOLD page's FOOT BAND (QM-076; replaces RUN, run it on its own):
  `node run.js <repo>/src/Facteur harness.lua goldfoot.lua`. The player's report was "the foot is not
  readable": the stats and the projection sentence were meta-7 on a near-black ground and the lowest
  line was cut by the window's bottom edge, because `FOOT_H` was a literal 24 that no string had ever
  been measured against. The band is now `pad + note block + gap + the stats / projection rows + pad`,
  built from `Box()`'s per-string box (Skin.TextBox's line + the outline's 2 physical px, and never
  less than QM-062's headroom) and re-built on `UI_SCALE_CHANGED`. [1] at 0.5 / 0.64 / 0.75 / 1.0:
  `FOOT_H` equals the sum of the rects actually on screen (and is never 24), the rows stack bottom-up
  with one gap, and every foot string -- outline included -- sits inside the page with >= 1 device px
  of clearance under it. [2] every foot string states 8 physical px, `Skin.TextBox` answers
  >= 8 + 2 DEVICE px, the page's box covers both rules, and the note's block is as many lines as its
  106-character sentence needs (it WRAPS at 0.64 -- the old 13-unit row could hold exactly none of
  that). [3] the ink is chosen by NUMBER: the brightest muted step of the skin's white ramp that
  answers >= 4.5:1 on the page ground with the alpha composited in (printed; the palette in the
  harness answers textDim = 5.877:1, and the .41 step the note used to wear answers 3.9:1 -- which
  is why it is gone). [4] the projection shares the stats' row only when `statsW + projW + 16` fits
  the plot's width; both fixtures are driven through the real SetText + Relayout path. [5]
  `UI_SCALE_CHANGED` (the real event, on the page's own watch) re-measures the band 0.64 -> 1.0 and
  re-lays both rows, and the details block / plot move onto the new reserve. [6] the plot's own
  bottom does NOT move when the band grows: it is anchored on the band's RESERVE (both rows always),
  so a projection that takes a row of its own never moves the chart -- the plot does pay for the
  reserve once, per scale (PLOT_H 261 -> 240 at 0.64), which the card allows and this file states.
  `python tools/harness/mutate-goldfoot.py` proves it: 7 mutants (FOOT_H back to 24, a 7 px band, an
  ink that fails 4.5:1, the projection sharing a row it does not fit, the note below the frame edge,
  a scale change that does not re-plan, the ink order reversed), all seven caught.
- `goldcontrast.lua`: the GOLD page's readability (QM-064; replaces RUN, run it on its own):
  `node run.js <repo>/src/Facteur harness.lua goldcontrast.lua`. [1] the ramp: step 1 is the live
  accent untouched, every step above it shaded toward the live page GROUND (never white), the ladder
  is `{0, .22, .44, .64, .82}`, adjacent steps differ by >= 22% relative luminance and stay within 6
  degrees of hue, the ladder darkens with height, and the "largest purse = most saturated" order is
  asserted on a fixture whose biggest purse is the SECOND character by name. [2] hover: every band
  keeps its own hue, is not white, is >= 10% brighter, the bar wears a 4-edge accent outline, and
  leaving restores the base colour exactly and hides it. [3] the tooltip: `TipRows` answers the BASE
  colour, every chip equals its band's base colour while hovered, and the in-transit line still has
  no swatch. [4] separators: n bands -> n-1 one-pixel ground-coloured seams, and a hover leaves them
  untouched. The header badge's per-scale size lives in `media.lua` [6]/[7] (that suite already reads
  the shipped `.tga`): >= 16 PHYSICAL px at uiScale 0.5 / 0.64 / 1.0, inside the 38-unit title band,
  `title:GetLeft() >= mark:GetRight()`.
  `python tools/harness/mutate-qm064.py` proves all of it: 5 mutants (hover back to white, tooltip fed
  the hover colour, the QM-058 ladder, separators only at the restart, a 16-UI-unit mark), all caught.
- `goldcarry.lua`: the logged-off gap (QM-065; replaces RUN, run it on its own):
  `node run.js <repo>/src/Facteur harness.lua goldcarry.lua`. [1] `Gold.Series` is one point per CLOCK
  HOUR of the window: a bucket with a reading is `sample`, a bucket after the first reading with none
  repeats the most recent total (`carried`, keeping that row's `per`/`chars`/`sampleT`), and a bucket
  BEFORE the first reading has no total at all; no carried point ever precedes it and the grid is
  account-wide (one total per point). [2] the edges: no history, one reading, two rows in one clock
  hour, a reading OLDER than the window is not a carry origin, `all` opens at the oldest reading, the
  drawn series opens at the first reading, and nothing writes to the db. [3] the page: a carried hour
  draws a NORMAL stacked bar with the same proportions as the bar it repeats (the player's "get rid of
  the ghost bars"), keeps no gap tick, its tooltip says "no sample this hour - carried from ...", and a
  bucket the data layer cannot fill still draws the 2 px dash. [4] the fit eats readings only: a 20-hour
  hole leaves the slope exactly at the readings' own least squares (computed in the suite), switching
  the carry off answers the same ETA, feeding the carried hours to the fit would visibly flatten it, and
  the line reports "(+24 carried)". [5] a window that is all carry after its first reading is
  `insufficient`, never a flat line at a stale value. [6] `/fac debug`'s goldgraph line carries
  `carried=N of M`, from the last draw and on demand before the page was opened. [7] a range change
  recomputes the carry AND the fit. [8] the exports, the untouched sampler cadence (15 min / one row
  per hour) and the model's own numbers.
  `python tools/harness/mutate-goldcarry.py` proves it: 6 mutants (the fit eating the carried hours, the
  chart drawing the sampled rows again, carry seeded from before the window, the carried flag never
  set, the debug count removed, the tooltip going silent), all caught.
- `goldcredit.lua`: mailing yourself is a CREDIT, not a dip (QM-066; replaces RUN, run it on its own):
  `node run.js <repo>/src/Facteur harness.lua goldcredit.lua`. [1] `Logic/Credits.lua` keeps ONE
  accumulator per toon (`ns.db.credits[firstWord] = { to, copper, at, base }`): two sends to the same
  alt stack into one entry, two spellings of one name are one entry, a half-written row is not money.
  [2] the capture: `MAIL_SEND_SUCCESS` credits the stashed amount (the client zeroes the money field on
  success), a live field is read too, self-sends / empty amounts / strangers are skipped and named in
  `/fac debug`, and the stash is spent by the send that used it. [3] the player's real case -- Brinwen
  17g 28s, Amelia stale at 38s 1c, Nocturne 4g 11s, a 14g 50s send: the account total is **21g 77s 1c
  before and after** (`known` 7g 27s 1c + `credit` 14g 50s), Amelia's details row owns the credit
  (`+14g 50s mail`), the rows still sum to the account total, the newest bucket is not a drop, and the
  PLAYER_MONEY-before-MAIL_SEND_SUCCESS race is repaired in place by `Gold.Refresh`. [4] settle: only
  the DESTINATION's own reading clears a credit (an unmoved record leaves it, a moved one clears it, a
  live `GetMoney()` read always supersedes it), the sender's purse is never evidence, and a cleared
  credit never moves the total. [5] 30 days: dropped once, one chat line, and the total stops carrying
  it. [6] a stranger is never credited (a toon the account has seen is). [7] the chart has NO cap and
  no "in transit" tooltip line -- the credited hour is the same stack, taller, three states only.
  [8] the toc/run.js wiring, and the card's grep (`Transfers` / `InTransit`) over all of `src/` comes
  back empty.
  `python tools/harness/mutate-goldcredit.py` proves it: 6 mutants (the total ignoring the credit, the
  chart adding it twice, expiry never firing, clearing on the sender's purse, a stranger credited, a
  live read not superseding the guess), all caught.
- `goldledger.lua`: Facteur owns the purse ledger (QM-067; replaces RUN, run it on its own):
  `node run.js <repo>/src/Facteur harness.lua goldledger.lua`. The player's call -- "drop the
  Syndicator dependency entirely and keep track of everything within Facteur" -- with NO seed: there
  is no `pursesSeeded`, no `src = "seed"` and no Syndicator call anywhere in the gold path. [1] the
  ledger (`ns.db.purses[firstWord] = { name, copper, at, src }`) is written ONLY by `GetMoney` on the
  character being played: an unreadable purse writes nothing (never a 0c row) and a toon never played
  is absent. [2] a fresh db with Syndicator installed and three toons it knows shows `no readings
  yet`; logging in as Brinwen with 17g 28s adds ONE live entry and the account total is 17g 28s, not
  the addon's 9,000g. [3] a second character is a second entry (their sum), and no alt is invented.
  [4] the three triggers: the sample tick (before its rate gate, so a refused row still records the
  purse), PLAYER_MONEY, and a PURE read everywhere else -- a draw never invents or refreshes a
  reading. [5] the age is honest: a 3-day-old reading says `as of 3d ago`, the toon you are on says
  `live`, and the formatter is 3d/5h/12m/40s. [6] with Syndicator absent the addon loads, the page
  works, nothing reaches for a missing API (`missing-api calls` stays 0) and the item hints degrade
  to "off". [7] the item/inventory hints still answer THROUGH Syndicator (`Synd.Held`/`Synd.Short`)
  -- that feature was deliberately left alone. [8] a history row written before this card keeps its
  per-character split, so old hours still stack. [9] the card's grep: no shipped file calls
  `GetByCharacterFullName`, and the gold module names neither reader.
  `python tools/harness/mutate-goldledger.py` proves it: 5 mutants (a Syndicator call back in the
  gold path, a zero entry for an unreadable purse, the bucket dropping `per`, the empty state as an
  error, a stale reading with no age), all caught.
- `vendorpad.lua`: the vendor list's padding is a POSITION, not a width (QM-078; replaces RUN, run it
  on its own): `node run.js <repo>/src/Facteur harness.lua vendorpad.lua`. The player's "the list is
  missing some padding" was an asymmetry -- the shipped build padded the width and left `content` at
  the scroll's top-left, so the first row's left edge sat 1 unit from the panel border and its right
  edge 19. The suite records the anchors the addon SET (an instrumented `CreateFrame` wrapper; the
  strict stub keeps sizes, not positions), resolves them against UIParent and the fake merchant, and
  states every inset in DEVICE pixels (`UI * uiScale`, the conversion `Skin.PhysPx` uses) at uiScale
  0.5 / 0.64 / 0.75 / 1.0 with 1, 3 and 40 rows: [1] the first row's left and right insets (from the
  scroll's own box) are equal within 1 device px, [2] both are PAD within 1 px, [3] both are EDGE + PAD
  from the panel border, [4] the first row's top is PAD below the scroll's top, [5] the last row's
  bottom is PAD above the content's bottom (what gives a scrolled list room before the footer
  divider), [6] a row fills `content` exactly, [7] 1 and 3 rows need no scroll while 40 still do,
  [8] the empty state and the footer hint share the row box's left inset at every scale, [9] clicking
  a row still sells one stack, [10] the hover wash still covers the row and the quality border keeps
  its PAD - 2 offset.
  `python tools/harness/mutate-vendorpad.py` proves it: 5 mutants (the shipped asymmetry, the pad in
  the scroll instead of the content -- symmetric but not PAD, no vertical pad, the pad applied twice,
  the trailing pad missing), all caught by the named assertion.
- `orders.lua`: the ORDERS tab (QM-080; replaces RUN, run it on its own):
  `node run.js <repo>/src/Facteur harness.lua orders.lua`. Fourteen blocks: [1] the feature flag
  (`ns.db.flags.orders`, absent = OFF) -- three tabs, no page, no credits read, and a frame count
  identical to a world where Logic/Orders.lua + UI/Orders.lua do not exist, plus `/fac debug` reading
  `orders: off`; [2] the flag ON: four tabs, ORDERS between ITEMS and SETTINGS, the tab CLICK lands;
  [3] the migration (minimums -> `hold` verbatim, `order` nil, Judge untouched, item behaviour
  identical, a player-edited hold survives); [4] stack maths (500 arrows at 200 = `2 x 200 + 100`,
  a mail split at 12 attachments); [5]-[11] the card's acceptances 1-7 (no price -> `-` and
  "1 item unpriced", bags + mail as TWO numbers, over-cap amber + excluded + still requested,
  ready -> FILL -> `sent 200 of 500` via ns.Credits, the destination's own scan fills it, cancel
  keeps the row, "no readings yet" never a zero); [12] the §8 guardrail (no transaction call in any
  built source, `ORDER:` subject round-trip); [13] physical-pixel text at 0.5/0.64/0.75/1.0 and the
  QM-078 padding rule on the rows (`PAD` in the POSITION on both edges); [14] the player path
  (`+ ORDER` box -> ADD, BUY stages one line with the stack count); [15] QM-085: with `ns.Credits`
  nil the tab keeps answering (`Mailed` -> 0) and NAMES the lost dependency once in `/fac debug`
  (`degraded - Credits.ItemsFor: missing (nil)`), so a pcall'd call can no longer hide a broken tab.
  `python tools/harness/mutate-orders.py` proves it: 7 mutants (have counted twice, a guessed price
  in the total, an over-cap order counted as buyable, a second in-transit ledger, a transaction call,
  the migration rewriting hold, the flag built anyway), all caught by the named assertion.
- `orders-recipe.lua`: recipe orders (QM-082; replaces RUN, run it on its own):
  `node run.js <repo>/src/Facteur harness.lua orders-recipe.lua`. The card's synthetic schematic
  (Feather x5 required, Light Leather x3 required, Coarse Thread x1 optional, `craftedItemQuantity = 2`)
  drives fifteen blocks: [0] the schematic normalises (yield 2, signature `2318:3|2934:5`, required
  slots only); [1] crafts = 4 -> 20 / 12, the optional slot NOT ordered, header `4 crafts · 2 reagents`,
  the crafted item never a row; [2] "4 of the crafted item" -> 2 crafts -> 10 / 6, header
  `2 crafts for 4 items` (yield-aware); [3] crafts 4 -> 10 re-derives BOTH; [4] a hand-edited reagent
  detaches and the multiplier leaves it alone (`1 of 2 reagents detached`); [5] re-apply re-derives and
  clears the mark; [6] Leather x3 -> x4 is `recipe changed` with the old quantities intact, re-apply
  gives 50 / 40; [7] a nil or throwing schematic is `recipe unresolved` with every row kept; [8] crafts
  = 0 refused by the UI with a sentence and nothing stored; [9] the flag off reads NOTHING from
  C_TradeSkillUI (not even the tracked list) and the events touch nothing; [10] TRADE_SKILL_SHOW /
  TRACKED_RECIPE_UPDATE / PLAYER_ENTERING_WORLD sync and record what was read (whether the client
  answers outside an open profession page is in `/fac debug`'s `recipes:` line); [11] a tracked recipe
  with no order is listed with `+ ORDER` and never auto-created; [12] untracking keeps the order and
  reads `no longer tracked`; [13] alternatives are not expanded (`or: <other>`, first reagent only);
  [14] the guardrail (no transaction call in the three files).
  `python tools/harness/mutate-orders-recipe.py` proves it: 7 mutants (multiplier on the first reagent
  only, optional slot ordered, detach overwritten, `crafts = 0` accepted, yield assumed 1, a changed
  schematic rewritten on read, an order auto-created from tracking), all caught by the named
  assertion.
- `orders-auctionator.lua`: the shared Auctionator list (QM-081; replaces RUN, run it on its own):
  `node run.js <repo>/src/Facteur harness.lua orders-auctionator.lua`. The fixture world is two
  player lists (`My mats` with deliberately unsorted items, `Zeta`), Sharp Arrow (2515) at a 200
  stack, Linen Cloth and Silverleaf from the harness, and an item id (99999) the client cannot name.
  Ten blocks: [1] three open orders over TWO items -> exactly ONE `Facteur orders` record, two
  entries sorted, at its sorted position, `isTemporary = false`, and every player list byte-identical
  (records, order, items, temporary); [2] idempotent (two more syncs change nothing, no write
  counter move, ONE record, no duplicates) and a 4th item lands at the end of the sorted set; [3] a
  cancel drops its item, cancelling everything removes our record and leaves the player's alone;
  [4] `AUCTIONATOR_SHOPPING_LISTS` nil at load (Auctionator known to `C_AddOns`, globals not up) ->
  the sync CREATES the table and writes one list, no error; [5] Auctionator absent -> the button is
  disabled saying `Auctionator not installed`, the click is a no-op, the table is not even created,
  and the missing-api count does not move; [6] the batch string `Facteur orders^item^item`, the
  button's clipboard copy, `/fac orders list`, and a round trip through Auctionator's own
  `list^item` parse; [7] an uncached item is NOT written (`name pending`, no `item:<id>` row
  anywhere) and `GET_ITEM_INFO_RECEIVED` writes it once the client knows the name -- an unrelated
  item's event leaves the list alone; [8] flags.orders off writes nothing; [9] a saved record that is
  not `{ name, items }` fails closed -- nothing written, the refusal names the record; [10] the
  button label (count + `name pending`), the honesty sentence, and the EventBus refresh
  (`ListItemChange`/`ListMetaChange` naming our list, source released again).
  `python tools/harness/mutate-orders-auctionator.py` proves it: 5 mutants (our record found by
  position so another list is rewritten, a duplicate record per sync, the unresolved name written as
  `item:<id>`, the quantity expressed by repeating the name, a write with Auctionator absent), all
  caught by the named assertion.
- `rules-diff.lua`: the DIFFERENTIAL (QM-202; replaces RUN, run it on its own or through its
  wrapper): `node run.js <repo>/src/Facteur harness.lua rules-diff.lua`, or
  `bash tools/harness/rules-diff.sh` to also WRITE the table (`scratch/rules-diff.txt` -- fengari
  has no `io.open`, so the file is the wrapper's job) and to check the three registries and the
  report's N. It drives BOTH deciders on the same rows: the old one exactly as `Judge:Verdicts`
  builds a row (`Judge:Verdict` + `ApplyKeepCounts` over the item's rows), the new one through
  `ns.Rules.Resolve` fed by an adapter that reads every input through the module that owns it
  (floors `Orders.Row(...).hold`, override `db.overrides`, ledger `Mail:Sent`, sets
  `Equip.SetName`, bags from the real `Scan:All`, bank/mail from Syndicator's own answer --
  asserted to add up to `Synd.Held` -- and the automatic call from `Judge:Verdict` with the three
  owners the resolver took neutralised). It compares the DECISION (route, moved, kept, mail
  destination) and prints the words: the two deciders speak different dialects on purpose. The
  corpus is `tools/harness/fixtures/qm202-corpus.lua`, handed over as `FIXTURES` (run.js reads
  `<harness dir>/fixtures/`); every case DECLARES the class it must fall in (`agree` / `model` /
  `qm200` / `split`) and the suite checks the observation against it, so a class that silently
  stops differing fails by name. 20 cases, 40 checks, 0 unexplained.
  `python tools/harness/mutate-rules-diff.py` proves it: 6 mutants (the comparison ignoring the
  quantities, the adapter summing bank+mail into the bags, a forced-`keep` automatic call, the
  ledger not hidden in the probe, Judge losing QM-200's annotation, and the resolver's `want`
  off by one above the floor), all caught.
- fengari runs 5.3, WoW runs 5.1: number formatting differs (`100` vs `100.0`), so UI text must
  not rely on `tostring(float)`.
