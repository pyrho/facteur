# QA release check

- head: 01a5b44 0.29.17: re-aim mutate-qm094 ME at Decide() (QM-139 moved the side cho
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.17/src/Facteur
- when: 2026-12-06 18:40:04

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6537 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=29 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.17 (floor 0.12.0), 29 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 17 scripts (FAST tier, SUBSET of 93 selected by changes since v0.29.16: the full sweep runs async), caught=110, survived=0, invalid=0

Every number above came from this tree at 01a5b44.

VERDICT: GO (FAST tier: mutants selected by changes since v0.29.16; the full sweep must still run async)
