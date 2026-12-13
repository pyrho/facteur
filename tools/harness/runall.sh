#!/bin/bash
# runall.sh -- one command for the whole evidence set (QM-009 round 2).
# Usage: bash tools/harness/runall.sh [REPO_SRC_DIR]
# Runs from tools/harness (the repo copy); node_modules comes from scratch/luacheck.
# Prints every suite's PASS / FAIL counts. run.js exits 0 even with FAIL lines, so COUNT them.
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
# node_modules: same resolution as countall.sh. The scratch/luacheck path this used to hard-code is gone, and
# with it every node suite printed PASS=0 FAIL=0 -- which the checks below used to read as green.
NM="C:/Users/black/.local/facteur-tooling/node_modules"
[ -d "$NM/fengari" ] || NM="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
[ -d "$NM/fengari" ] || { echo "== runall: FAILED (no node_modules with fengari: tried facteur-tooling and scratch/luacheck) =="; exit 2; }
export NODE_PATH="$NM"
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="${1:-C:/Users/black/wow-addons/quartermaster/src/Facteur}"
cd "$HERE" || exit 2
# QM-084: every gate below folds into ONE exit code. A FAIL count printed above a
# `exit 0` is the same defect as an INVALID mutant printed above a `survived=0`.
bad=0
echo "== check.js (parse as Lua 5.1 + upvalue/locals counter) =="
node check.js "$REPO" | tail -3
echo "== lua51compile.py (REAL Lua 5.1 compiler via lupa; skipped if lupa is not installed) =="
# compile51.sh passes the file list as an array: an unquoted "$REPO" word-splits
# on "Program Files (x86)" and compiles nothing (which used to read as FAIL=2).
bash "$HERE/compile51.sh" "$REPO"
for s in autocomplete debug mailmoney ux1 ux2 ux3 splitstack syndicator qm014 qm016 qm017 qm018 qm019 ahpanel qm020a qm020b ux4 api16001 qm021 qm022 qm029 disenchant prices market posting buy goldgraph goldcontrast goldprojection goldgraphgeom goldaxis goldfoot goldcarry goldcredit goldledger tabs font euitheme ctafit tooltip identity refresh pricesgate upgrade upgrade_pawn media vendorpad orders orders-auctionator orders-recipe digest itemindex qm102 qm119 bankpanel qm230 qm232 postingplan qm240 qm243 qm245 rules rules-diff; do
  out="$(node run.js "$REPO" harness.lua "$s.lua" 2>&1)"
  p=$(printf '%s\n' "$out" | grep -c '^PASS')
  f=$(printf '%s\n' "$out" | grep -c '^FAIL')
  echo "== $s.lua :: PASS=$p FAIL=$f =="
  [ "$f" = 0 ] || bad=1
  # house rule 1: PASS=0 FAIL=0 means the suite did not run (bad path, no node_modules, LOAD error) -- not green
  [ "$p" -gt 0 ] || { echo "   ^ NOT RUN: $s.lua executed zero checks"; bad=1; }
done
out="$(node run.js "$REPO" harness.lua 2>&1)"
hp=$(printf '%s\n' "$out" | grep -c '^PASS'); hf=$(printf '%s\n' "$out" | grep -c '^FAIL')
echo "== harness.lua :: PASS=$hp FAIL=$hf =="
[ "$hf" = 0 ] || bad=1
[ "$hp" -gt 0 ] || { echo "   ^ NOT RUN: harness.lua executed zero checks"; bad=1; }

# QM-068: the deploy script's own gate. deploy.sh must make the install a MIRROR
# of the tree -- every file the release dropped is backed up and then pruned --
# and the diff must be a gate, not a note. Bash-only, no node; fixtures under
# scratch/qm068, the real install is never touched.
echo "== prunecheck.sh (deploy prune gate) =="
pc="$(bash "$HERE/prunecheck.sh" 2>&1)"; prc=$?
printf '%s\n' "$pc" | grep -E '^(FAIL|INVALID|SURVIVED|APPLY FAILED|MUTANTS )' | head -10
echo "== prunecheck.sh :: ok=$(printf '%s\n' "$pc" | grep -c '^PASS') fail=$(printf '%s\n' "$pc" | grep -c '^FAIL') exit=$prc =="
[ "$prc" = 0 ] || bad=1

# QM-207: the release gate's own words. qa-release.sh --fast used to run 58 of 110 scripts and
# print a plain GO; the pin runs the real gate against stub harness steps and asserts the verdict
# names its selection and the report lands on every path (~11 s, no sweep, no push).
echo "== selftest-qa-release.sh (the gate says how much it did NOT run) =="
qr="$(bash "$HERE/selftest-qa-release.sh" 2>&1)"; qrc=$?
printf '%s\n' "$qr" | grep -E '^FAIL' | head -10
echo "== selftest-qa-release.sh :: $(printf '%s\n' "$qr" | tail -1) exit=$qrc =="
[ "$qrc" = 0 ] || bad=1

# QM-086: the toc's ## Version: and Core.lua's ns.version are one number; the
# pair and the 0.12.0 floor are checked here, and mutate-versionpair.py below
# proves the rule goes red for a one-sided bump. toccheck.sh used to be a
# manual-only script -- a gate nobody runs at release is a note.
echo "== toccheck.sh (toc <-> tree, and the version pair) =="
tc="$(bash "$HERE/toccheck.sh" "$REPO" 2>&1)"; trc=$?
printf '%s\n' "$tc" | grep -E '^FAIL' | head -10
echo "== toccheck.sh :: ok=$(printf '%s\n' "$tc" | grep -c '^OK') fail=$(printf '%s\n' "$tc" | grep -c '^FAIL') exit=$trc =="
[ "$trc" = 0 ] || bad=1

# 2026-12-05: the Forever author checklist (wowforeverguides.com developer guide) as greps. Only rules
# the hated-wow API index also backs can FAIL; the rest WARN. Proven both ways in foreverrules.sh's header.
echo "== foreverrules.sh (toc 16001, no 5.2 tokens, no dropped globals, no combat log, no tainting calls) =="
fr="$(bash "$HERE/foreverrules.sh" "$REPO" 2>&1)"; frc=$?
printf '%s
' "$fr" | grep -E '^(FAIL|WARN)' | head -10
echo "== foreverrules.sh :: pass=$(printf '%s
' "$fr" | grep -c '^PASS') fail=$(printf '%s
' "$fr" | grep -c '^FAIL') exit=$frc =="
[ "$frc" = 0 ] || bad=1

# 2026-12-05: field errors. fielderrors.py reads what the REAL client captured (BugGrabber SavedVariables).
# The gate runs its SELF-TEST and its mutants (so the reader provably can fail); the live file is printed as
# information only -- live data must never turn a release red, but a Facteur entry in it is the first thing to read.
echo "== fielderrors.py (self-test + mutants; the reader of the real client's captured errors) =="
# $HERE is an MSYS path (/c/Users/...); native python turns it into C:\c\Users\... and cannot open the script.
HEW="$(cygpath -m "$HERE")"
fe="$(python3 -I "$HEW/fielderrors.py" --selftest 2>&1)"; fec=$?
fm="$(TMPDIR="${TMPDIR:-$HEW}" python3 -I "$HEW/fielderrors-mutants.py" 2>&1)"; fmc=$?
printf '%s\n' "$fe" | grep -E '^FAIL' | head -10
printf '%s\n' "$fm" | grep -E '^(SURVIVED|INVALID)' | head -10
echo "== fielderrors :: $(printf '%s\n' "$fe" | tail -1 | sed 's/^fielderrors //') | $(printf '%s\n' "$fm" | tail -1 | sed 's/^fielderrors //') exit=$fec/$fmc =="
[ "$fec" = 0 ] && [ "$fmc" = 0 ] || bad=1
echo "== field (live, informational): $(python3 -I "$HEW/fielderrors.py" 2>&1 | tail -1) =="

# 2026-12-05: the emulated WoW Forever client (wowlua, real Blizzard UI). The stub suites above cannot see
# a window that threw inside Build (0.29.0: blank white plate, 5626 green checks) or a badge whose F is painted
# UNDER its plate. This gate builds the window, clicks every tab through the hit-test and compares screenshot
# goldens. Needs the game install; set FACTEUR_SKIP_WOWLUA=1 only on a machine without one (printed, never silent).
if [ "${FACTEUR_SKIP_WOWLUA:-0}" = "1" ]; then
    echo "== wowlua :: SKIPPED (FACTEUR_SKIP_WOWLUA=1) -- the emulated-client gate did NOT run =="
else
    echo "== wowlua (emulated client: complete window, tabs by real click, screenshot goldens) =="
    wl="$(bash "$HERE/../wowlua/run.sh" "$REPO" 2>&1)"; wrc=$?
    printf '%s
' "$wl" | grep -E '✗|^  diff:|FAIL wowlua' | head -10
    printf '%s
' "$wl" | grep -E '^== wowlua ::'
    [ "$wrc" = 0 ] || bad=1
fi

# ORDER (2026-12-05): the cheap gates run first and the mutation sweep runs LAST. The sweep is ~500 mutants and
# the long pole of the release gate; a red in anything above surfaces in minutes instead of after it (a path bug in the
# field-error block cost a full hour that way). FACTEUR_FAST=1 skips the sweep for the dev loop: it prints that it did and
# exits 3 -- green but NOT a release gate, so `runall.sh && deploy` can never pass on it.
# QM-084: the mutation set is itself a gate. An unappliable mutant (INVALID) used
# to print, exit 0 and read as `survived=0` -- a behaviour nothing proved. The
# sweep names the script, the failing mutant tags and any missing anchor, and a
# release cannot ship on a broken mutant set.
if [ "${FACTEUR_FAST:-0}" = "1" ]; then
    fast=1
    echo "== mutations.sh :: SKIPPED (FACTEUR_FAST=1) -- NOT the release gate; runall will exit 3, never 0 =="
else
echo "== mutations.sh (every mutation script must apply and be caught) =="
mt0=$SECONDS
mut="$(bash "$HERE/mutations.sh" 2>&1)"; mrc=$?
# only what needs a human: failures, skips and the totals (a per-script `ok` list under head -40 once hid every
# result after the 40th script)
printf '%s\n' "$mut" | grep -E '^(FAIL|skip |mutations:|note:)' | head -60
echo "== mutations.sh :: scripts=$(printf '%s\n' "$mut" | grep -c '^ok ') invalid=$(printf '%s\n' "$mut" | sed -n 's/.*invalid=\([0-9]*\).*/\1/p' | tail -1) exit=$mrc in $((SECONDS - mt0))s =="
[ "$mrc" = 0 ] || bad=1
fi

if [ "$bad" != 0 ]; then
    echo "== runall: FAILED (a gate above is red) =="
    exit 1
fi
if [ "${fast:-0}" = "1" ]; then
    echo "== runall: FAST gates green -- the mutation sweep did NOT run, this is not a release gate (exit 3) =="
    exit 3
fi
echo "== runall: every gate green =="
exit 0
