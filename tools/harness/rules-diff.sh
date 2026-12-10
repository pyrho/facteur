#!/bin/bash
# rules-diff.sh -- QM-202: run the differential table and WRITE it down.
#
#   bash tools/harness/rules-diff.sh [out-file]        (default: scratch/rules-diff.txt)
#
# The suite itself is a normal harness suite (`node run.js <src> harness.lua
# rules-diff.lua`); this wrapper exists for the two things Lua cannot do under
# fengari -- write a file (no io.open) and read the repo's registry files:
#
#   1. it TEEs the full table to the out file, so the evidence is a file as well
#      as stdout (the harness convention countall.sh already relies on), and
#   2. it checks the three wirings and the report, which live outside the addon
#      dir the Lua side can see.
#
# Exit 0 only when: the run is green (PASS>0, FAIL=0), the wiring is in all
# three registries, and notes/rules-diff-report.md states the same N the run
# printed. `scratch/` is gitignored; a committed table would go stale.
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_SRC="${QM_SRC:-$(cd "$HERE/../.." && pwd)/src/Facteur}"
REPO_ROOT="$(cd "$HERE/../.." && pwd)"

NM="${QM_NODE_MODULES:-${FACTEUR_TOOLING:-/home/pyrho/.local/facteur-tooling}/node_modules}"
if [ ! -d "$NM/fengari" ]; then
    NM="C:/Users/black/.local/facteur-tooling/node_modules"
fi
if [ ! -d "$NM/fengari" ]; then
    echo "rules-diff: FAILED (no node_modules with fengari: tried \$FACTEUR_TOOLING and the Windows tooling root)"
    exit 2
fi
export NODE_PATH="$NM"

OUT="${1:-$REPO_ROOT/scratch/rules-diff.txt}"
case "$OUT" in /*|[A-Za-z]:*) ;; *) OUT="$PWD/$OUT" ;; esac
mkdir -p "$(dirname "$OUT")"

cd "$HERE" || exit 2
node run.js "$REPO_SRC" harness.lua rules-diff.lua > "$OUT" 2>&1
rc=$?

p=$(grep -c '^PASS' "$OUT" || true)
f=$(grep -c '^FAIL' "$OUT" || true)
e=$(grep -c -E '^(LOAD error|RUN error)' "$OUT" || true)
echo "rules-diff: ok=$p fail=$f err=$e  (full table: $OUT)"

bad=0
[ "$rc" -eq 0 ] || { echo "   ^ run.js exited $rc"; bad=1; }
[ "$p" -gt 0 ] || { echo "   ^ NOT RUN: the suite executed zero checks"; bad=1; }
[ "$f" -eq 0 ] || { echo "   ^ red suite"; grep -h '^FAIL' "$OUT" | head -5 | sed 's/^/      /'; bad=1; }
[ "$e" -eq 0 ] || { echo "   ^ a file failed to load or the suite died"; bad=1; }

# ---- wiring: a suite nobody runs is not evidence.
wire() {
    local file="$1" label="$2"
    if grep -q "rules-diff" "$file"; then
        echo "wired: $label"
    else
        echo "FAIL  wiring: $label does not mention rules-diff"
        bad=1
    fi
}
wire "$HERE/runall.sh" "runall.sh (the one-command evidence set)"
wire "$HERE/countall.sh" "countall.sh (the merge gate)"
suites=$(grep -c 'rules-diff' "$HERE/countall.sh" || true)
if [ "${suites:-0}" -lt 2 ]; then
    echo "FAIL  wiring: countall.sh names rules-diff in $suites list(s); it has TWO (SUITES + the scoring loop)"
    bad=1
fi
if grep -q "mutate-rules-diff.py" "$HERE/mutations.sh"; then
    echo "wired: mutations.sh (mutate-rules-diff.py)"
else
    echo "FAIL  wiring: mutations.sh does not sweep mutate-rules-diff.py"
    bad=1
fi

# ---- the report states the same N the run printed.
REPORT="$REPO_ROOT/notes/rules-diff-report.md"
n=$(sed -n 's/^RULES-DIFF DIFF-TOTAL n=//p' "$OUT" | head -1)
if [ ! -f "$REPORT" ]; then
    echo "FAIL  report: notes/rules-diff-report.md is missing"
    bad=1
elif ! grep -q "the new model differs from 0.29.33 in exactly $n places" "$REPORT"; then
    echo "FAIL  report: the report does not say 'the new model differs from 0.29.33 in exactly $n places'"
    bad=1
else
    echo "report: notes/rules-diff-report.md states N=$n"
fi

[ "$bad" -eq 0 ] && echo "rules-diff: GREEN" || echo "rules-diff: RED"
exit "$bad"
