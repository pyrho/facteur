#!/bin/bash
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
NM="C:/Users/black/.local/facteur-tooling/node_modules"
if [ "$(uname -s)" = "Linux" ]; then
    # Linux gateway: FACTEUR_TOOLING root (see ensure-tooling.sh), scratch fallback.
    NM="${FACTEUR_TOOLING:-/home/pyrho/.local/facteur-tooling}/node_modules"
    [ -d "$NM/fengari" ] || NM="/home/pyrho/.hermes/profiles/van-cleef/cache/scratch/luacheck/node_modules"
else
    [ -d "$NM/fengari" ] || NM="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
fi
export NODE_PATH="$NM"
H="$(cd "$(dirname "$0")" && pwd)"
R="${1:-C:/Users/black/wow-addons/quartermaster/src/Facteur}"
OUT="${2:-/c/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/gate.txt}"
# merge-gate/qa-release pass a RELATIVE out prefix; this script cd's into the
# harness dir below, so OUT must be resolved against the CALLER's cwd first.
case "$OUT" in /*) ;; *) OUT="$PWD/$OUT" ;; esac
: > "$OUT"
cd "$H" || exit 2
total_p=0; total_f=0
# 2026-12-06: PARALLEL. The suites are independent (each writes only its own $OUT.<suite> file), and the
# machine has 16 cores: running ~60 of them one after another was ~4 minutes of an idle CPU. Phase 1 runs them
# COUNTALL_JOBS at a time (default 8; =1 is the old serial gate) and records each one's seconds in $OUT.times;
# phase 2 scores them in the ORIGINAL order with the unchanged scoring code, so the output reads the same.
SUITES="autocomplete debug mailmoney ux1 ux2 ux3 splitstack syndicator qm014 qm016 qm017 qm018 qm019 ahpanel qm020a qm020b ux4 api16001 qm021 qm022 qm029 disenchant prices market marketposts posting buy goldgraph goldcontrast goldprojection goldgraphgeom goldaxis goldfoot goldcarry goldcredit goldledger tabs font euitheme ctafit tooltip identity refresh pricesgate upgrade upgrade_pawn media vendorpad orders orders-auctionator orders-recipe itemindex qm102 qm119"
JOBS="${COUNTALL_JOBS:-8}"
case "$JOBS" in ''|*[!0-9]*|0) JOBS=1 ;; esac
: > "$OUT.times"
run_suite() {
  local s="$1" t0; t0=$(date +%s)
  if [ "$s" = harness ]; then node run.js "$R" harness.lua > "$OUT.harness" 2>&1
  else node run.js "$R" harness.lua "$s.lua" > "$OUT.$s" 2>&1; fi
  echo "$s $(( $(date +%s) - t0 ))" >> "$OUT.times"
}
for s in $SUITES harness; do
  run_suite "$s" &
  while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do wait -n || true; done
done
wait
for s in autocomplete debug mailmoney ux1 ux2 ux3 splitstack syndicator qm014 qm016 qm017 qm018 qm019 ahpanel qm020a qm020b ux4 api16001 qm021 qm022 qm029 disenchant prices market marketposts posting buy goldgraph goldcontrast goldprojection goldgraphgeom goldaxis goldfoot goldcarry goldcredit goldledger tabs font euitheme ctafit tooltip identity refresh pricesgate upgrade upgrade_pawn media vendorpad orders orders-auctionator orders-recipe itemindex qm102 qm119; do
  p=$(grep -c '^PASS' "$OUT.$s"); f=$(grep -c '^FAIL' "$OUT.$s")
  # QM-085: a module that threw at load, or a suite that died, prints a
  # LOAD/RUN error line and few or no checks. Counting only PASS/FAIL left
  # TOTAL green while a file never loaded -- count them as failures.
  b=$(grep -c -E '^(LOAD error|RUN error)' "$OUT.$s" || true)
  if [ "${b:-0}" -gt 0 ]; then
    printf '%s ok=%s fail=%s err=%s\n' "$s" "$p" "$f" "$b" >> "$OUT"
  else
    printf '%s ok=%s fail=%s\n' "$s" "$p" "$f" >> "$OUT"
  fi
  total_p=$((total_p+p)); total_f=$((total_f+f+b))
done
p=$(grep -c '^PASS' "$OUT.harness"); f=$(grep -c '^FAIL' "$OUT.harness")
b=$(grep -c -E '^(LOAD error|RUN error)' "$OUT.harness" || true)
if [ "${b:-0}" -gt 0 ]; then
  printf 'harness ok=%s fail=%s err=%s\n' "$p" "$f" "$b" >> "$OUT"
else
  printf 'harness ok=%s fail=%s\n' "$p" "$f" >> "$OUT"
fi
total_p=$((total_p+p)); total_f=$((total_f+f+b))
printf 'TOTAL ok=%s fail=%s\n' "$total_p" "$total_f" >> "$OUT"
grep -hE '^(FAIL|LOAD error)' "$OUT".* 2>/dev/null | head -5
cat "$OUT"
# QM-085: the gate's exit code says what TOTAL says. A red gate must be red.
if [ "$total_f" -ne 0 ]; then exit 1; fi
exit 0
