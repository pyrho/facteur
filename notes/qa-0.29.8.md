# QA release check

- head: 635a5aa harness: re-aim mutate-qm109.py at the renamed shortfall check (-34 ->
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.8/src/Facteur
- when: 2026-12-06 11:49:22

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6228 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=28 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.8 (floor 0.12.0), 28 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 84 scripts, caught=505, survived=0, invalid=0

Every number above came from this tree at 635a5aa.

VERDICT: GO
