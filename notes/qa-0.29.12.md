# QA release check

- head: 9f57c54 0.29.12: posting step 1 - the Post probe, the pure quote/pre-flight lo
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.12/src/Facteur
- when: 2026-12-06 14:42:49

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6404 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=29 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.12 (floor 0.12.0), 29 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 88 scripts, caught=536, survived=0, invalid=0

Every number above came from this tree at 9f57c54.

VERDICT: GO
