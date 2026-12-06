# QA release check

- head: bb169c6 0.29.14: the own-auction log records a sold auction as sold, from the 
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.14/src/Facteur
- when: 2026-12-06 16:08:13

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6468 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=29 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.14 (floor 0.12.0), 29 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 90 scripts, caught=551, survived=0, invalid=0

Every number above came from this tree at bb169c6.

VERDICT: GO
