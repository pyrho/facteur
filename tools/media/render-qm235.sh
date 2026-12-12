#!/bin/bash
# render-qm235.sh -- QM-235's evidence: the four pages at two UI scales, in the
# PLAYER's face (EllesmereUI's Expressway) and, for comparison, the emulator's
# FRIZQT default. Writes 16 PNGs to tools/media/qm235/.
#
#   bash tools/media/render-qm235.sh
#
# Why the pair: before QM-235 the emulator had no EllesmereUI, so Skin's
# ResolveFontPath answered nil and every render measured FRIZQT -- a face the
# player never sees. `stage.sh` now stages the test-corpus stub
# (tools/wowlua/stub/EllesmereUI) as a `test.addons` entry plus his real
# Expressway.TTF; STUB_ELLESMERE=0 stages the same tree without the stub.
#
# Scale: 0.64 is the player's OWN scale, set in each test through the client's
# `uiScale` CVar (the world profile only takes slider values, 0.65+). 100 is the
# other end, for a readable comparison.
#
# A screenshot is taken of the WINDOW (`--frame FacteurFrame`), after one test
# of tools/wowlua/tests/qm235-ts0{64,100}.test.wowlua has left that page open.
# `--scale 2` doubles the screen size so the glyphs can be judged by eye.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
OUT="$HERE/qm235"
[ -f "$REPO/src/Facteur/Facteur.toc" ] || { echo "render-qm235: run this from the repo (no src/Facteur)" >&2; exit 2; }
WOWLUA="$(bash "$REPO/tools/wowlua/ensure-wowlua.sh")" || { echo "render-qm235: no wowlua" >&2; exit 2; }
mkdir -p "$OUT"
rm -f "$OUT"/qm235-*.png          # a stale PNG from another scale must not count

PAGES="ORDERS STOCK ITEMS SETTINGS"
SCALES="064:qm235-ts064.test.wowlua 100:qm235-ts100.test.wowlua"

render_face() {
  local face="$1" stub="$2" stage="$REPO/scratch/qm235-$1"
  STUB_ELLESMERE="$stub" bash "$REPO/tools/wowlua/stage.sh" "$REPO/src/Facteur" "$stage" >&2
  ( cd "$stage/Facteur" || exit 2
    for sp in $SCALES; do
      local scale="${sp%%:*}" file="${sp#*:}"
      for page in $PAGES; do
        local faceword="${page,,}"
        local png="$OUT/qm235-$face-$scale-$faceword.png"
        "$WOWLUA" screenshot --frame FacteurFrame --test "$page" --scale 2 -o "$png" "tests/$file" >&2
        [ -s "$png" ] || { echo "render-qm235: $png missing" >&2; exit 3; }
      done
    done
  )
}

# his face, then the FRIZQT default: the two sets must LOOK different
render_face expressway 1
render_face frizqt 0

made=$(find "$OUT" -name 'qm235-*.png' | wc -l | tr -d ' ')
echo "render-qm235: $made PNGs in $OUT"
[ "$made" = "16" ] || { echo "render-qm235: expected 16 PNGs, found $made" >&2; exit 4; }
ls -l "$OUT"
