#!/bin/bash
# qa-release.sh -- the release gate. One command, one verdict, no prose.
#
#   bash tools/harness/qa-release.sh [--src DIR] [--out PREFIX] [--no-sweep] [--fast REF]
#
#   --fast REF  FAST tier (2026-12-06): the gate, compile and toc as always, but the mutation sweep runs ONLY the
#               scripts that the files changed since REF select (mutations.sh --changed REF). Verdict line:
#               `VERDICT: GO (FAST tier ...)`. It is what a deploy waits for. The FULL sweep (no --fast) runs
#               async on the tagged tree afterwards; a red full verdict is a hotfix card, not a silent pass.
#
# Runs, in order, and records every number:
#   1. tools/harness/ensure-tooling.sh --check   (deps outside the repo; exit 2 = missing)
#   2. tools/harness/countall.sh                 (every suite, whole tree)
#   3. tools/harness/compile51.sh                (real Lua 5.1 compiler)
#   4. tools/harness/toccheck.sh                 (toc <-> disk <-> version pair)
#   5. tools/harness/mutations.sh                (every mutant must be caught)
#
# Writes <PREFIX>.md with the numbers and ONE last line: `VERDICT: GO` or
# `VERDICT: NO-GO <reason>`. Exits 0 only on GO. The point is that no agent --
# and no human -- gets to call a release on vibes: a green verdict is a file with
# every number in it, and anything missing is a NO-GO, never a maybe.
set -u

SRC=""
PREFIX=""
SWEEP=1
FAST_REF=""
while [ $# -gt 0 ]; do
    case "$1" in
        --src) SRC="${2:?--src needs a dir}"; shift 2 ;;
        --out) PREFIX="${2:?--out needs a prefix}"; shift 2 ;;
        --no-sweep) SWEEP=0; shift ;;
        --fast) FAST_REF="${2:?--fast needs a git ref (the previous release tag)}"; shift 2 ;;
        -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
        *) echo "FAIL unknown argument: $1" >&2; exit 2 ;;
    esac
done

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
cd "$REPO" || exit 2
[ -n "$SRC" ] || {
    if command -v cygpath >/dev/null 2>&1; then SRC="$(cygpath -m "$REPO/src/Facteur")"; else SRC="$REPO/src/Facteur"; fi
}
mkdir -p scratch
[ -n "$PREFIX" ] || PREFIX="scratch/qa-$(date +%H%M%S)"
REPORT="$PREFIX.md"
: > "$REPORT"

say() { printf '%s\n' "$*" | tee -a "$REPORT"; }
verdict() { say ""; say "$*"; exit 0; }
nogo() { say ""; say "VERDICT: NO-GO $*"; echo "NO-GO $*" >&2; exit 1; }

HEAD_SHORT="$(git rev-parse --short HEAD)"
say "# QA release check"
say ""
say "- head: $HEAD_SHORT $(git log -1 --format=%s | cut -c1-70)"
say "- src:  $SRC"
say "- when: $(date '+%Y-%m-%d %H:%M:%S')"
say ""

# --- 0. one writer ----------------------------------------------------------
DIRTY="$(git status --porcelain | grep -v -E '^\?\? (scratch/|notes/thinking/)' || true)"
if [ -n "$DIRTY" ]; then
    say "## working tree"
    say '```'
    say "$DIRTY"
    say '```'
    nogo "the tree is dirty -- a gate on uncommitted work is not a release check"
fi

# --- 1. tooling -------------------------------------------------------------
say "## tooling"
if bash tools/harness/ensure-tooling.sh --check > "$PREFIX.tooling.txt" 2>&1; then
    say "- ensure-tooling: ok"
else
    sed 's/^/    /' "$PREFIX.tooling.txt" | tee -a "$REPORT"
    nogo "the gate's own dependencies are missing (ensure-tooling.sh --check)"
fi
say ""

# --- 2. the gate ------------------------------------------------------------
# QM-118 lesson: a sweep reads QM_SRC/QM_HARNESS, so a release check must point
# them at the tree it is checking -- otherwise the gate reads one tree and the
# sweep another, and the verdict is about neither.
export QM_SRC="$SRC"
if command -v cygpath >/dev/null 2>&1; then
    export QM_HARNESS="$(cygpath -m "$HERE")"
else
    export QM_HARNESS="$HERE"
fi
say "## gate (every suite, whole tree)"
if ! bash tools/harness/countall.sh "$SRC" "$PREFIX.gate.txt" > "$PREFIX.gate.log" 2>&1; then
    GATE_RC=$?
else
    GATE_RC=0
fi
TOTAL="$(grep '^TOTAL' "$PREFIX.gate.txt" 2>/dev/null | tail -1)"
say "- $TOTAL"
say ""
say "| suite | result |"
say "|---|---|"
grep -E 'fail=[1-9]|err=' "$PREFIX.gate.txt" 2>/dev/null | sed 's/^/| /' | sed 's/$/ |/' >> "$REPORT"
[ -s "$PREFIX.gate.txt" ] || nogo "countall produced no gate file"
echo "$TOTAL" | grep -q 'fail=0' || {
    grep -hE '^(FAIL|LOAD error|RUN error)' "$PREFIX.gate.txt".* 2>/dev/null | head -10 | sed 's/^/    /' | tee -a "$REPORT"
    nogo "gate says $TOTAL"
}

# --- 3. compile -------------------------------------------------------------
say "## compile (Lua 5.1)"
COMPILE="$(bash tools/harness/compile51.sh "$SRC" 2>&1 | tail -1)"
say "- $COMPILE"
echo "$COMPILE" | grep -qE 'FAIL=0' || nogo "compile: $COMPILE"
echo "$COMPILE" | grep -qE 'ok=0 ' && nogo "compile printed ok=0 -- the compiler did not run"

# --- 4. toc -----------------------------------------------------------------
say "## toc"
TOC="$(bash tools/harness/toccheck.sh "$SRC" 2>&1 | tail -1)"
say "- $TOC"
echo "$TOC" | grep -q '^OK' || nogo "toccheck: $TOC"

# --- 5. mutation sweep ------------------------------------------------------
say "## mutation sweep"
if [ "$SWEEP" -eq 0 ]; then
    say "- SKIPPED (--no-sweep): a release needs it, so this is a NO-GO for a tag"
    nogo "sweep skipped on purpose"
fi
SW_LOG="$PREFIX.mut.log"
if [ -n "$FAST_REF" ]; then
    git rev-parse --verify -q "$FAST_REF" > /dev/null || nogo "--fast ref $FAST_REF does not exist"
    bash tools/harness/mutations.sh --changed "$FAST_REF" > "$SW_LOG" 2>&1
else
    bash tools/harness/mutations.sh > "$SW_LOG" 2>&1
fi
SW="$(tail -1 "$SW_LOG")"
say "- $SW"
echo "$SW" | grep -qE 'survived=0' || nogo "sweep: $SW"
# A script SKIPPED by the anchor guard leaves survived=0 invalid=0 but the sweep's own
# last line ends `-- FAIL`: that is a RED, never a GO (0.29.9 shipped with mutate-qm131.py not run).
echo "$SW" | grep -q -- '-- FAIL' && nogo "sweep: $SW"
echo "$SW" | grep -qE 'invalid=0'  || {
    { echo; echo "### the mutants that could not be applied or run"; \
      grep -E "INVALID MUTANT|APPLY FAILED|INVALID  \(" "$SW_LOG" | sed 's/^ */  /'; } >> "$REPORT"
    nogo "sweep: $SW"
}

# --- verdict ----------------------------------------------------------------
say ""
say "Every number above came from this tree at $HEAD_SHORT."
if [ -n "$FAST_REF" ]; then
    verdict "VERDICT: GO (FAST tier: mutants selected by changes since $FAST_REF; the full sweep must still run async)"
fi
verdict "VERDICT: GO"

# --- publish (user rule 2026-12-06): a GO verdict pushes branch + tags -------
# Never flips the verdict: a push failure is a WARNING, the release still stands.
# main is also fast-forwarded to this commit when possible (user rule 2026-12-06):
# main tracks the latest GO state; a diverged main fails the ff and WARNs instead.
PUB_BRANCH="$(git rev-parse --abbrev-ref HEAD 2>/dev/null)"
if [ -n "$PUB_BRANCH" ] && [ "$PUB_BRANCH" != "HEAD" ]; then
    if git push origin "$PUB_BRANCH" 2>>"$REPORT"; then
        git push origin --tags 2>>"$REPORT" || say "- WARNING: tag push to origin failed - push manually"
        say "- pushed $PUB_BRANCH + tags to origin"
    else
        say "- WARNING: push to origin failed (network/auth) - push manually"
    fi
    git push origin "HEAD:main" 2>>"$REPORT" \
        && say "- main fast-forwarded to $HEAD_SHORT on origin" \
        || say "- WARNING: main is diverged from this branch - merge manually"
fi
