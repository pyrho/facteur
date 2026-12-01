#!/bin/bash
# runall.sh -- one command for the whole evidence set (QM-009 round 2).
# Usage: bash tools/harness/runall.sh [REPO_SRC_DIR]
# Runs from tools/harness (the repo copy); node_modules comes from scratch/luacheck.
# Prints every suite's PASS / FAIL counts. run.js exits 0 even with FAIL lines, so COUNT them.
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="${1:-C:/Users/black/wow-addons/quartermaster/src/Facteur}"
cd "$HERE" || exit 2
echo "== check.js (parse as Lua 5.1 + upvalue/locals counter) =="
node check.js "$REPO" | tail -3
echo "== lua51compile.py (REAL Lua 5.1 compiler via lupa; skipped if lupa is not installed) =="
# compile51.sh passes the file list as an array: an unquoted "$REPO" word-splits
# on "Program Files (x86)" and compiles nothing (which used to read as FAIL=2).
bash "$HERE/compile51.sh" "$REPO"
for s in autocomplete debug mailmoney ux1 ux2 ux3 splitstack syndicator qm014 qm016 qm017 qm018 qm019 qm020a qm020b ux4 api16001 qm021 qm022 qm029 prices goldgraph goldcontrast goldprojection goldcarry goldcredit goldledger tabs font euitheme ctafit tooltip identity refresh pricesgate upgrade upgrade_pawn media; do
  out="$(node run.js "$REPO" harness.lua "$s.lua" 2>&1)"
  p=$(printf '%s\n' "$out" | grep -c '^PASS')
  f=$(printf '%s\n' "$out" | grep -c '^FAIL')
  echo "== $s.lua :: PASS=$p FAIL=$f =="
done
out="$(node run.js "$REPO" harness.lua 2>&1)"
echo "== harness.lua :: PASS=$(printf '%s\n' "$out" | grep -c '^PASS') FAIL=$(printf '%s\n' "$out" | grep -c '^FAIL') =="

# QM-068: the deploy script's own gate. deploy.sh must make the install a MIRROR
# of the tree -- every file the release dropped is backed up and then pruned --
# and the diff must be a gate, not a note. Bash-only, no node; fixtures under
# scratch/qm068, the real install is never touched.
echo "== prunecheck.sh (deploy prune gate) =="
pc="$(bash "$HERE/prunecheck.sh" 2>&1)"; prc=$?
printf '%s\n' "$pc" | grep -E '^(FAIL|INVALID|SURVIVED|APPLY FAILED|MUTANTS )' | head -10
echo "== prunecheck.sh :: ok=$(printf '%s\n' "$pc" | grep -c '^PASS') fail=$(printf '%s\n' "$pc" | grep -c '^FAIL') exit=$prc =="
