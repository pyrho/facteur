# QA release check

- head: 4329201 0.29.21: a scan spinner on the AH panel (QM-141)
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.21/src/Facteur
- when: 2026-12-06 20:52:27

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6733 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=29 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.21 (floor 0.12.0), 29 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 24 scripts (FAST tier, SUBSET of 97 selected by changes since v0.29.20: the full sweep runs async), caught=160, survived=0, invalid=0

Every number above came from this tree at 4329201.

VERDICT: GO (FAST tier: mutants selected by changes since v0.29.20; the full sweep must still run async)
