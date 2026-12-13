#!/bin/bash
# render-qm245.sh -- QM-245's evidence: the SETTINGS page at BOTH ends of the
# scale, drawn by the emulated client, so the two rows are judged by eye and not
# only by a geometry assertion.
#
#   bash tools/media/render-qm245.sh          # writes PNGs to tools/media/qm245/
#   then LOOK at each PNG -- a render is evidence for the eye, not for a check
#
# Two shots, each one test of tools/wowlua/tests/qm245.test.wowlua:
#
#   qm245-064-settings.png   SETTINGS at uiScale 0.64 (the player's own scale):
#                            SESSION DIGEST with its hint, then FADE with the
#                            slider and its hint, two separate rows
#   qm245-100-settings.png   the same page at uiScale 1.0
#
# The scale goes through the client's own `uiScale` CVar, not the world profile
# (which only takes the game's slider values, 0.65+) -- the same recipe as
# render-qm243.sh -- and every test asserts the effective scale it asked for, so
# a render that silently stayed at another scale is a red run.
#
# `--scale 2` doubles the screen so the checkbox, the thumb and the hint lines
# are judged by eye.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
OUT="$HERE/qm245"
[ -f "$REPO/src/Facteur/Facteur.toc" ] || { echo "render-qm245: run this from the repo (no src/Facteur)" >&2; exit 2; }
WOWLUA="$(bash "$REPO/tools/wowlua/ensure-wowlua.sh")" || { echo "render-qm245: no wowlua" >&2; exit 2; }
mkdir -p "$OUT"
rm -f "$OUT"/qm245-*.png          # a stale PNG from another run must not count

STAGE="$REPO/scratch/qm245-render"
bash "$REPO/tools/wowlua/stage.sh" "$REPO/src/Facteur" "$STAGE" >&2

# A RED TEST REFUSES TO MAKE A PNG: `screenshot` writes its frame whatever the
# assertions said (one of these shots was already produced from a failing run),
# so the tests are run first and `set -e` aborts on their exit code.
( cd "$STAGE/Facteur" && "$WOWLUA" test --flavor camelot --color never \
    tests/qm245.test.wowlua ) >&2

shot() {   # shot <file-name> <exact test name>
  local png="$OUT/qm245-$1.png" name="$2"
  rm -f "$png"
  ( cd "$STAGE/Facteur" || exit 2
    "$WOWLUA" screenshot --frame FacteurFrame --test "$name" --scale 2 \
      -o "$png" "tests/qm245.test.wowlua" >&2 )
  [ -s "$png" ] || { echo "render-qm245: $png missing" >&2; exit 3; }
}

shot 064-settings "SETTINGS at 0.64: the digest row and the fade row apart"
shot 100-settings "SETTINGS at 1.0: the digest row and the fade row apart"

made=$(find "$OUT" -name 'qm245-*.png' | wc -l | tr -d ' ')
echo "render-qm245: $made PNGs in $OUT"
[ "$made" = "2" ] || { echo "render-qm245: expected 2 PNGs, found $made" >&2; exit 4; }
ls -l "$OUT"
