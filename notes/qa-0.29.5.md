# QA release check

- head: f6de71f harness: re-aim mutate-qm107.py at the renumbered prices.lua block ([8
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.5/src/Facteur
- when: 2026-12-06 03:01:31

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6024 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=27 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.5 (floor 0.12.0), 27 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 80 scripts, caught=475, survived=0, invalid=0

Every number above came from this tree at f6de71f.

VERDICT: GO
