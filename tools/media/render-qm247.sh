#!/bin/bash
# render-qm247.sh -- QM-247's evidence: the ITEMS page under every tab at a fade
# below 100 %, drawn by the emulated client at the player's own UI scale (0.64).
#
#   bash tools/media/render-qm247.sh          # writes PNGs to tools/media/qm247/
#   then LOOK at each PNG -- a render is evidence for the eye, not for a check
#
# Four shots, each one test of tools/wowlua/tests/qm247.test.wowlua, all on a
# 65 % fade -- the value in the player's report:
#
#   qm247-064-items.png     ITEMS at 0.65 (the items view IS the page)
#   qm247-064-orders.png    ORDERS at 0.65
#   qm247-064-stock.png     STOCK at 0.65
#   qm247-064-settings.png  SETTINGS at 0.65 -- the tab he photographed: the
#                           ITEMS content (chips, keep counts, the list, FILL MAIL
#                           / REFRESH) must not be visible through the panel
#
# The scale goes through the client's own `uiScale` CVar, not the world profile
# (which only takes the game's slider values, 0.65+) -- same recipe as
# render-qm243.sh / render-qm245.sh -- and every test asserts the effective
# scale, so a render that silently stayed at another scale is a red run.
#
# `--scale 2` doubles the screen so the panel edges and the page grounds are
# judged by eye, not by faith.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
OUT="$HERE/qm247"
[ -f "$REPO/src/Facteur/Facteur.toc" ] || { echo "render-qm247: run this from the repo (no src/Facteur)" >&2; exit 2; }
WOWLUA="$(bash "$REPO/tools/wowlua/ensure-wowlua.sh")" || { echo "render-qm247: no wowlua" >&2; exit 2; }
mkdir -p "$OUT"
rm -f "$OUT"/qm247-*.png          # a stale PNG from another run must not count

STAGE="$REPO/scratch/qm247-render"
bash "$REPO/tools/wowlua/stage.sh" "$REPO/src/Facteur" "$STAGE" >&2

# A RED TEST REFUSES TO MAKE A PNG: `screenshot` writes its frame whatever the
# assertions said, so the tests are run first and `set -e` aborts on their exit
# code.
( cd "$STAGE/Facteur" && "$WOWLUA" test --flavor camelot --color never \
    tests/qm247.test.wowlua ) >&2

shot() {   # shot <file-name> <exact test name>
  local png="$OUT/qm247-064-$1.png" name="$2"
  rm -f "$png"
  ( cd "$STAGE/Facteur" || exit 2
    "$WOWLUA" screenshot --frame FacteurFrame --test "$name" --scale 2 \
      -o "$png" "tests/qm247.test.wowlua" >&2 )
  [ -s "$png" ] || { echo "render-qm247: $png missing" >&2; exit 3; }
}

shot items    "ITEMS at 0.64 on a 65% fade"
shot orders   "ORDERS at 0.64 on a 65% fade"
shot stock    "STOCK at 0.64 on a 65% fade"
shot settings "SETTINGS at 0.64 on a 65% fade"

made=$(find "$OUT" -name 'qm247-*.png' | wc -l | tr -d ' ')
echo "render-qm247: $made PNGs in $OUT"
[ "$made" = "4" ] || { echo "render-qm247: expected 4 PNGs, found $made" >&2; exit 4; }
ls -l "$OUT"
