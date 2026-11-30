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
- fengari runs 5.3, WoW runs 5.1: number formatting differs (`100` vs `100.0`), so UI text must
  not rely on `tostring(float)`.
