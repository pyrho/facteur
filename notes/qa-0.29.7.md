# QA release check

- head: 9e905a3 0.29.7: market debug lines on the item tooltip (off by default)
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.7/src/Facteur
- when: 2026-12-06 10:46:41

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6210 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=28 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.7 (floor 0.12.0), 28 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 83 scripts, caught=499, survived=0, invalid=0

Every number above came from this tree at 9e905a3.

VERDICT: GO
