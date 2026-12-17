# QM-253 evidence — a mutant run must reach its suite's end line (all 129 runners)

Base: `main` @ `75aef5c` (0.29.49 + QM-252), 2026-12-17. Branch `wt/QM-253`, worktree
`.worktrees/t_918b0af8`. Harness only: no `src/Facteur`, no release note, no version bump,
no tag, push, merge or deploy. Version pair untouched: `Facteur.toc` 0.29.49 / `ns.version`
0.29.49 (toccheck below).

## 1. Inventory — the registered set, not a guess

`mutations.sh`'s `SCRIPTS` array is the sweep's only list: **129 registered scripts**
(140 `mutate-*.py` exist; the 11 unregistered ones are pre-QM-062 legacy stubs the sweep
already reports as outside it).

| class | count | what it is |
|---|---|---|
| already guarded by QM-252 | **7** | qm061/070/071/213/233/238/241 — inline `END` check, untouched here |
| wired by this card | **121** | 98 through the shared runner (`return mutguard.guard_out(proc)`), 21 through their own composition line (`x = mutguard.guard_out(p)`), 2 (qm195/196) by hand because they run TWO suites per mutant and one suite's PASS lines would mask the other's death |
| no suite run at all | **1** | `mutate-versionpair.py` — .toc/Core version pair via toccheck; nothing to truncate |

Two scripts that DO run a suite are exceptions for the fixture's mutant-level assertion:
`mutate-qm047.py` (`toc-savedvars` reads toccheck) and `mutate-qm056.py` (M2 adds a Media
line the toccheck reads). Their non-suite mutant is named in `test-mutguard.py`
(`NON_SUITE_MUTANTS`) with its allowed SURVIVED count = 1, so a new non-suite mutant cannot
slip in unnamed. `mutate-qm059.py` runs its suite only for the baseline (its mutants are a
.toc Media line), so it is skipped as `NO_SUITE` too; the guard lines it carries are inert.

Suite end-line formats the guard must know (all derived from the suite files themselves by
`mutguard.self_check()`, which refuses an unlisted one):

```
N passed, M failure(s)          ctafit, ahpanel, ux1..ux4, qm2xx (most)
N passed, M failed              qm016, syndicator
orders: / orders-recipe: / orders-auctionator: N passed, M failed
qm102: / qm183: N PASS, M FAIL  == upgrade.lua / upgrade_pawn.lua :: N PASS / M FAIL ==
disenchant: N checks, M failed  itemindex: checks_ok=N fail=M   qm014: qm014: N FAIL
rules-diff: N passed, M failed (K checks)        N failure(s)   harness.lua / autocomplete legacy
```

## 2. What changed

- **`tools/harness/mutguard.py` (new)** — one guard for every runner.
  `complete(out)` = the suite printed one of its end-of-suite summaries **and no PASS/FAIL
  line followed it**. Trailing lines are allowed (`RUN error: <suite> failures: N` is run.js's
  line AFTER a suite that finished and failed on its own FAILs — treating that as truncation
  would call every CAUGHT run invalid). `guard(out)` returns a complete run **byte for byte
  unchanged**; a truncated one becomes ONE `RUN error: QM-253 truncated run: <suite> stopped
  before its end line (discarded N PASS / M FAIL) -- run.js said: <error>`.
  `guard_out(proc)` does that for a `CompletedProcess` and reads the suite off the argv.
  `self_check()` and `summary_sample()` keep the format table honest.
- **Why it drops the PASS lines** (a decision, not a convenience): the runner's own
  `not passes and not fails -> INVALID` branch is the classification every script already
  has, and the lines it drops are exactly the evidence that must not count. A crash that
  printed a few FAILs first cannot read as CAUGHT either, because the needle test never sees
  them. No verdict string, needle or threshold in any runner was changed.
- **`mutate-stock.py`, `mutate-qm184.py`, `mutate-qm214.py`** had NO no-evidence branch:
  `0 PASS / 0 FAIL` fell through to `SURVIVED` (and stock/qm184 counted it as `invalid`, so
  it exited 1 for the wrong reason, under the wrong word). Each gained
  `elif not ps and not fs: INVALID ...` (qm192 already had that shape).
- **`mutate-qm056.py` / `mutate-qm059.py`**: the guard is on their SUITE calls only. Their
  `run_toccheck` composition is back to `res.stdout + res.stderr` — a toccheck has no end
  line, and guarding it turned "cannot load" into a QM-253 marker (found by the fixture).
- **Headers**: every registered runner's docstring now states the truncation rule. The 17
  headers carrying the stale `INVALID = the suite never ran (no PASS/FAIL), or the pattern is
  not in the file EXACTLY ONCE` block were rewritten in place — including the four QM-252
  headers this card names (qm213, qm233, qm238, qm241) — 104 more got the QM-253 paragraph
  appended, 8 already had it.
- **`tools/harness/test-mutguard.py` (new)** — the reproducible fixture (below). 14 s.

## 3. The fixture: 127 runners driven, 127 refuse truncation

`python3 tools/harness/test-mutguard.py` drives **every registered runner in-process** with
`subprocess.run` replaced by a canned runner, twice:

* **complete** — every run.js call answers a PASS line plus the suite's own summary (read out
  of the suite file). Property asserted: the guard never fires (`QM-253` absent), nothing is
  CAUGHT, and mutants still score SURVIVED. Pre-existing INVALID verdicts from stale patterns
  (other cards' business) are not asserted.
* **truncated** — the baseline still answers complete; every MUTANT run answers PASS lines and
  no summary (the QM-252 shape). Property asserted: no CAUGHT, at least one INVALID-class
  verdict, and SURVIVED only from the named non-suite mutants.

COMPLETE vs TRUNCATED is decided by WHAT the call is handed, never by a call counter: a
runner with no baseline run (qm062) would otherwise score its first mutant as a baseline.
Signals: the addon tree hashed against `QM_SRC`; every `.lua` argv path compared with the
shipped file (a mutated `harness.lua` copy is a mutant run even on the first call); and, for a
mutant that changes neither, the runner's own already-printed verdict.

```
scripts: 127 run, 127 ok, 0 FAIL; mutguard unit checks: 0 problem(s)
```

(2 named skips: `mutate-versionpair.py`, `mutate-qm059.py` — no suite run.)

Unit checks in the same file: `self_check()` clean over every suite on disk; a green run and a
run that failed on its own FAILs are COMPLETE (`9 passed, 1 failure(s)` + `RUN error: ctafit
failures: 1`); a truncated run and a run with a PASS line after its summary are NOT;
`guard()` is byte-identical on a complete run and names QM-253, the suite and the error on a
truncated one.

## 4. Real-run proof (a suite that really dies mid-file)

Both use a scratch copy of the harness whose suite errors when the mutant's own tree carries
its marker — the suite dies AFTER printing its checks, exactly the QM-252 window.

**qm243 (a shared-runner script, 3 mutants):**

```
baseline qm243.lua  : 31 PASS / 0 FAIL
CAUGHT   MA ... 27 PASS / 4 FAIL -- FAIL  [3] OnEnter lifts the window to 1.00 ...
CAUGHT   MB ... 28 PASS / 3 FAIL -- FAIL  [4] a save with fade = 0.2 reads 1.00 ...
INVALID  MC  the bank panel registers itself after its build ... -- the suite did not run (SUITE-DID-NOT-RUN)
         RUN error: QM-253 truncated run: qm243.lua stopped before its end line
         (discarded 26 PASS / 3 FAIL) -- run.js said: ... simulated truncation ...
caught=2 survived=0 invalid=1 of 3
```

**mutate-stock.py (one of the three classifiers this card branched):**

```
baseline: 146 PASS / 0 FAIL
INVALID fallback: the suite did not run (0 PASS / 0 FAIL) RUN error: QM-253 truncated run:
        stockux.lua stopped before its end line (discarded 138 PASS / 8 FAIL) ...
CAUGHT scope: FAIL  [4b] ...the row is gone even though everyone needs 20 of it  :: row=table minPerToon=nil
CAUGHT preserve: FAIL  [4b] ...his personal hold is gone, the order and recipe fields survive  :: ...
caught=2 survived=0 invalid=1 of 3
```

Note the two discarded-FAIL counts (3 and 8): before QM-253 both of these runs read SURVIVED,
and any FAIL in them could have been mistaken for the needle. The FAIL check is second, by
design — QM-252's ordering.

## 5. Representative sweep (complete output must score exactly as before)

`bash tools/harness/mutations.sh mutate-qm243.py mutate-stock.py mutate-qm214.py
mutate-qm184.py mutate-qm020f.py mutate-qm056.py mutate-qm195.py` (3 m 23 s, 8-way):

```
ok    mutate-qm243.py            caught=3 survived=0 invalid=0 of 3  (29s)
ok    mutate-stock.py            caught=3 survived=0 invalid=0 of 3  (61s)
ok    mutate-qm214.py            caught=6 survived=0 invalid=0 of 6  (107s)
ok    mutate-qm184.py            caught=2 survived=0 invalid=1 of 3  (203s)
ok    mutate-qm020f.py           caught=1 survived=0 invalid=0 of 1  (16s)
ok    mutate-qm056.py            caught=4 survived=0 invalid=0 of 4  (30s)
ok    mutate-qm195.py            caught=5 survived=0 invalid=0 of 5  (131s)
mutations: 7 scripts, caught=24, survived=0, invalid=1 -- FAIL
```

**The one INVALID is a real new red, not a regression in this diff.** `mutate-qm184.py`'s
`purchase` mutant injects `C_AuctionHouse.StartCommoditiesPurchase(itemID, plan.units)` and
the harness stub does not define it, so ahpanel dies at `UI/Auction.lua:2167: attempt to call
a nil value (field 'StartCommoditiesPurchase')` after 573 PASS / 7 FAIL. Reproduced by hand on
a clean copy (same line, same counts). Before QM-253 that run read **CAUGHT** — one of its 7
pre-crash FAILs carries the needle `[13] ...the one press lives in the panel, and it is the
only one` — i.e. the gate was counting a crash's side effect as a catch, with the rest of the
suite unrun. The fix is a stub (`C_AuctionHouse.StartCommoditiesPurchase` in `ahpanel.lua`),
which belongs to a card of its own; this card only makes the truncation visible.

## 6. Static gates (worktree `src/Facteur`, unchanged)

```
NODE_PATH=… node tools/harness/check.js …/src/Facteur    36 ok, 0 failed; highest upvalue 40
bash tools/harness/compile51.sh …/src/Facteur            compiled ok=36 FAIL=0
bash tools/harness/toccheck.sh …/src/Facteur             OK version pair 0.29.49, 36 files
```

No full mutation sweep and no `countall.sh` were run (the card forbids both).

## 7. Not proven / open for the PM

1. The `qm184 purchase` red above (needs a stub; new card).
2. `test-mutguard.py` is not wired into any gate. It costs 14 s and would make the truncation
   rule part of the release gate; that is a PM call (`qa-release.sh` / `mutations.sh`), not
   this card's.
3. The 7 QM-252 scripts keep their inline END check rather than the shared guard (card says
   exclude them). The fixture still drives them and asserts the same property, so the two
   mechanisms are proven to agree on truncated input.
4. The guard cannot see a run killed by the OS *before* `.wait()` returns any output on a
   platform where the pipe is truncated by the kill itself; the fixture proves the
   classifier side (no end line -> INVALID), the real-run proofs prove the pipe side for a
   Lua error. A V8 OOM abort was not reproduced here.

## 8. Review round 2 — the multi-suite masking fix (blocking finding closed)

The round-1 review found one blocking defect and it was real: `mutguard.complete()` answers
`(ok, detail)`, so `if not mutguard.complete(text):` is dead code (a tuple is always truthy).
`mutate-qm195.py:111` and `mutate-qm196.py:149` both tested the tuple, so their `cut` list never
filled and the `if cuts:` INVALID branch they exist for could never fire.

### What changed

| file | change |
|---|---|
| `tools/harness/mutguard.py` | new `is_complete(out)` = the boolean half of `complete()`, documented as the ONLY reader a runner may call |
| `tools/harness/mutate-qm195.py` | `complete(text)` -> `is_complete(text)`; header documents the multi-suite rule |
| `tools/harness/mutate-qm196.py` | same fix; header documents the cut list |
| `tools/harness/test-mutguard.py` | NEW one-suite case; NEW `run_groups()` attribution; NEW static rule `bare_complete_calls()` |

The fixture now derives, from markers each faked `run.js` call writes into the runner's own
capture, which suites THAT mutant ran. A run with one suite dead and another complete is the
masking case: the healthy suite's PASS lines keep `if not passes` from firing, so only an explicit
read of the dead suite can make the run INVALID. Only `mutate-qm195.py` has such runs (its
`SUITES` list is `syndicator.lua` + `stockux.lua`); every other registered runner runs one suite
per mutant, so it is not held to a case it cannot have. A first draft grouped by verdict LINE and
wrongly flagged 15 runners whose verdict dialect puts the name first (`qm037`: `ux1 <verdict>`);
grouping by contiguous call block removed all 15 — they were an artefact, not defects.

### Red before green (the new case is discriminating)

Fixture run against the UNFIXED runners (only `test-mutguard.py`'s new case added):

```
FAIL  mutguard :: mutate-qm195.py:111 reads mutguard.complete() directly …
FAIL  mutguard :: mutate-qm196.py:149 reads mutguard.complete() directly …
FAIL  mutate-qm195.py  only stockux.lua truncated still scored SURVIVED (5, allowed 0); only syndicator.lua truncated still scored SURVIVED (5, allowed 0)
scripts: 2 run, 1 ok, 1 FAIL; mutguard unit checks: 2 problem(s)
```

`mutate-qm196.py` stayed green there because it has ONE suite: truncating it drops every PASS
line, so its `if not passes` branch fires. Its dead guard is the same defect and is fixed, but it
is not observable through the masking case. (The round-1 review reported 8/8 SURVIVED for qm196
with its own canned subprocess; with that runner's real control flow — `guard_out` replaces a
truncated run with one `RUN error:` line — the single-suite shape reads INVALID.)

### Falsification on the fixed tree (scratch harness copies, `src` symlinked)

1. revert `mutate-qm195.py` to `mutguard.complete(text)` -> **FAIL**: `a run with stockux.lua dead
   and syndicator.lua complete still scored SURVIVED`, x10 over the two selective passes, plus the
   static problem.
2. `mutate-qm195.py` with `complete(text)[0]` -> behavioural case **green** (the fix is correct),
   static rule **red**: `[0]` is refused as an idiom so the trap cannot return. The lint is a lint,
   not a behaviour pin — stated here so nobody reads a red as a bug.
3. (round 1, unchanged) reverting the guard in `mutate-qm243.py`, `mutate-stock.py` and
   `mutate-qm037.py` each turns the fixture red.

### Green after the fix

```
python3 tools/harness/test-mutguard.py
scripts: 127 run, 127 ok, 0 FAIL; mutguard unit checks: 0 problem(s)
ok    mutate-qm195.py  complete: PASS  truncated: 10/12 INVALID; one-suite: stockux.lua, syndicator.lua INVALID
```

Real runs (real node, real suites, 6 min of wall time):

```
python3 tools/harness/mutate-qm195.py   baseline 218 PASS / 0 FAIL
  CAUGHT apifail0 / nochars0 / absent0 / norecordnil / ui0
  caught=5 survived=0 invalid=0 of 5                          (2m03)
python3 tools/harness/mutate-qm196.py   baseline 260 PASS / 0 FAIL
  CAUGHT floorfrommin / floorfromstar / heldunknown0 / secondbook / mailgates / perstack / selfmail
  INVALID autofill: mailmoney.lua stopped before its end line (nothing scoreable)
  caught=7 survived=0 invalid=1 of 8                          (3m31)
bash tools/harness/mutations.sh mutate-qm243.py mutate-qm037.py
  qm243 caught=3 survived=0 invalid=0 (22s) | qm037 caught=4 survived=0 invalid=0 (65s)
  mutations: caught=7, survived=0, invalid=0
```

Static gates (worktree src): `check.js` 36 ok / 0 failed (max upvalue 40), `compile51.sh`
`compiled ok=36 FAIL=0`, `toccheck.sh` OK version pair 0.29.49, 36 files. `py_compile` clean on
the four changed python files.

### NEW red exposed, pre-existing, NOT fixed here (same class as QM-254)

`mutate-qm196.py autofill` reads **INVALID** where main read **CAUGHT**. Reproduced directly: the
mutation inserts `ns.Mail.Fill({...})` in the scan path and `mailmoney.lua` prints its needle FAIL
(`[45] ...the scan itself mails nothing (one click, one fill)`) and then dies at
`Logic/Mail.lua:409: attempt to index a nil value (local 'delivery')` — the mutation calls `Fill`
without the delivery context it needs. The old runner scored that pre-crash FAIL as CAUGHT; the
guard now classifies the unfinished run as INVALID, which is correct. The defect is the mutation's
applicability (own card), not the guard. Until it is re-aimed the sweep reads `invalid=1` for this
script, exactly like `qm184 purchase`.

### Not proven

- A V8 out-of-memory abort (same as round 1): a Lua error inside a check is proven end to end.
- `test-mutguard.py` is still not wired into `qa-release.sh` / `mutations.sh` (PM call, 14 s).
- The 7 QM-252 runners keep their inline end-line check (card says exclude them); the fixture
  still drives them and they pass the same assertions.

## Round 3 (review round 2 -> changes_requested): header attribution is now true per file

Round 2 pasted one header sentence into all 129 runners and it credited `mutguard.guard_out()` in
**8 files that never import mutguard**: the seven that enforce the rule with their own inline
`END` regex (`mutate-qm061/070/071/213/233/238/241.py`) and `mutate-versionpair.py`, which runs no
harness suite at all (it edits the version lines and drives `toccheck.sh`). The same false credit sat
in the four rewritten `INVALID` blocks (qm213:26, qm233:20, qm238:21, qm241:18 — "a truncated run --
mutguard.py"). A reader who greps `guard_out` in those files finds nothing; the plausible next card
then deletes the inline `END` on the belief the shared guard covers it, reopening QM-253's hole.

**Fix (docstrings only, no code/fixture/mutguard change).** The rule paragraph's first four lines stay
identical in every runner — the rule is the same everywhere. Only the "who enforces it" sentence now
names the real mechanism, in three variants:

| Class | Files | Header now says |
|---|---|---|
| imports `mutguard` | 121 | `mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and tools/harness/test-mutguard.py proves it for every registered runner.` (unchanged) |
| own inline `END` regex | 7 | "This runner enforces the rule itself: the QM-252 `END` regex below refuses a truncated run. It imports no mutguard; tools/harness/test-mutguard.py still drives this file's real code and proves the behaviour." |
| runs no suite | 1 (`mutate-versionpair.py`) | "This runner runs no harness suite -- it edits the version lines and drives toccheck.sh -- so there is no suite summary to reach. It imports no mutguard; tools/harness/test-mutguard.py skips it and proves the rule for every runner that does run one." |

The four `INVALID` blocks now read "summary (a truncated run: this runner's own END check, below)".

**Re-verified after the edit** (`grep` over `tools/harness/mutate-*.py`):

```
files carrying the guard_out sentence but NOT importing mutguard : 0
files importing mutguard but NOT carrying the sentence           : 0
"mutguard.py" left in a non-importing file's INVALID block       : 0
  (the only remaining hits in those 8 files are the words
   "tools/harness/test-mutguard.py", which name the fixture, not the guard)
files carrying the sentence                                      : 121
```

Gates: `test-mutguard.py` **127 run, 127 ok, 0 FAIL; mutguard unit checks: 0 problem(s)** (the
fixture drives the seven edited inline runners too, so the docstring edits are proven not to have
broken a load); `check.js` 36 ok / 0 failed (max upvalue 40); `compile51.sh` `compiled ok=36
FAIL=0`; `toccheck.sh` OK, version pair 0.29.49, 36 files; `py_compile` clean on all 8 changed files.

**Not done, deliberately:** a doc-consistency lint in `test-mutguard.py` ("a header naming
`guard_out` must come from a file that imports mutguard") — the round-3 instruction was no fixture
change. Filed as a PM call in the handoff, 10 lines if he wants it.
