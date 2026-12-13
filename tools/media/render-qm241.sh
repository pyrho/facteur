#!/bin/bash
# render-qm241.sh -- QM-241's evidence: the auction panel's CAP WATCH block, at
# the player's OWN UI scale (0.64) and in his own face (EllesmereUI's
# Expressway, staged by tools/wowlua/stage.sh since QM-235).
#
#   bash tools/media/render-qm241.sh
#
# Writes ONE PNG to tools/media/qm241/. The picture is taken of the AH panel
# frame itself, after tools/wowlua/tests/qm241-ts064.test.wowlua has left it open
# with two orders under their cap (6s 30c <= 12s, 1s 5c <= 4s) -- and every
# assertion in that test (the two rows, the gap order, the sentence text, the
# caption above the first row) still runs, so a panel that draws nothing is a red
# run, not a blank PNG.
#
# What it does NOT prove: that the block looks right. Item icons and template art
# draw as the emulator's magenta placeholders (no CASC on this host), and the
# look is judged in the player's client, from a zip. Alignment, spacing, the
# 0.64 face and the block's place in the panel's stack are what this shows.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
OUT="$HERE/qm241"
STAGE="$REPO/scratch/wowlua-qm241"
PNG="$OUT/qm241-capwatch-064.png"
[ -f "$REPO/src/Facteur/Facteur.toc" ] || { echo "render-qm241: run this from the repo (no src/Facteur)" >&2; exit 2; }
WOWLUA="$(bash "$REPO/tools/wowlua/ensure-wowlua.sh")" || { echo "render-qm241: no wowlua" >&2; exit 2; }

mkdir -p "$OUT"
rm -f "$PNG"                      # a stale PNG must not be handed in as this run's
# the player's own fonts, as run-linux.sh hands them over (QM-221) -- measurements
# and glyphs are then his, while the item icons stay placeholders (no CASC here)
if [ -z "${WOWLUA_WOW_PATH:-}" ] && [ -d "$HOME/.wowlua/wowpath/Fonts" ]; then
    export WOWLUA_WOW_PATH="$HOME/.wowlua/wowpath"
fi
bash "$REPO/tools/wowlua/stage.sh" "$REPO/src/Facteur" "$STAGE" >&2

cd "$STAGE/Facteur" || exit 2
"$WOWLUA" screenshot --frame FacteurAuctionPanel --test "CAP WATCH at 0.64" \
    --scale 2 -o "$PNG" tests/qm241-ts064.test.wowlua >&2

[ -s "$PNG" ] || { echo "render-qm241: $PNG missing" >&2; exit 3; }
echo "render-qm241: $PNG"
ls -l "$PNG"
