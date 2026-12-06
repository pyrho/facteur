#!/bin/bash
# merge-gate.sh -- merge card branches into the main branch ONE AT A TIME, gating
# each merge, and stop the moment a merge would take the tree red.
#
# Why: parallel cards are only safe if a broken branch cannot reach main. Git is
# the merger (deterministic, --no-ff, fixed order); this script is the referee.
#
#   bash tools/harness/merge-gate.sh [--main BRANCH] [--out PREFIX] BRANCH...
#
# Per branch, in the order given:
#   1. `git merge --no-ff --no-commit <branch>`   (a conflict aborts and stops)
#   2. full gate on the MERGED working tree       (tools/harness/countall.sh)
#   3. green -> commit the merge with the gate's numbers in the message
#      red   -> `git merge --abort`, main is untouched, exit 4
#
# The gate is the whole tree, so this must be the only writer: it refuses to
# start unless the working tree is clean, and it refuses to run while any file
# under src/ differs from HEAD.
set -u

MAIN="main"
OUT_PREFIX=""
BRANCHES=()
TOTAL_BRANCHES=0

while [ $# -gt 0 ]; do
    case "$1" in
        --main) MAIN="${2:?--main needs a branch}"; shift 2 ;;
        --out)  OUT_PREFIX="${2:?--out needs a prefix}"; shift 2 ;;
        -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
        *) BRANCHES+=("$1"); shift ;;
    esac
done

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
cd "$REPO" || exit 2

die() { echo "FAIL $*" >&2; exit "${2:-2}"; }

[ "${#BRANCHES[@]}" -gt 0 ] || die "no branches given: merge-gate.sh [--main main] branch..."
for b in "${BRANCHES[@]}"; do
    git rev-parse --verify --quiet "refs/heads/$b" >/dev/null || die "no such branch: $b"
done
git rev-parse --verify --quiet "refs/heads/$MAIN" >/dev/null || die "no such main branch: $MAIN"

# --- one writer: main checked out and clean --------------------------------
CURRENT="$(git rev-parse --abbrev-ref HEAD)"
[ "$CURRENT" = "$MAIN" ] || die "on '$CURRENT', not '$MAIN' -- check out $MAIN first"
DIRTY="$(git status --porcelain | grep -v -E '^\?\? (scratch/|notes/thinking/)' || true)"
[ -z "$DIRTY" ] || die "working tree is not clean -- a gate on a dirty tree is not a gate:
$DIRTY"

mkdir -p scratch

echo "== merge-gate: ${#BRANCHES[@]} branch(es) into $MAIN, one at a time"
FAILED=0
MERGED=()
for b in "${BRANCHES[@]}"; do
    TOTAL_BRANCHES=$((TOTAL_BRANCHES + 1))
    SAFE_B="$(printf '%s' "$b" | tr '/\\: ' '----')"   # a branch name is not a filename
    echo
    echo "-- $b"
    if ! git merge --no-ff --no-commit "$b" > "scratch/merge-$SAFE_B.log" 2>&1; then
        git merge --abort 2>/dev/null
        echo "   CONFLICT -- $MAIN is untouched, the card needs a rebase by its author:" >&2
        sed -n '1,12p' "scratch/merge-$SAFE_B.log" >&2
        FAILED=3
        break
    fi
    GATE="${OUT_PREFIX:-scratch/merge-gate}-$SAFE_B.txt"
    # Linux gateway: no cygpath; countall takes a POSIX path.
    if command -v cygpath >/dev/null 2>&1; then
        MERGED_SRC="$(cygpath -m "$REPO/src/Facteur")"
    else
        MERGED_SRC="$REPO/src/Facteur"
    fi
    bash tools/harness/countall.sh "$MERGED_SRC" "$GATE" > "scratch/merge-$SAFE_B.gate.log" 2>&1
    TOTAL_LINE="$(grep '^TOTAL' "$GATE" 2>/dev/null | tail -1)"
    FAILS="$(printf '%s' "$TOTAL_LINE" | sed -n 's/.*fail=\([0-9]*\).*/\1/p')"
    if [ -z "$FAILS" ] || [ "$FAILS" -ne 0 ]; then
        git merge --abort 2>/dev/null
        echo "   RED -- $TOTAL_LINE (main is untouched; full gate: $GATE)" >&2
        grep -hE '^(FAIL|LOAD error|RUN error)' "$GATE".* 2>/dev/null | head -8 >&2
        FAILED=4
        break
    fi
    git commit -q -m "merge $b -- $TOTAL_LINE

Merged by tools/harness/merge-gate.sh: the full gate ran on the merged working
tree before this commit existed, and it was green ($TOTAL_LINE)." \
        || die "commit of the $b merge failed" 4
    MERGED+=("$b: $TOTAL_LINE")
    echo "   green -- $TOTAL_LINE, committed"
done

echo
echo "== summary"
if [ "${#MERGED[@]}" -gt 0 ]; then printf '   merged   %s\n' "${MERGED[@]}"; fi
if [ "$FAILED" -ne 0 ]; then
    echo "   STOPPED after $((TOTAL_BRANCHES - 1)) of ${#BRANCHES[@]}; $MAIN is at $(git rev-parse --short HEAD)"
    exit "$FAILED"
fi
echo "   all ${#BRANCHES[@]} merged; $MAIN is at $(git rev-parse --short HEAD)"
echo "   next: bash tools/harness/qa-release.sh   (GO/NO-GO before a tag)"
