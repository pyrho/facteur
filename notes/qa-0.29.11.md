# QA release check

- head: 2faaa3c harness: re-aim four mutants QM-130 edited around (qm098 MA, qm129 MA+
- src:  C:/Users/black/wow-addons/qm-worktrees/rel-0.29.11/src/Facteur
- when: 2026-12-06 14:31:30

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=6303 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=28 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.29.11 (floor 0.12.0), 28 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 87 scripts, caught=528, survived=0, invalid=0

Every number above came from this tree at 2faaa3c.

VERDICT: GO
