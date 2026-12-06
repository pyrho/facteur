# QA release check

- head: 8706ac0 0.29.9: the own-auction log names a nameless post later and closes it 
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.9/src/Facteur
- when: 2026-12-06 11:50:06

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6249 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=28 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.9 (floor 0.12.0), 28 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 85 scripts, caught=505, survived=0, invalid=0 -- FAIL

Every number above came from this tree at 8706ac0.

VERDICT: GO
