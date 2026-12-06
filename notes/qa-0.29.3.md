# QA release check

- head: 7ea6e85 0.29.3: the AH panel rows fit their text, and the + ORDER popup picks 
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.3/src/Facteur
- when: 2026-12-06 01:13:44

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=5866 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=27 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.3 (floor 0.12.0), 27 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 78 scripts, caught=464, survived=0, invalid=0

Every number above came from this tree at 7ea6e85.

VERDICT: GO
