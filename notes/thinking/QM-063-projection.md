# QM-063 (time to target) — least squares on the real timestamps, honest about samples

Card: t_2993e6a8, "compute a projection of the time it will take to reach the target based on
historical data and display it in the gold graph".

**Numbering collision, first:** `notes/thinking/QM-063.md` and `tools/harness/mutate-qm063.py`
already belong to the PREVIOUS card (t_6ef1d326, the GOLD page's physical-pixel text, shipped in
0.26.6). This card re-uses the QM-063 label. To keep both records, this file is
`QM-063-projection.md` and its mutant sweep is `tools/harness/mutate-goldprojection.py` — nothing
of the text card's evidence was overwritten.

- 03:2x oriented: HEAD `21d0b31` = 0.26.6, tree clean except `notes/`. Baseline gate
  `countall.sh "C:/Users/black/wow-addons/quartermaster/src/Facteur"` -> **3603 ok / 0 fail**.
  Backups taken before any src write: `backups/QM-063-projection/{Gold,GoldGraph}.lua.bak`
  (+ the two harness scripts), sha256 of each `.bak` equal to the file it was copied from
  (`Gold.lua` 41b3328b…, `GoldGraph.lua` ea96a303…).
- 03:3x **the fit** (`Logic/Gold.lua`, after `Gold.History`): `Gold.Projection(range, now)` runs
  least squares of `total` on `x = (t - t_oldest)/3600` — hours since the OLDEST sample, so the
  sums never touch epoch-sized numbers and the fit is exact for the fixtures. Never the bucket
  index: `Gold.History` returns only sampled rows, so an hour with no sample simply is not in the
  fit (an absent hour is not 0 gold). Constants exported for the suite and /fac debug:
  `PROJ_MIN_SAMPLES = 3`, `PROJ_MIN_SPAN = 6h`, `PROJ_NOISE = 100` copper/day/character,
  `PROJ_YEAR = 365d`.
- 03:3x **the noise floor is a boundary, not an interval**: the card wants 2c over 3 days FLAT
  (test 7) and 1s/day READY with a huge ETA (test 8), i.e. exactly ON the floor must be usable.
  So the test is `rate >= noise - 1e-6` -> ready / `rate <= -(noise - 1e-6)` -> falling, and the
  floor itself is `1 silver x the newest sample's char count`. The `1e-6` guards the float
  round-trip of a 100-copper/day slope (300 copper over 259200 s), which otherwise lands a hair
  under 100 and reads "flat".
- 03:4x **the text** (`UI/GoldGraph.ProjectionText(proj, target)`) is pure and separate from the
  drawing, so the words are testable without a page: `to 20g: ~8 days  ·  +1g/day  (rough, linear,
  3 samples over 2d)`. `~` on every numeric ETA, the word "rough" under five samples, days above
  2d / hours below, "under an hour" under 3600 s, and "over a year" past 365 days with NO tilde
  (a bound is not an estimate). "falling - 1g/day" prints the drop's magnitude.
- 03:4x **where the line lives**: right-aligned in the footer band at the stats' baseline
  (`BOTTOMRIGHT`, y=7), meta role (7 physical px through the file's `FS`), so no row is added —
  `PLOT_H` (283), `DET_H` (114) and `FOOT_H` (24) are untouched and the goldgraph suite's
  "no layout growth" check stays green. Measured with the stub's own metric model for a six-toon
  six-figure account: stats 223.3 px + projection 277.2 px in a 598 px row (98 px of slack);
  the suite pins that fit.
- 03:5x **recomputed, never cached**: `GoldGraph.Model(range, now)` calls `Gold.Projection` on
  every build and `Paint` calls `DrawProjection(model)`, so range click / new sample / theme
  repaint / UI-scale path all rewrite the same string. No value is stored in `S`. Info() gained
  `projectionState`, `projectionEta`, `projectionText` for the suite (and any future /fac debug
  line) — read-only.
- 03:5x **no line on the plot**, on purpose. The card allows one only for range `all` with >= 5
  samples; the dotted target rule already owns that space and a second dashed line at 5 samples
  would be decoration. Proposed in the handoff instead: a 1px accent at .18 alpha from the last
  sample to the target's own y, drawn ONLY on `all` + >= 5 samples + a `ready` state — one more
  `S.dashes`-style pool, no new scale.
- 03:6x **evidence**: `tools/harness/goldprojection.lua`, 68 checks, 0 FAIL
  (`scratch/qm063proj-suite.txt`). Gate `countall.sh` on the tree: **TOTAL ok=3671 fail=0**
  (3603 + 68; `scratch/qm063proj-gate.txt`), `check.js` 22 ok / highest upvalue 39 (Main.lua,
  unchanged; GoldGraph 28 -> 30, Gold 4), `compile51.sh` ok=22 FAIL=0 (real Lua 5.1 — the
  `-1e-6`/`floor+0.5` arithmetic and `("%d days"):format` all compile).
- 03:6x **mutants** (`python tools/harness/mutate-goldprojection.py`): 7 aimed, **7 caught, 0
  survived, 0 invalid** (`scratch/qm063proj-mutants.txt`) — P1 index fit (240,000/day instead of
  19,549.02), P2 no sample/span guard (2 samples -> ready), P3 sign error (rising -> falling),
  P4 floor removed (flat -> "over a year"), P5 ETA text cached (7d survives the switch to all),
  P6 line drawn with no target ("to 0c: …"), P7 a second dashed line on the plot (caught by the
  texture A/B: 185 vs 184). Two traps recorded rather than counted: P3 first crashed the suite on
  a nil ETA (`proj.etaSeconds / DAY`), which reads as "did not run", so the suite now divides
  through a `days()` helper and a nil is a FAIL line; and the plot check first compared two draws
  on ONE page, where a texture created once is never destroyed and the counts cancelled — it is
  now an A/B on two fresh pages (one with `ProjectionText` forced to nil).
- 03:6x no deploy, no commit, no tag, no version bump (tree stays 0.26.6, HEAD `21d0b31`);
  `Logic/Transfers.lua` untouched, `Logic/Debug.lua` untouched (the debug line was a tempting
  third hot file — it is not in this card). Files changed: `Logic/Gold.lua`,
  `UI/GoldGraph.lua`, `tools/harness/{goldprojection.lua,mutate-goldprojection.py,README.md,
  countall.sh,runall.sh}`.
