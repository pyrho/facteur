# QA release check

- head: 8e95211 0.29.6: the market recorder (scan history + your own auction log), off
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.6/src/Facteur
- when: 2026-12-06 10:16:37

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6174 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=28 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.6 (floor 0.12.0), 28 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 82 scripts, caught=492, survived=0, invalid=0

Every number above came from this tree at 8e95211.

VERDICT: GO
