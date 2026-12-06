# QA release check

- head: 812d849 0.29.19: Posting reads the real Judge row through one normaliser (QM-1
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.19/src/Facteur
- when: 2026-12-06 19:15:52

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6657 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=29 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.19 (floor 0.12.0), 29 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 9 scripts (FAST tier, SUBSET of 95 selected by changes since v0.29.18: the full sweep runs async), caught=47, survived=0, invalid=0

Every number above came from this tree at 812d849.

VERDICT: GO (FAST tier: mutants selected by changes since v0.29.18; the full sweep must still run async)
