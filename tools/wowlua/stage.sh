#!/bin/bash
# stage.sh -- build a throwaway wowlua package from a Facteur tree.
#
#   bash tools/wowlua/stage.sh [SRC_DIR] [STAGE_DIR]
#
# SRC_DIR defaults to src/Facteur (pass the INSTALL dir to test what the player runs, or a
# mutated copy). STAGE_DIR defaults to scratch/wowlua-stage and is wiped first.
#
# wowlua wants a package (wowlua.json + src/) and generates its own TOC. `wowlua init`
# adopts an addon by MOVING its files and writing a manifest, so it only ever runs on the
# staged COPY, never in the repo: the repo layout, the real .toc and the deploy script
# stay exactly as they are. The load order is read back out of the .toc by init, so a card
# that adds a file needs no change here.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
SRC="${1:-$REPO/src/Facteur}"
STAGE="${2:-$REPO/scratch/wowlua-stage}"
WOWLUA="$(bash "$HERE/ensure-wowlua.sh")"

[ -f "$SRC/Facteur.toc" ] || { echo "stage: no Facteur.toc in $SRC" >&2; exit 2; }
rm -rf "$STAGE"; mkdir -p "$STAGE/Facteur"
# copy the tree, then drop backups (the install carries .bak-* twins; wowlua must not load them)
cp -r "$SRC"/. "$STAGE/Facteur/"
find "$STAGE/Facteur" -name '*.bak*' -delete
rm -rf "$STAGE/Facteur/dist" "$STAGE/Facteur/backups"   # the install keeps ~340 old .lua copies in backups/

cd "$STAGE/Facteur"
"$WOWLUA" init --quiet >/dev/null
# the emulated client must load Blizzard's real FrameXML: without it GameFontNormal & co do
# not exist and every FontString the addon creates reports "Font not set" (an emulator
# artefact, not an addon bug -- found the hard way on 2026-12-05).
python3 -I - <<'PY'
import json
d = json.load(open("wowlua.json", encoding="utf-8"))
d.setdefault("test", {})["blizzard-ui"] = True
json.dump(d, open("wowlua.json", "w", encoding="utf-8"), indent=2)
PY

# tests + profiles + goldens come from the repo; the stage is disposable
mkdir -p tests
cp -r "$HERE/tests/." tests/
echo "$STAGE/Facteur"
