#!/bin/bash
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
H=/c/Users/black/wow-addons/quartermaster/tools/harness
R="${1:-C:/Users/black/wow-addons/quartermaster/src/Facteur}"
OUT="${2:-/c/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/gate.txt}"
: > "$OUT"
cd "$H" || exit 2
total_p=0; total_f=0
for s in autocomplete debug mailmoney ux1 ux2 ux3 splitstack syndicator qm014 qm016 qm017 qm018 qm019 qm020a qm020b ux4 api16001 qm021 qm022 qm029 prices goldgraph goldcontrast goldprojection goldcarry goldcredit goldledger tabs font euitheme ctafit tooltip identity refresh pricesgate upgrade upgrade_pawn media; do
  node run.js "$R" harness.lua "$s.lua" > "$OUT.$s" 2>&1
  p=$(grep -c '^PASS' "$OUT.$s"); f=$(grep -c '^FAIL' "$OUT.$s")
  printf '%s ok=%s fail=%s\n' "$s" "$p" "$f" >> "$OUT"
  total_p=$((total_p+p)); total_f=$((total_f+f))
done
node run.js "$R" harness.lua > "$OUT.harness" 2>&1
p=$(grep -c '^PASS' "$OUT.harness"); f=$(grep -c '^FAIL' "$OUT.harness")
printf 'harness ok=%s fail=%s\n' "$p" "$f" >> "$OUT"
total_p=$((total_p+p)); total_f=$((total_f+f))
printf 'TOTAL ok=%s fail=%s\n' "$total_p" "$total_f" >> "$OUT"
grep '^FAIL' "$OUT".* 2>/dev/null | head -5
cat "$OUT"
