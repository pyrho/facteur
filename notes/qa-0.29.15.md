# QA release check

- head: 67fcf3c Merge branch 'harness/fast-gate' into rel/0.29.15
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.15/src/Facteur
- when: 2026-12-06 17:22:45

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6490 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=29 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.15 (floor 0.12.0), 29 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 7 scripts (FAST tier, SUBSET of 91 selected by changes since v0.29.14: the full sweep runs async), caught=35, survived=0, invalid=0

Every number above came from this tree at 67fcf3c.

VERDICT: GO (FAST tier: mutants selected by changes since v0.29.14; the full sweep must still run async)
