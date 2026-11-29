# QM-009 — UX pass 2: multi-select, bulk "Mail to", drag a row onto a section

Status: harness green (all suites below); **the in-game paste is still owed by the user** (that closes the card —
nothing here has run in the game client). Nothing deployed; the PM deploys. Tree version is **0.14.1**
(toc + `ns.version`): this card first wrote 0.14.0, then QM-004 bumped past it in the same tree, so QM-009 ships
inside 0.14.1 and the version was not touched again.

Provenance: attempts 3 and 4 hit the Nous quota wall; attempt 3 left the QM-009 code in `UI/Main.lua`
(+ the harness stub edits and `backups/QM-009/`). This run read that code against `backups/QM-009/src/UI/Main.lua.bak`
(the QM-008 file, 63191 B), kept what held up and fixed what did not (list below), then wrote the suite.

## What changed

`UI/Main.lua` (63191 B -> ~99 KB), `Logic/Debug.lua` (one line), toc/`Core.lua` (version), `tools/harness/*`.

- **`ns.ApplyVerdict(itemIDs, verdict, to, singleLabel)`** — the one writer. Loops `Judge:SetOverride`, one
  `Main.Refresh()` at the end, one chat line (`12 items -> mail to Coppergate`, `5 items -> vendor`, `3 items -> AH`;
  a lone chip click keeps its old `Linen Cloth -> AH`). An empty / nil list returns 0, prints nothing, errors on
  nothing. Duplicated ids are set once; refused ids are counted (`(1 refused: no item)`). The chip, the right-click
  menu, the bulk bar and the drop all call only this (spy-verified).
- **Selection**: `selected[itemID]`, never a row index (two stacks of one item light up together; pooled rows
  paint by item). Click = select only that; shift = add the range from the last clicked row (muted rows it only
  passes over are skipped, its two ends always count); ctrl = toggle. Painted as a 1px accent border (4 edges,
  `#4F8BBD`) + a white 8% wash. `Ctrl+A` on the window (only when nothing has keyboard focus) selects every drawn
  unmuted row (a folded section is not drawn, so it is skipped); shift-click a header selects its section (a plain
  click still folds).
- **Selection lifetime** (my calls, the card is silent): `Render()` prunes the selection to items still in the list
  **and passing the filter** — a bag refresh drops what left the bags, typing in the filter drops what it hides,
  so a bulk click can never move a row you cannot see. Closing the window clears it. A folded section keeps its
  selection. Moves keep it (the items are still in the list).
- **Bulk bar** above the 56px footer, only while >= 1 is selected: `N selected -> [Keep] [Mail to v] [AH] [Vendor]
  [Look] [Clear]`; the list and the hint shift up by its 30px. `Mail to v` opens a dropdown of `ns.db.roles`
  (bank first, `(bank)` marked, the toon you are on never offered). With no configured role it is disabled and the
  tooltip says `No mail target configured in Who is who (/qms)`. In combat every button is disabled
  (`Disabled in combat` in the tooltip) and each handler also refuses on its own.
- **Drag** (`row:RegisterForDrag("LeftButton")`): `OnDragStart` on a selected row carries the whole selection, on
  an unselected row selects it first. One ghost (`CreateFrame("Frame", nil, UIParent)`, 180x22, `TOOLTIP` strata,
  mouse off, plain textures) follows the cursor in `OnUpdate`; no bag cursor is ever touched (`PickupContainerItem`
  count asserted 0). `OnDragStop` resolves what is under the mouse: a section header (or anything inside it, e.g.
  its chip) or a bulk-bar button -> `ns.ApplyVerdict(selection, verdict, to)`; anything else (a row, the filter
  box, nothing, the Muted header) does nothing, hides the ghost and keeps the selection. The drag is cancelled when
  the cursor leaves the window (checked every frame and again at release, against the frame's own bounds and
  scale), when combat starts, or when the window closes. A press that moves under 4 raw screen pixels is a click,
  not a drag (a watcher starts the drag once it crosses 4px); the chip never starts a drag (it has no drag
  handlers) and a drag never eats the click. Hint line: `Click a row to select · shift = range · drag onto a group to move`.
- **`/qm debug`**: the `sections` block's second line now ends `selected=N drop=<what the last drop did or why
  it did nothing>`, e.g. `drop=5 moved -> vendor via header vendor`, `drop=no target: cursor over QuartermasterFilterBox`,
  `drop=cancelled: cursor left the window`. If the in-game drag misbehaves, that line says which gate stopped it.

## Where I departed from the card, and why

1. **`GetMouseFocus()` does not exist on Forever.** `wow_api_diff GetMouseFocus` -> NOT AVAILABLE on retail,
   MoP, Classic Era and Forever; `GetMouseFoci()` (returns a table, topmost first) is callable on all four. The code
   reads `GetMouseFoci()`, falls back to a defined `GetMouseFocus()` only for old clients/stubs. The suite
   exercises both. (Client-extracted: `wow_api_search` / `wow_api_diff`, flavor forever.)
2. **Dropping on `Mail to v`** has no toon, so: exactly one candidate -> mail to it; several -> the same dropdown a
   click opens, nothing applied, selection kept; none -> a chat line (`No mail toon is set - name one in Who is
   who (/qms).`). The card said "apply that verdict" and did not cover the toon. A header `Mail to <toon>` carries
   its own toon; `Mail to ?` and the current toon are refused with a chat line.
3. **Mail candidates = `ns.db.roles` only** (bank first), not `ns.db.known`: the card says "built from
   `ns.db.roles`", and "no configured role" must disable the button. `Settings:Candidates()` also lists every known
   toon; adding those is a one-line change if you want it.
4. **Selection is pruned by the filter and cleared on close** (see above) — the card only said "survive Refresh()".
5. **Mouse-up vs drag-stop order is not documented**, so both orders settle the press once: a stale first version
   would have clicked the row after every drop (selection collapsing to whatever sat under the pooled widget).
   There is also a backstop: if the button is up and no `OnDragStop` came (a bag refresh re-laid the rows
   mid-drag), the ghost's `OnUpdate` settles the drop once via `IsMouseButtonDown`.
6. The 4px rule is in raw screen pixels (`GetCursorPosition`), so it feels the same at any UI scale.

## Evidence (all run from `tools/harness`; `NODE_PATH` = the scratch `luacheck/node_modules`; counts from this run)

    node check.js $REPO                                    14 ok, 0 failed   (Lua 5.1 parse)
    node run.js $REPO harness.lua                          PASS 50, FAIL 0
    node run.js $REPO harness.lua autocomplete.lua         PASS 87, FAIL 0
    node run.js $REPO harness.lua debug.lua                PASS 101, FAIL 0
    node run.js $REPO harness.lua mailmoney.lua            PASS 58, FAIL 0
    node run.js $REPO harness.lua ux1.lua                  PASS 149, FAIL 0   (QM-008 behaviour unchanged)
    node run.js $REPO harness.lua splitstack.lua           PASS 48, FAIL 0   (QM-004, same tree)
    node run.js $REPO harness.lua ux2.lua                  PASS 148, FAIL 0   (this card)
    bash mutate-ux2.sh <fresh-tag>                         28 of 28 mutants caught
    bash mutate-ux1.sh <fresh-tag>                         18 of 18 caught (mutant 10 re-pointed: the SetOverride line moved into ApplyVerdict)
    wow_lua_lint flavor forever  Main.lua 0 errors / 0 warnings / 13 notes; Debug.lua 0 / 0 / 3  (notes/lint-forever-qm009.txt)

`run.js` exits 0 even with FAIL lines: count `^FAIL`. The same files were run from both `tools/harness` and
`scratch/luacheck` (identical counts).

Card evidence -> `ux2.lua` scenario:

1. `ApplyVerdict` x3 = 3 `SetOverride` + 1 `Refresh` + 1 chat line; empty/nil = nothing, no error -> [1]
2. click / shift-range / ctrl-toggle sets; Refresh drops the vanished item and keeps the rest (pooled rows paint
   by item); Ctrl+A, header shift-click, filter, fold, mute, close -> [2]
3. bar appears/hides with the selection, label `N selected ->`, each button calls `ApplyVerdict` with its verdict
   (+ target from the dropdown), `Mail to v` disabled with a reason and a drop on it explained -> [3]
4. `OnDragStart` + `OnDragStop` with the mouse over a header applies to the whole selection; over nothing / a row /
   the filter box / the Muted header applies nothing; ghost 180x22 TOOLTIP under UIParent; cancel on leaving the
   window; <4px = one click in either event order; chip excluded; legacy `GetMouseFocus` path -> [4]
5. combat: buttons, chips, menu choices and drags are all inert, a drag in flight is cancelled, nothing throws,
   and everything works again afterwards -> [5]
6. the hint line, the old hint gone, `/qm debug` shows `selected=` and `drop=` -> [6]
7. the card's bank-alt case: 60 items, Ctrl+A, one Vendor click = 60 overrides, one Refresh, one chat line -> [7]

The harness stub hides every child when a parent hides and never re-shows it; the suite therefore never asserts
`IsShown()` on the bulk buttons or the hint (README says so).

## Not proven by the harness (real-client behaviour)

- That `GetMouseFoci()` still reports the frame under the cursor while a drag is held (the card's own design, and
  the usual drop-target trick, but unverified here). If a drop does nothing, `/qm debug` -> `drop=` says what was
  under the cursor.
- That `OnDragStart` fires on a row inside the scroll frame, and the engine's own movement threshold.
- That `Ctrl+A` reaches the window (it enables keyboard input with propagation on, and only swallows Ctrl+A).
- The drag ghost's look.

## In-game acceptance (the user's; the paste closes the card)

1. `/qm debug`, copy the `overrides` line (count before).
2. `/qm`, click a row, shift-click the 5th row, drag the group onto the **Vendor** header (or the Vendor button in
   the bar). The five rows should move in one redraw, one chat line `5 items -> vendor`.
3. `/qm debug` again: paste the `overrides` line (count after = before + 5 unless some were already overrides) and
   the `sections` block (`selected=5 drop=5 moved -> vendor via header vendor`).
4. Optional checks: Ctrl+A, then the `Keep` bar button; a drop outside the window must do nothing.

Known unvalidated: all of the above is harness-only until that paste arrives.

## Caveat carried over from QM-008 (not new)

For an item with a Keep N cap, `Judge:ApplyKeepCounts` rewrites the verdict after overrides, so moving it with a
bulk click prints the new verdict but the row can stay Keep/Mail. Same as the single chip; worth its own small card.

## Files (every changed file has a `.bak` under `backups/QM-009/`)

`src/UI/Main.lua`, `src/Logic/Debug.lua`, `src/Core/Core.lua` + `src/Quartermaster.toc` (version),
`tools/harness/harness.lua` (stub: `GetLeft/GetRight`, `Enable/Disable/IsEnabled`, handler args forwarded),
`tools/harness/README.md`, `tools/harness/mutate-ux1.sh`; new: `tools/harness/ux2.lua`,
`tools/harness/mutate-ux2.sh`, `notes/lint-forever-qm009.txt`, this note. `Debug.lua`, `Core.lua`, the toc and
`harness.lua` also carry QM-004 hunks from the same tree: commit them together, not split by card.


---

# Round 2 (2026-11-29 ~15:10): the file did not compile in the client

Review round 1 sent this card back: QM-009's logic was sound, but the 12:21 `UI/Main.lua` failed to load in the
Forever client (`Main.lua:2237: function at line 1824 has more than 60 upvalues`, Lua 5.1 cap
`LUAI_MAXUPVALUES = 60`) and `/qm` died. fengari is Lua 5.3 and has no such cap, so 148/0 could not see it.
This round folds QM-011's scope in (counter first, then the refactor).

## What was wrong with the tree

- The tree `UI/Main.lua` (13:33) was a hand "reconstruction": a duplicated 5-line tail (parse error) and two
  lost chat lines (ux2 [3] failed). Kept as `backups/QM-009/round2/Main.lua.tree-1333-broken`.
- Restored from `backups/QM-009/review/Main.lua.1221-reconstructed` (per-line majority vote over 28 + 18
  mutation copies; sha256 starts `b90a63e576b92513`). Its numbers reproduced before I touched it:
  check.js 14 ok, autocomplete 87/0, debug 101/0, mailmoney 58/0, ux1 149/0, ux2 148/0, splitstack 48/0,
  harness 50/0.

## Step 1 - the counter, and proof that it fails

`tools/harness/upvalues.js` (+ `upvalues-synth.lua`, wired into `check.js`): resolves each identifier to its
declaring variable; per function counts distinct enclosing-scope variables it or a nested closure uses (chunk
locals included, pass-through included); also the 200-active-locals cap. `check.js` first runs the known
answers in `upvalues-synth.lua` (ok60=60, bad61=61, outer/inner=3, shadowouter=1, shadowinner=2, globals=0,
method=0) and fails if they are not reproduced.

- On the 12:21 file: `FAIL UI\Main.lua (upvalues max=62/60 ...) :: function at line 1824 has 62 upvalues
  (upvalue #61 is 'Mail' first used on line 2237)` - the client's own line.
- Independent proof, a REAL Lua 5.1 compiler (`tools/harness/lua51compile.py`, lupa's bundled lua51,
  `loadstring` only): `Main.lua.1221-reconstructed:2237: function at line 1824 has more than 60 upvalues` -
  word for word the client's error. On `upvalues-synth.lua` it fails at `function at line 18` (bad61, 61
  upvalues) and not at line 12 (ok60, 60): the counter's boundary is the compiler's boundary.
- The counter breaks when it should: with the 61st reference removed from `bad61`, `check.js` prints
  `FAIL upvalue counter selftest :: bad61: want 61 got 60; the 61-upvalue probe did not FAIL` and exits 1.
- The PM drafts `scratch/luacheck/upvalues.js` and `upvalues2.js` print `max=0` on this file; kept as
  `backups/QM-009/round2/scratch-upvalues*.js.draft-false-green.bak`. `scratch/luacheck/upvalues.js` now holds
  the real counter.

## Step 2 - the refactor (no logic line changed)

`Main:Build` (62 upvalues) is now a ~65-line function that makes the frame and its scripts, then calls six parts
in the order the old function made the widgets (frame levels follow creation order):
`Main.BuildInput()` (Ctrl+A keys + drag watcher), `Main.BuildHeader()` (close, title, hint, summary),
`Main.BuildFilterRow(px)`, `Main.BuildList()` (scroll + empty state), `Main.BuildBulkBar(px)`,
`Main.BuildFooter(px)`. They hang on `Main`, not on file-level locals: **0 new chunk locals** (max active locals
stays 147 of 200), and `Main` was already an upvalue of Build.

`diff` against the 12:21 file is only: 6 `end` + `function Main.BuildX(...)` boundaries, the six calls, and the
old tail (`frame:Hide()`, `ns.EscClose`, `return frame`) moved up into Build. Every other line is byte-identical,
so the mutation sed patterns still apply. The set of global names read or written (and their counts) is
identical to the 12:21 file (`upvalues.js --globals`), so no `Build` local leaked into a global.

| function | upvalues before | after |
|---|---|---|
| `Main:Build` | **62** (limit 60) | 16 |
| largest in the file (`Render`, line 1576) | 34 | 34 |
| next ones (`RowAt` 29, `BuildBulkBar` 20, `Main.BuildFooter` 13...) | | all under the 40 target |

Highest count in any function of any shipped Lua file: 34 (`UI/Main.lua`). All 14 src files compile under real
Lua 5.1 (`compiled ok=14 FAIL=0`).

## Evidence on the final tree (version 0.14.3), copied from the real output

    check.js            14 ok, 0 failed; highest upvalue count in any function: 34 (limit 60, target 40)
    lua51compile.py     compiled ok=14 FAIL=0
    autocomplete.lua    PASS=87 FAIL=0
    debug.lua           PASS=101 FAIL=0
    mailmoney.lua       PASS=58 FAIL=0
    ux1.lua             PASS=149 FAIL=0
    ux2.lua             PASS=148 FAIL=0
    splitstack.lua      PASS=48 FAIL=0
    harness.lua         PASS=50 FAIL=0
    pricing.lua         PASS=26 FAIL=0
    mutate-ux2.sh q9r2  28 of 28 CAUGHT, each by a real `:: FAIL` line; 0 survived, 0 not applied, 0 syntax/load
    mutate-ux1.sh q8r2  18 of 18 CAUGHT, same
    wow_lua_lint forever (notes/lint-forever-qm009r2.txt): Main.lua 0 errors, 0 warnings, 13 notes (same 13)

Negative control (the thing that was missing): `runall.sh` against a scratch tree holding the 12:21 file prints
`13 ok, 1 failed ... 62` from check.js and `FAIL ... 2237: function at line 1824 has more than 60 upvalues` from
the real compiler - while all seven suites still say FAIL=0 on it. That is why the suites alone cannot gate a
deploy; `runall.sh` can.

`bash tools/harness/runall.sh` runs the whole set (check, real compile, the seven suites). `pricing.sh` the
pricing suite. `mutate-ux*.sh` count SYNTAX / LOAD FAILED as caught: run `check.js` first.

## Not changed / still owed

- The two chat lines the tree copy had lost are present (ux2 [3] passes).
- No behaviour changed, so the QM-009 deviations listed above (GetMouseFoci, Mail-to drop rules, selection prune)
  still stand.
- Nothing was run in the game client. The install still carries the 0.13.2 `Main.lua`; **do not copy the tree's
  `UI/Main.lua` anywhere until `check.js` and `lua51compile.py` (runall.sh) both pass on it** (they do now).
- In-game acceptance is still the user's paste (see above); the first thing to see is that `/qm` opens at all.

## Files changed this round (`.bak` under `backups/QM-009/round2/`)

`src/UI/Main.lua` (restored from the review copy, then the 6-part split), `src/Core/Core.lua` and
`src/Quartermaster.toc` (0.14.2 -> 0.14.3), `tools/harness/check.js`, `tools/harness/README.md`;
new: `tools/harness/upvalues.js`, `upvalues-synth.lua`, `lua51compile.py`, `runall.sh`, `pricing.sh`,
`notes/lint-forever-qm009r2.txt`. `notes/lint-forever.txt` was regenerated by `tools/mcp-lint.js` and put back
byte-for-byte from its backup (the PM's own tracked change is untouched).
