# QA release check

- head: e9e35de harness: qa-release gates and sweeps the SAME tree
- src:  C:/Users/black/wow-addons/quartermaster/scratch/release-0.28.4/src/Facteur
- when: 2026-12-04 19:59:57

## tooling
- ensure-tooling: ok

## gate (every suite, whole tree)
- TOTAL ok=5557 fail=0

| suite | result |
|---|---|
## compile (Lua 5.1)
- compiled ok=27 FAIL=0
## toc
- OK    toc: Facteur.toc, Title/SavedVariables identity, version pair 0.28.4 (floor 0.12.0), 27 files listed, every one on disk, every .lua listed
## mutation sweep
- mutations: 73 scripts, caught=430, survived=0, invalid=0

Every number above came from this tree at e9e35de.

VERDICT: GO
