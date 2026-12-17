#!/bin/bash
# qa-release.sh -- the release gate. One command, one verdict, no prose.
#
#   bash tools/harness/qa-release.sh [--src DIR] [--out PREFIX] [--no-sweep]
#                                    [--fast REF] [--publish] [--fixture DIR]
#
#   --fast REF   FAST tier (2026-12-06): the gate, compile and toc as always, but the mutation
#                sweep runs ONLY the scripts that the files changed since REF select
#                (mutations.sh --changed REF). The verdict line names the selection and what it
#                did NOT run, so a subset can never read as a whole inventory:
#                  VERDICT: GO (FAST TIER — 52 scripts NOT run) -- sweep: fast tier, 58 of 110 scripts selected by v0.29.33
#                A tag may rest on that verdict only when notes/<version>-release.md carries
#                `FAST TIER — N scripts NOT run` verbatim and a full sweep is scheduled that
#                night (QM-207). The report prints the sentence to paste.
#   --publish    push the branch + tags and fast-forward main on GO (user rule 2026-12-06).
#                OFF by default: re-running a gate must never push by accident. A push failure
#                is a WARNING, it never flips the verdict.
#   --fixture DIR  SELF-TEST ONLY. Runs the four harness steps from DIR (stubs), skips the
#                dirty-tree check and the publish, and marks the verdict `[FIXTURE]`. The pin
#                that uses it is tools/harness/selftest-qa-release.sh; never pass it for a release.
#
# Runs, in order, and records every number:
#   1. tools/harness/ensure-tooling.sh --check   (deps outside the repo; exit 2 = missing)
#   2. tools/harness/countall.sh                 (every suite, whole tree)
#   3. tools/harness/compile51.sh                (real Lua 5.1 compiler)
#   4. tools/harness/toccheck.sh                 (toc <-> disk <-> version pair)
#   4b. tools/harness/test-mutguard.py           (every registered mutant runner refuses a
#                                                 truncated suite; its header names the real
#                                                 mechanism -- QM-253)
#   5. tools/harness/mutations.sh                (every SELECTED mutant must be caught)
#
# Writes <PREFIX>.md with the numbers and ONE last line: `VERDICT: GO` or `VERDICT: NO-GO
# <reason>`, followed by the sweep selection -- `sweep: fast tier, N of M scripts ...` or
# `sweep: full tier, M of M scripts`. The report is written on every path (NO-GO and early
# exits included), and the script refuses to exit 0 unless that file exists and its last line
# is a VERDICT line. The point is that no agent -- and no human -- gets to call a release on
# vibes: a green verdict is a file with every number in it, anything missing is a NO-GO, and
# a verdict that did not run the whole inventory says so on its own line.
set -u

SRC=""
PREFIX=""
SWEEP=1
FAST_REF=""
PUBLISH=0
FIXTURE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --src) SRC="${2:?--src needs a dir}"; shift 2 ;;
        --out) PREFIX="${2:?--out needs a prefix}"; shift 2 ;;
        --no-sweep) SWEEP=0; shift ;;
        --fast|--fast-ref) FAST_REF="${2:?--fast needs a git ref (the previous release tag)}"; shift 2 ;;
        --publish) PUBLISH=1; shift ;;
        --fixture) FIXTURE="${2:?--fixture needs a dir of stub harness scripts}"; shift 2 ;;
        -h|--help) sed -n '2,/^set -u$/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "FAIL unknown argument: $1" >&2; exit 2 ;;
    esac
done

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
cd "$REPO" || exit 2
# The main checkout a worktree belongs to: full-sweep evidence is written by the nightly in the
# main repo's scratch/, and a release gate usually runs from a worktree.
COMMON_DIR="$(git rev-parse --git-common-dir 2>/dev/null || true)"
MAIN_REPO="$REPO"
if [ -n "$COMMON_DIR" ]; then
    MAIN_REPO="$(cd "$(dirname "$COMMON_DIR")" 2>/dev/null && pwd || printf '%s' "$REPO")"
fi
[ -n "$SRC" ] || {
    if command -v cygpath >/dev/null 2>&1; then SRC="$(cygpath -m "$REPO/src/Facteur")"; else SRC="$REPO/src/Facteur"; fi
}
# The harness steps and the QM_HARNESS the sweep reads. --fixture swaps in a stub directory so
# the pin can exercise THIS script's parsing, verdict and report without a 30-minute sweep.
HARNESS="$HERE"
if [ -n "$FIXTURE" ]; then
    HARNESS="$(cd "$FIXTURE" && pwd)" || exit 2
fi
mkdir -p scratch
[ -n "$PREFIX" ] || PREFIX="scratch/qa-$(date +%H%M%S)"
REPORT="$PREFIX.md"
: > "$REPORT"

# --- verdict plumbing -------------------------------------------------------
# SWEEP_SUFFIX is filled the moment the selection is known: ` -- sweep: fast tier, N of M ...`.
# Until then a NO-GO names `sweep: not reached`, so the verdict line always answers "what ran".
SWEEP_SUFFIX=" -- sweep: not reached (no sweep ran)"
VERDICT_DONE=0
FIXTURE_TAG=""
[ -z "$FIXTURE" ] || FIXTURE_TAG=" [FIXTURE: stub harness, not a release verdict]"

say() { printf '%s\n' "$*" | tee -a "$REPORT"; }

# The check the card exists for: a GO is only a GO if the evidence file is there and its LAST
# line is the verdict. Both halves are checked here, before any exit 0 is allowed.
report_ok() {
    if [ ! -s "$REPORT" ]; then
        printf 'NO-GO the report %s was not written\n' "$REPORT" >&2
        return 1
    fi
    if ! tail -1 "$REPORT" | grep -q '^VERDICT:'; then
        printf 'NO-GO the report %s does not end with a VERDICT: line (last: %s)\n' "$REPORT" "$(tail -1 "$REPORT")" >&2
        return 1
    fi
    return 0
}

verdict() {
    say ""
    say "VERDICT: $*${FIXTURE_TAG}"
    VERDICT_DONE=1
    report_ok || exit 1
    exit 0
}

nogo() {
    say ""
    say "VERDICT: NO-GO $*${SWEEP_SUFFIX}${FIXTURE_TAG}"
    VERDICT_DONE=1
    printf 'NO-GO %s\n' "$*" >&2
    report_ok >/dev/null || printf 'NO-GO the report %s is incomplete\n' "$REPORT" >&2
    exit 1
}

# An exit that is not a verdict is still a report: record WHY there is no verdict line, so the
# file never ends on a half-written number. This is the fix for the publish block that sat
# after `exit 0` -- nothing may leave the report without a final VERDICT line.
on_exit() {
    rc=$?
    [ "$VERDICT_DONE" = 1 ] && exit "$rc"
    if [ -n "${REPORT:-}" ]; then
        printf '\nVERDICT: NO-GO the gate exited %s before reaching a verdict -- no evidence, no release\n' "$rc" >> "$REPORT"
    fi
    printf 'NO-GO the gate exited %s before reaching a verdict\n' "$rc" >&2
    [ "$rc" = 0 ] && exit 1
    exit "$rc"
}
trap on_exit EXIT

# QM-207: where the whole-inventory evidence lives. A stamp is one line
# `epoch|iso|head|mutations: ...` written by any run whose sweep covered every script.
# Fallback for a repo with no stamp yet: the newest scratch report that ends GO on a FULL
# sweep. Prints `NONE` when the whole inventory has never been swept here -- which is the
# honest answer, not a blank.
full_sweep_evidence() {
    local dirs f line ep iso head mut d
    dirs=""
    [ -z "${QA_FULL_STAMP:-}" ] || dirs="$QA_FULL_STAMP"
    for f in $dirs "$REPO/scratch/last-full-sweep.stamp" "$MAIN_REPO/scratch/last-full-sweep.stamp"; do
        [ -n "$f" ] || continue
        [ -f "$f" ] || continue
        line="$(head -1 "$f")"
        [ -n "$line" ] || continue
        IFS='|' read -r ep iso head mut <<EOF
$line
EOF
        [ -n "${mut:-}" ] || continue
        printf '%s|%s|%s|%s\n' "$ep" "$iso" "$head" "$mut"
        return 0
    done
    for d in "$REPO/scratch" "$MAIN_REPO/scratch"; do
        [ -d "$d" ] || continue
        for f in $(ls -1t "$d"/qa-*.md 2>/dev/null); do
            grep -q '^VERDICT: GO' "$f" 2>/dev/null || continue
            mut="$(grep -m1 '^mutations: [0-9][0-9]* scripts' "$f" 2>/dev/null)"
            case "$mut" in ''|*FAST*|*SUBSET*) continue ;; esac
            iso="$(sed -n 's/^- when:[[:space:]]*//p' "$f" | head -1)"
            head="$(sed -n 's/^- head:[[:space:]]*\([0-9a-f][0-9a-f]*\).*/\1/p' "$f" | head -1)"
            ep="$(date -d "$iso" +%s 2>/dev/null || true)"
            printf '%s|%s|%s|%s\n' "$ep" "$iso" "$head" "$mut"
            return 0
        done
    done
    printf 'NONE\n'
}

HEAD_SHORT="$(git rev-parse --short HEAD)"
say "# QA release check"
say ""
say "- head: $HEAD_SHORT $(git log -1 --format=%s | cut -c1-70)"
say "- src:  $SRC"
say "- when: $(date '+%Y-%m-%d %H:%M:%S')"
say "- tier: $([ -n "$FAST_REF" ] && printf 'FAST (mutants selected by changes since %s)' "$FAST_REF" || printf 'FULL (every script in the inventory)')"
[ -z "$FIXTURE" ] || say "- fixture: $FIXTURE (stub harness -- self-test, not a release check)"
say ""

# --- 0. one writer ----------------------------------------------------------
if [ -z "$FIXTURE" ]; then
    DIRTY="$(git status --porcelain | grep -v -E '^\?\? (scratch/|notes/thinking/)' || true)"
    if [ -n "$DIRTY" ]; then
        say "## working tree"
        say '```'
        say "$DIRTY"
        say '```'
        nogo "the tree is dirty -- a gate on uncommitted work is not a release check"
    fi
fi

# --- 1. tooling -------------------------------------------------------------
say "## tooling"
if bash "$HARNESS/ensure-tooling.sh" --check > "$PREFIX.tooling.txt" 2>&1; then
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
    export QM_HARNESS="$(cygpath -m "$HARNESS")"
else
    export QM_HARNESS="$HARNESS"
fi
say "## gate (every suite, whole tree)"
if ! bash "$HARNESS/countall.sh" "$SRC" "$PREFIX.gate.txt" > "$PREFIX.gate.log" 2>&1; then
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
COMPILE="$(bash "$HARNESS/compile51.sh" "$SRC" 2>&1 | tail -1)"
say "- $COMPILE"
echo "$COMPILE" | grep -qE 'FAIL=0' || nogo "compile: $COMPILE"
echo "$COMPILE" | grep -qE 'ok=0 ' && nogo "compile printed ok=0 -- the compiler did not run"

# --- 4. toc -----------------------------------------------------------------
say "## toc"
TOC="$(bash "$HARNESS/toccheck.sh" "$SRC" 2>&1 | tail -1)"
say "- $TOC"
echo "$TOC" | grep -q '^OK' || nogo "toccheck: $TOC"

# --- 4b. runner fixture -----------------------------------------------------
# QM-253: every registered mutant runner must refuse a TRUNCATED suite -- a run
# that printed PASS lines and died before its end line scores INVALID, never
# SURVIVED or CAUGHT -- and each header must name the mechanism it really has.
# 14 s for all 127 suite-running runners; skipped under --fixture, whose stub
# harness has no runner inventory to drive.
say "## runner fixture (truncated suites)"
if [ -z "$FIXTURE" ]; then
    python3 "$HARNESS/test-mutguard.py" > "$PREFIX.mutguard.log" 2>&1
    FIX_RC=$?
    FLINE="$(grep '^scripts: ' "$PREFIX.mutguard.log" 2>/dev/null | tail -1)"
    say "- ${FLINE:-no summary line (the fixture did not run)}"
    if [ "$FIX_RC" != "0" ] || ! echo "$FLINE" | grep -qE ' 0 FAIL'; then
        grep -E '^(FAIL|scripts: )' "$PREFIX.mutguard.log" 2>/dev/null | head -10 \
            | sed 's/^/    /' | tee -a "$REPORT"
        nogo "runner fixture: ${FLINE:-no summary line}"
    fi
    echo "$FLINE" | grep -qE 'scripts: [1-9]' || nogo "runner fixture ran no script: $FLINE"
else
    say "- SKIPPED under --fixture (stub harness, no runner inventory)"
fi

# --- 5. mutation sweep ------------------------------------------------------
say "## mutation sweep"
if [ "$SWEEP" -eq 0 ]; then
    say "- SKIPPED (--no-sweep): a release needs it, so this is a NO-GO for a tag"
    nogo "sweep skipped on purpose"
fi
SW_LOG="$PREFIX.mut.log"

# QM-207: the inventory size, and -- on a fast run -- the selection, are computed BEFORE the
# sweep so the verdict can name them even if the sweep itself dies. Both calls are cheap
# (git diff + greps); the pin leans on exactly these two lines.
INVENTORY="$(bash "$HARNESS/mutations.sh" --list 2>/dev/null | wc -l | tr -d ' ')"
[ "${INVENTORY:-0}" -gt 0 ] || nogo "the sweep inventory is empty (mutations.sh --list printed nothing)"
SEL_LINE=""
if [ -n "$FAST_REF" ]; then
    git rev-parse --verify -q "$FAST_REF" > /dev/null || nogo "--fast ref $FAST_REF does not exist"
    SEL_LINE="$(MUTATIONS_DRY=1 bash "$HARNESS/mutations.sh" --changed "$FAST_REF" 2>&1 | head -1)"
    case "$SEL_LINE" in
        "fast tier: "*) : ;;
        *) nogo "the fast tier did not print its selection line (got: $SEL_LINE)" ;;
    esac
    SEL_N="${SEL_LINE#fast tier: }"; SEL_N="${SEL_N%% of *}"
    SEL_M="${SEL_LINE#* of }"; SEL_M="${SEL_M%% *}"
    case "$SEL_N$SEL_M" in ''|*[!0-9]*) nogo "cannot parse the fast-tier selection: $SEL_LINE" ;; esac
    [ "$SEL_M" = "$INVENTORY" ] || nogo "the selection says $SEL_M scripts but the inventory is $INVENTORY -- the sweep disagrees with itself"
    SWEEP_SUFFIX=" -- sweep: fast tier, $SEL_N of $SEL_M scripts selected by $FAST_REF"
    [ "$SEL_N" -gt 0 ] || nogo "--fast $FAST_REF selects 0 of $SEL_M scripts -- nothing would be proven; use the previous release tag"
    say "- $SEL_LINE"
    bash "$HARNESS/mutations.sh" --changed "$FAST_REF" > "$SW_LOG" 2>&1
else
    SEL_N="$INVENTORY"
    SEL_M="$INVENTORY"
    SWEEP_SUFFIX=" -- sweep: full tier, $SEL_N of $SEL_M scripts"
    bash "$HARNESS/mutations.sh" > "$SW_LOG" 2>&1
fi
SW="$(tail -1 "$SW_LOG")"
say "- $SW"

# QM-207: a subset that nobody asked for must never read as a whole-inventory verdict. The
# fast tier must prove it ran the selection it announced; a FULL run must prove it ran every
# script in the inventory (a leaked MUTATIONS_SCRIPTS= narrowed the sweep silently before).
SWEPT="$(sed -n 's/^note: swept \([0-9][0-9]*\) scripts.*/\1/p' "$SW_LOG" | tail -1)"
[ -n "$SWEPT" ] || SWEPT="$(sed -n 's/^mutations: \([0-9][0-9]*\) scripts.*/\1/p' "$SW_LOG" | tail -1)"
if [ -n "$FAST_REF" ]; then
    LOG_SEL="$(grep -m1 '^fast tier: ' "$SW_LOG" 2>/dev/null || true)"
    [ -n "$LOG_SEL" ] || nogo "the sweep log carries no selection line -- a subset read as a whole sweep"
    [ "$LOG_SEL" = "$SEL_LINE" ] || nogo "the sweep ran a different selection than it announced: '$LOG_SEL'"
    [ "${SWEPT:-?}" = "$SEL_N" ] || nogo "the sweep ran ${SWEPT:-no} of $SEL_N selected scripts"
else
    [ "${SWEPT:-?}" = "$SEL_M" ] || \
        nogo "the sweep ran ${SWEPT:-no} of $SEL_M scripts without --fast -- a subset is not a release check"
fi

echo "$SW" | grep -qE 'survived=0' || nogo "sweep: $SW"
# A script SKIPPED by the anchor guard leaves survived=0 invalid=0 but the sweep's own
# last line ends `-- FAIL`: that is a RED, never a GO (0.29.9 shipped with mutate-qm131.py not run).
echo "$SW" | grep -q -- '-- FAIL' && nogo "sweep: $SW"
echo "$SW" | grep -qE 'invalid=0'  || {
    { echo; echo "### the mutants that could not be applied or run"; \
      grep -E "INVALID MUTANT|APPLY FAILED|INVALID  \(" "$SW_LOG" | sed 's/^ */  /'; } >> "$REPORT"
    nogo "sweep: $SW"
}

# --- 6. what the whole inventory last said, and how old it is ----------------
# QM-207: the full sweep stays the nightly job, but a fast verdict must show the age of the
# whole-inventory evidence instead of letting a reader assume it is current. Evidence is a
# stamp (epoch|iso|head|mutations line) written by ANY run whose sweep covered every script.
NOT_RUN=$((SEL_M - SEL_N))
say ""
say "## sweep evidence"
say "- sweep: $([ -n "$FAST_REF" ] && printf 'fast tier, %s of %s scripts selected by %s' "$SEL_N" "$SEL_M" "$FAST_REF" || printf 'full tier, %s of %s scripts' "$SEL_N" "$SEL_M")"
[ "$NOT_RUN" -eq 0 ] || say "- not run: $NOT_RUN of $SEL_M scripts -- this verdict does not cover them"

if [ "$NOT_RUN" -eq 0 ]; then
    say "- last full sweep: this run covered the whole inventory"
    if [ -z "$FIXTURE" ]; then
        STAMP="$(date +%s)|$(date '+%Y-%m-%d %H:%M:%S')|$HEAD_SHORT|$SW"
        for d in "$REPO/scratch" "$MAIN_REPO/scratch"; do
            [ -d "$d" ] || continue
            printf '%s\n' "$STAMP" > "$d/last-full-sweep.stamp" || true
        done
        say "- wrote full-sweep evidence: scratch/last-full-sweep.stamp"
    fi
else
    FSE="$(full_sweep_evidence)"
    case "$FSE" in
        NONE)
            say "- last full sweep: NONE ON RECORD -- the whole inventory has not been swept in this repo; schedule one tonight"
            ;;
        *)
            IFS='|' read -r FSE_EP FSE_ISO FSE_HEAD FSE_MUT <<EOF
$FSE
EOF
            FSE_AGE="age unknown"
            case "$FSE_EP" in
                ''|*[!0-9]*) : ;;
                *)
                    FSE_H=$(( ( $(date +%s) - FSE_EP ) / 3600 ))
                    if [ "$FSE_H" -ge 48 ]; then FSE_AGE="$((FSE_H / 24)) days old -- STALE, schedule a full sweep"
                    else FSE_AGE="${FSE_H}h old"; fi
                    [ "$FSE_H" -ge 24 ] && [ "$FSE_H" -lt 48 ] && FSE_AGE="${FSE_H}h old -- STALE, schedule a full sweep"
                    ;;
            esac
            say "- last full sweep: $FSE_ISO on $FSE_HEAD -- $FSE_MUT ($FSE_AGE)"
            ;;
    esac
fi

# --- 7. the sentence the release note must carry ----------------------------
if [ -n "$FAST_REF" ]; then
    sentence="FAST TIER — $NOT_RUN scripts NOT run"
    VER="$(sed -n 's/^## Version:[[:space:]]*//p' "$SRC/Facteur.toc" 2>/dev/null | tr -d '\r' | head -1)"
    NOTE=""
    [ -n "$VER" ] && NOTE="notes/${VER}-release.md"
    say ""
    say "## release note"
    say "- paste verbatim into ${NOTE:-notes/<version>-release.md}: \`GO ($sentence)\`"
    if [ -n "$NOTE" ] && [ -f "$NOTE" ]; then
        if grep -qF "$sentence" "$NOTE"; then
            say "- $NOTE: carries it"
        else
            say "- WARNING: $NOTE does not carry \`$sentence\` -- a tag on this verdict needs it verbatim (QM-207)"
        fi
    fi
fi

# --- publish (user rule 2026-12-06, opt-in since QM-207) --------------------
say ""
say "## publish"
# A GO may push branch + tags and fast-forward main -- but only when the caller asked
# (--publish). The block used to sit after `exit 0`, so it never ran at all; making it live
# unconditionally would turn every re-gate into a push. Never flips the verdict.
PUB_LINE="- publish: skipped (pass --publish to push the branch + tags and fast-forward main)"
if [ "$PUBLISH" -eq 1 ] && [ -z "$FIXTURE" ]; then
    PUB_BRANCH="$(git rev-parse --abbrev-ref HEAD 2>/dev/null)"
    PUB_LINE="- publish: no branch to push (detached HEAD)"
    if [ -n "$PUB_BRANCH" ] && [ "$PUB_BRANCH" != "HEAD" ]; then
        if git push origin "$PUB_BRANCH" >>"$REPORT" 2>&1; then
            if git push origin --tags >>"$REPORT" 2>&1; then
                PUB_LINE="- pushed $PUB_BRANCH + tags to origin"
            else
                PUB_LINE="- WARNING: tag push to origin failed - push manually"
            fi
        else
            PUB_LINE="- WARNING: push to origin failed (network/auth) - push manually"
        fi
        if git push origin "HEAD:main" >>"$REPORT" 2>&1; then
            PUB_LINE="$PUB_LINE; main fast-forwarded to $HEAD_SHORT on origin"
        else
            PUB_LINE="$PUB_LINE; WARNING: main is diverged from this branch - merge manually"
        fi
    fi
fi
say "$PUB_LINE"

# --- verdict ----------------------------------------------------------------
say ""
say "Every number above came from this tree at $HEAD_SHORT."
if [ -n "$FAST_REF" ]; then
    verdict "GO (FAST TIER — $NOT_RUN scripts NOT run)${SWEEP_SUFFIX}"
fi
verdict "GO${SWEEP_SUFFIX}"
