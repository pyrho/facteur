# QA release check

- head: f8e48b0 0.29.4: the vendor panel rows fit their text
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.4/src/Facteur
- when: 2026-12-06 01:43:45

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6025 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=27 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.4 (floor 0.12.0), 27 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 79 scripts, caught=470, survived=0, invalid=0

Every number above came from this tree at f8e48b0.

VERDICT: GO
