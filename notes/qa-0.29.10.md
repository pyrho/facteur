# QA release check

- head: d153e68 harness: re-aim mutate-qm125.py MB at the check that still names it (Q
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.10r/src/Facteur
- when: 2026-12-06 13:47:11

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6275 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=28 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.10 (floor 0.12.0), 28 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 86 scripts, caught=522, survived=0, invalid=0

Every number above came from this tree at d153e68.

VERDICT: GO
