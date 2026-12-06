# QA release check

- head: 5c38995 0.29.20: the AH panel rows lose the AH chip (QM-142)
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.20/src/Facteur
- when: 2026-12-06 19:41:57

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6686 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=29 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.20 (floor 0.12.0), 29 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 10 scripts (FAST tier, SUBSET of 96 selected by changes since v0.29.19: the full sweep runs async), caught=51, survived=0, invalid=0

Every number above came from this tree at 5c38995.

VERDICT: GO (FAST tier: mutants selected by changes since v0.29.19; the full sweep must still run async)
