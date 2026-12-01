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
- fengari runs 5.3, WoW runs 5.1: number formatting differs (`100` vs `100.0`), so UI text must
  not rely on `tostring(float)`.
