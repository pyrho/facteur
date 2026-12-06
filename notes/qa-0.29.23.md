# QA release check

- head: c264d0d 0.29.23: re-aim mutate-orderscopy M9 and mutate-qm121 MA/ME (QM-123 re
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.23/src/Facteur
- when: 2026-12-06 21:36:45

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6865 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=30 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.23 (floor 0.12.0), 30 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 12 scripts (FAST tier, SUBSET of 99 selected by changes since v0.29.22: the full sweep runs async), caught=67, survived=0, invalid=0

Every number above came from this tree at c264d0d.

VERDICT: GO (FAST tier: mutants selected by changes since v0.29.22; the full sweep must still run async)
