#!/bin/bash
# run-linux.sh -- the emulated-client UI layer ON LINUX: build a throwaway wowlua package from a
# Facteur tree and run tools/wowlua/tests against it, with the host's glibc side-loaded if needed.
#
#   bash tools/wowlua/run-linux.sh [SRC_DIR] [FILTER...]     # default src/Facteur
#   BLESS=1 bash tools/wowlua/run-linux.sh [SRC_DIR]         # rewrite the goldens, copy them back
#
# It stages and runs exactly like run.sh (Windows): `test --flavor camelot --color never`, and
# `-u` under BLESS=1. What differs is only the binary and the paths -- ensure-wowlua.sh picks the
# GNU tarball under ~/.local/facteur-tooling and, when the host glibc is older than the binary's
# floor (Debian 13 = 2.41, wowlua wants 2.43+), hands back a wrapper that side-loads a pinned
# libc6. Extra arguments are passed to wowlua as test filters (`path::name` selects one test).
#
# WOWLUA_WOW_PATH is LEFT UNSET: that variable points wowlua at a Windows game install. With
# `test.blizzard-ui = true` (stage.sh sets it) wowlua pulls Blizzard's camelot FrameXML from its
# own cache (~/.wowlua/cache/blizzard-ui), so no game client is needed for UI screenshots. Set it
# yourself only to render with the player's real fonts/textures.
#
# Prints PASS / FAIL / SKIPPED counts and exits 1 unless: >= 1 test ran, 0 failed, no compile
# error. (House rule 1: count lines, never trust an exit code -- a run that executed ZERO tests
# must not read as green; that is what `wowlua test` without --flavor does.)
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
SRC="${1:-$REPO/src/Facteur}"; [ $# -gt 0 ] && shift
FILTERS=("$@")
unset WOWLUA_WOW_PATH

WOWLUA="$(bash "$HERE/ensure-wowlua.sh")" || { echo "FAIL wowlua: could not install the pinned binary (see above)"; exit 2; }
STAGE="$(bash "$HERE/stage.sh" "$SRC" "${STAGE_DIR:-$REPO/scratch/wowlua-stage}")" || { echo "FAIL wowlua: staging failed"; exit 2; }
cd "$STAGE" || exit 2

ARGS=(test --flavor camelot --color never)
[ "${BLESS:-0}" = "1" ] && ARGS+=(-u)
ARGS+=("${FILTERS[@]}")

LOG="${WOWLUA_LOG:-$STAGE/../wowlua-run.log}"
"$WOWLUA" "${ARGS[@]}" > "$LOG" 2>&1
rc=$?

# one line per test: the emulator prints a check mark / cross under each file
passed=$(grep -c -E '^[[:space:]]+✓' "$LOG")
failed=$(grep -c -E '^[[:space:]]+✗' "$LOG")
# a skipped test renders as `- name (reason)`: counted and printed, so an OPEN DEFECT parked
# behind @skip can never read as a clean pass (the reason is the card that will un-skip it).
skipped=$(grep -c -E '^[[:space:]]+-[[:space:]]' "$LOG")
compile=$(grep -c -E 'it does not compile|^error\[E0' "$LOG")
grep -E '^[[:space:]]+(✓|✗)|^[[:space:]]+-[[:space:]]|^ (PASS|FAIL) |^[[:space:]]+(wowlua/|at tests/|expected |mock\.|attempt to)' "$LOG" | sed 's/^/  /' | cut -c1-260 | head -80
echo "== wowlua :: PASS=$passed FAIL=$failed SKIPPED=$skipped compile_errors=$compile exit=$rc =="
echo "== full run log: $LOG =="

if [ "$passed" = 0 ]; then
  echo "== ZERO TESTS RAN -- counted as FAIL, never as green (missing --flavor is the usual cause) =="
fi
if [ "${BLESS:-0}" = "1" ] && [ "$failed" = 0 ]; then
  for d in __screenshots__ __snapshots__; do
    [ -d "$STAGE/tests/$d" ] && { mkdir -p "$HERE/tests/$d"; cp -r "$STAGE/tests/$d/." "$HERE/tests/$d/"; }
  done
  echo "blessed: goldens copied to tools/wowlua/tests/ (LOOK at them before you commit)"
fi
# failures leave actual/diff PNGs beside the golden: surface where
find "$STAGE/tests" -name '*.diff.png' 2>/dev/null | sed 's/^/  diff: /' | head -25

if [ "$failed" != 0 ] || [ "$compile" != 0 ] || [ "$passed" = 0 ]; then exit 1; fi
exit 0
