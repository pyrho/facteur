# QA release check

- head: 937f8fa 0.29.18: the Orders page layout (QM-140)
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.18/src/Facteur
- when: 2026-12-06 19:00:08

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6640 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=29 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.18 (floor 0.12.0), 29 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 11 scripts (FAST tier, SUBSET of 94 selected by changes since v0.29.17: the full sweep runs async), caught=60, survived=0, invalid=0

Every number above came from this tree at 937f8fa.

VERDICT: GO (FAST tier: mutants selected by changes since v0.29.17; the full sweep must still run async)
