#!/bin/bash
# render-qm243.sh -- QM-243's evidence: the window FADE, at the player's own UI
# scale (0.64), drawn by the emulated client in his face (EllesmereUI's
# Expressway, which stage.sh stages from his real install).
#
#   bash tools/media/render-qm243.sh          # writes PNGs to tools/media/qm243/
#   then LOOK at each PNG -- a render is evidence for the eye, not for a check
#
# Three shots, each one test of tools/wowlua/tests/qm243.test.wowlua:
#
#   qm243-064-settings.png   SETTINGS with the FADE row, slider dragged to 85 %,
#                            the cursor off the window: the page itself at 85 %
#   qm243-064-fade60.png     the ITEMS page at 60 % (what the slider is for)
#   qm243-064-fade100.png    the same page at 100 % (the default; what hover gives)
#
# The scale goes through the client's own `uiScale` CVar, not the world profile
# (which only takes the game's slider values, 0.65+) -- same recipe as
# render-qm235.sh, and every test asserts the effective scale, so a render that
# silently stayed at another scale is a red run, not a screenshot.
#
# `--scale 2` doubles the screen so the slider's track and thumb are judged by
# eye, not by faith.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
OUT="$HERE/qm243"
[ -f "$REPO/src/Facteur/Facteur.toc" ] || { echo "render-qm243: run this from the repo (no src/Facteur)" >&2; exit 2; }
WOWLUA="$(bash "$REPO/tools/wowlua/ensure-wowlua.sh")" || { echo "render-qm243: no wowlua" >&2; exit 2; }
mkdir -p "$OUT"
rm -f "$OUT"/qm243-*.png          # a stale PNG from another run must not count

STAGE="$REPO/scratch/qm243-render"
bash "$REPO/tools/wowlua/stage.sh" "$REPO/src/Facteur" "$STAGE" >&2

shot() {   # shot <file-name> <exact test name>
  local png="$OUT/qm243-064-$1.png" name="$2"
  rm -f "$png"
  ( cd "$STAGE/Facteur" || exit 2
    "$WOWLUA" screenshot --frame FacteurFrame --test "$name" --scale 2 \
      -o "$png" "tests/qm243.test.wowlua" >&2 )
  [ -s "$png" ] || { echo "render-qm243: $png missing" >&2; exit 3; }
}

shot settings "SETTINGS at 0.64 with the slider at 85%"
shot fade60   "the window at 60%"
shot fade100  "the window at 100%"

made=$(find "$OUT" -name 'qm243-*.png' | wc -l | tr -d ' ')
echo "render-qm243: $made PNGs in $OUT"
[ "$made" = "3" ] || { echo "render-qm243: expected 3 PNGs, found $made" >&2; exit 4; }
ls -l "$OUT"
