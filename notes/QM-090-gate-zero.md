# QM-090 — a gate that ran nothing must be RED, not green

Found by the PM at session start (2026-12-03), not by a player report.

## What happened

`bash tools/harness/countall.sh "C:/Users/black/wow-addons/quartermaster/src/Facteur" <out>` printed
**47 suite lines, every one `ok=0 fail=0`, `TOTAL ok=0 fail=0`, and exited 0.** Six seconds, not
two minutes. Every line was a pass to a naive reader.

Cause: `countall.sh:4` hardcodes

    export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"

and that directory had been **pruned** (it lives under the runtime's scratch dir, which drops entries
idle for 24 h). `node run.js` then dies with `Error: Cannot find module 'fengari'`, no `PASS` line is
printed, `grep -c '^PASS'` returns 0, and line 13's `p=0 f=0` is indistinguishable from a suite that
ran and checked nothing.

Reproduction (before the restore):

    $ export PATH=".../node-26.12.1-win32-x64:$PATH"; node tools/harness/run.js \
        "C:/Users/black/wow-addons/quartermaster/src/Facteur" harness.lua goldfoot.lua
    Error: Cannot find module 'fengari'    # from tools/harness/run.js:5

Restored for this session (`npm install fengari luaparse` into that dir), and the real gate then read
**47 suites, TOTAL ok=4803 fail=0** in 2m39s — so the tree is green; the tooling was the lie.

## Two defects, one card

1. **A run that executes zero checks must exit nonzero.** `countall.sh` already counts `LOAD error` /
   `RUN error` (QM-085), but counts silent zero as success. A suite row with `ok=0` is always a tooling
   failure, never a pass — including the `harness` row.
2. **The gate depends on a directory the runtime deletes.** `NODE_PATH` must point at a durable
   location (repo `tools/harness/node_modules`, gitignored, installed once by a documented line), and
   `countall.sh` must fail with that instruction when `fengari`/`luaparse` are unresolvable instead of
   printing forty-seven zeros.

## Acceptance

- With `NODE_PATH` unset/broken, `countall.sh` exits nonzero and its first line names the missing
  module and the install command.
- A zero-check suite row (`ok=0`) anywhere in the list makes TOTAL red and the exit nonzero.
- Normal run is unchanged: 47 suites, `TOTAL ok=4803 fail=0`, exit 0 (re-quote the number, it grows).
- `runall.sh` gets the same guard, since the PM reads it first.
- Proof: a mutation script that (a) empties `NODE_PATH`, (b) makes one suite print nothing, and
  demands a nonzero exit and a named failure in both cases. No mutant, no card.
