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
    `python3 -m pip install --target <scratch>/lupa51 lupa`; `runall.sh` uses it when that folder exists.
  - Rule: any file that fails either check is not deployable, whatever the suites say. `mutate-*.sh` count
    SYNTAX / LOAD FAILED as caught, so run `check.js` first.

- `harness.lua`: strict WoW API stub + module wiring/routing checks.
- `autocomplete.lua`: the behaviour suite (replaces RUN; includes the gold / per-toon keep checks).
- `debug.lua`: the `/fac debug` suite (QM-006; replaces RUN, so run it on its own):
  `node run.js <repo>/src/Facteur harness.lua debug.lua`
- `mailmoney.lua`: the mail money path (QM-007; replaces RUN, run it on its own):
  `node run.js <repo>/src/Facteur harness.lua mailmoney.lua`. It models the Send Mail page from
  Forever's Blizzard source (`MoneyInputFrame_*`, the Send Money / C.O.D. radios, and `pressSend()`, a
  transliteration of `SendMailButtonMixin:OnClick`), so it reports what Send would mail, not what the
  addon believes it set.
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
  FAIL the suite. The stub hides every child when a parent hides and never re-shows it: do not assert
  `IsShown()` on children of a frame the addon hides at build time (the bulk bar buttons, the hint).
- `media.lua`: the addon's own mark on the minimap button (QM-056; replaces RUN, run it on its own):
  `node run.js <repo>/src/Facteur harness.lua media.lua`. Asserts the icon texture path, that the
  Blizzard ring/border overlays stay hidden (one border, one owner), and parses the shipped
  `Media/FacteurIcon32.tga` as 32x32/32-bit/type 2. fengari has no `io.open`, so `run.js` hands the
  suite every text file (`SRC_TEXT`) and the texture bytes as hex (`MEDIA_HEX`).  `mutate-qm056.py`
  breaks one thing per copy (4 mutants: old ICON, ring shown again, missing .tga, a Media line in the
  toc); all 4 must be caught.
- `ctafit.lua` / `goldtransfers.lua`: QM-042/061's Fill-CTA fit and QM-060/062's gold guards (each replaces
  RUN, run on its own). `ctafit` runs FIVE scales -- 0.5 / 0.64 / 0.75 / 1.0 / 1.25 -- because the player runs
  3840x1600 and tried 0.5 and 0.75 before settling on 0.64, and pins QM-062's outline headroom per label:
  `box >= ceil(PhysPx(px)) + (outlined and 2 or 0)` and `GetStringHeight <= box - (outlined and 2 or 0)`;
  the same block asserts which scales CATCH a box authored at 1.0-scale height (0.5/0.64/0.75 do, 1.0/1.25
  do not -- that is the card's "it may pass at 1.0" kept as a fixture fact). `goldtransfers` block [8] pins
  the VERSION PAIR (`## Version:` in the toc == `ns.version`, both `x.y.z`), never a literal: a suite that
  hardcodes the version goes red on every release AFTER the one that shipped it (0.26.4 shipped with a
  `0.26.3` literal failing the gate). `python tools/harness/mutate-qm062.py` proves both guards: a toc-only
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
- fengari runs 5.3, WoW runs 5.1: number formatting differs (`100` vs `100.0`), so UI text must
  not rely on `tostring(float)`.
