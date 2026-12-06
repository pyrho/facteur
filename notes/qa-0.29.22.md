# QA release check

- head: ccbbceb 0.29.22: an item NAME index, read-only foundation (QM-122)
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.22/src/Facteur
- when: 2026-12-06 21:00:04

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6808 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=30 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.22 (floor 0.12.0), 30 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 25 scripts (FAST tier, SUBSET of 98 selected by changes since v0.29.20: the full sweep runs async), caught=168, survived=0, invalid=0

Every number above came from this tree at ccbbceb.

VERDICT: GO (FAST tier: mutants selected by changes since v0.29.20; the full sweep must still run async)
