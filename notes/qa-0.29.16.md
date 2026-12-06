# QA release check

- head: a745744 0.29.16: every Diagnostics chat line carries the loaded version; the D
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.16/src/Facteur
- when: 2026-12-06 17:48:18

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6516 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=29 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.16 (floor 0.12.0), 29 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 21 scripts (FAST tier, SUBSET of 92 selected by changes since v0.29.15: the full sweep runs async), caught=148, survived=0, invalid=0

Every number above came from this tree at a745744.

VERDICT: GO (FAST tier: mutants selected by changes since v0.29.15; the full sweep must still run async)
