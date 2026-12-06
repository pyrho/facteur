# QA release check

- head: c76a533 harness: re-aim mutate-qm120.py ME at the viewport line QM-134 rewrote
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.13/src/Facteur
- when: 2026-12-06 16:07:37

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6445 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=29 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.13 (floor 0.12.0), 29 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 89 scripts, caught=545, survived=0, invalid=0

Every number above came from this tree at c76a533.

VERDICT: GO
