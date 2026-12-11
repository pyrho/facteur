# QM sweep — full sweep animadversion (task t_0e9009f0)

- 08:02 read the failed report + repo: the red is the ANCHOR guard, not a mutant.
  `mutations.sh check_anchors` greps `\bMain\.Build\b`; mutate-qm211.py's header
  names `Main.Build`, but the window builder has been a COLON method since 0.26.0
  (3f741ab, 2026-11-30): `function Main:Build()` at UI/Main.lua:3242. Grep of the
  committed tree at 6d39ccf (QM-211's own commit) already matched 0 times — the
  header was dead on arrival and QM-211 was only ever verified by running the
  script directly (`python3 tools/harness/mutate-qm211.py`), which skips the
  anchor guard. The full sweep had not run since 03:00 (before QM-211 at 04:28),
  so this is the first sweep to read that header.
- 08:03 the mutants themselves are fine: both patch strings exist exactly once in
  the live tree (ONSHOW tail inside `Main:Build`, and the `b:SetPoint(...bx, by)`
  anchor in BuildCollapseButton). So the fix is the header, not the mutants.
- 08:04 re-aimed the header to `Main.BuildCollapseButton, Main.HideCollapse,
  Main.ShowCollapse, Main:Build` — colon symbol, plus ShowCollapse which the M1
  mutant actually flips. Gate kit = PM work, no card.
- 08:07 `bash tools/harness/mutations.sh mutate-qm211.py` -> anchors pass,
  caught=2 survived=0 invalid=0 (33s). Red cleared on that script.
- 08:07 launched the FULL sweep (111 scripts) on main 5b01de7, tree clean apart
  from this header line; log scratch/sweep-0e9009f0.log.
- 08:49 FULL SWEEP GREEN: 111 scripts, caught=564 survived=0 invalid=0, exit 0,
  2187s. No FAIL/skip/INVALID line anywhere in the log.
- 08:50 caveat found: HEAD moved mid-run (3becf43 "Release Facteur 0.29.36" at
  08:34) -- src diff is version strings only (Core/Core.lua ns.version,
  Facteur.toc ## Version). Re-ran the fast tier on the released bytes:
  `mutations.sh --changed 5b01de7` -> 6 scripts / 25 mutants, caught=25
  survived=0 invalid=0. So the going-forward tree is shown green too, not only
  the pre-bump one.
- 08:52 rule for the next sweep: a version-bump commit landing mid-sweep does
  NOT invalidate the tally (no mutant anchors a version string except
  mutate-versionpair, which the fast tier re-proved), but it must be said in
  the report -- "green at <sha>" is a claim about one tree.
