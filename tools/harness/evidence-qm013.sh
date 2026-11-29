#!/bin/bash
# QM-013 evidence on a snapshot: the tree with QM-014's in-flight Settings.lua
# swapped for the shipped 0.15.2 file, so a sibling's half-written hunk cannot
# colour this card's result.
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
P="${1:-C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm013-proof2/Quartermaster}"
cd /c/Users/black/wow-addons/quartermaster/tools/harness || exit 2
node check.js "$P" | tail -2
for s in autocomplete debug mailmoney ux1 ux2 ux3 splitstack syndicator; do
  out="$(node run.js "$P" harness.lua "$s.lua" 2>&1)"
  p=$(printf '%s\n' "$out" | grep -c '^PASS')
  f=$(printf '%s\n' "$out" | grep -c '^FAIL')
  echo "== $s.lua :: PASS=$p FAIL=$f"
done
out="$(node run.js "$P" harness.lua 2>&1)"
echo "== harness.lua :: PASS=$(printf '%s\n' "$out" | grep -c '^PASS') FAIL=$(printf '%s\n' "$out" | grep -c '^FAIL')"
