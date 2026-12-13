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

# ------------------------------------------------------- QM-235: the real face
# The player runs EllesmereUI with Expressway as his global font, and Facteur's
# Skin reads the face from that suite (UI/Skin.lua ResolveFontPath: S.GetFont,
# then EllesmereUI.GetFontPath / .EXPRESSWAY). The emulator has no EllesmereUI,
# so without this every render measured FRIZQT -- a face his client never draws.
# `stub/EllesmereUI` (test corpus, never src/) answers those readers and is
# loaded as `test.addons`; the real Expressway.TTF is copied in beside it so the
# renderer can load the file, not just the path. The disk name is the player's
# own (`Expressway.TTF`), and the string the stub answers is the one the real
# reader returns -- S.GetFont -> ResolveFontName -> FONT_FILES -> `Expressway.TTF`
# (EllesmereUI_Fonts.lua:17/:259/:313). EUI's global `EXPRESSWAY` constant spells
# the same file lowercase (`Expressway.ttf`, EllesmereUI.lua:377); wowlua, like
# the client, opens an addon's font by folder + name case-insensitively
# (wowlua-engine-core text.rs `addon_font`), so both load the same face.
#
# The FOLDER and the FONT are staged on every run, the REGISTRATION is not:
# STUB_ELLESMERE=0 only drops `test.addons`, so the FRIZQT comparison run still
# has the file in the tree and a pin can tell "the stub is gone" (the drawn face
# stays FRIZQT) from "this machine has no font" (nothing to measure with).
ORIGIN="$(pwd)"          # the package root, after `cd`
STUB="${STUB_ELLESMERE:-1}"
mkdir -p "$ORIGIN/_qm235"
cp -r "$HERE/stub/EllesmereUI" "$ORIGIN/_qm235/EllesmereUI"
face=false
FONT_SRC="${ELLESMERE_FONT:-}"
if [ -z "$FONT_SRC" ]; then
  for cand in \
    "/home/pyrho/projects/EllesmereUI/media/fonts/Expressway.TTF" \
    "${WOWLUA_WOW_PATH:-}/_forever_/Interface/AddOns/EllesmereUI/media/fonts/Expressway.TTF" \
    "${WOWLUA_WOW_PATH:-}/Interface/AddOns/EllesmereUI/media/fonts/Expressway.TTF" \
    "C:/Program Files (x86)/Battle.net/World of Warcraft/_forever_/Interface/AddOns/EllesmereUI/media/fonts/Expressway.TTF" ; do
    if [ -f "$cand" ]; then FONT_SRC="$cand"; break; fi
  done
fi
if [ -n "$FONT_SRC" ] && [ -f "$FONT_SRC" ]; then
  mkdir -p "$ORIGIN/_qm235/EllesmereUI/media/fonts"
  cp "$FONT_SRC" "$ORIGIN/_qm235/EllesmereUI/media/fonts/Expressway.TTF"
  face=true
  echo "stage: Expressway.TTF from $FONT_SRC" >&2
else
  echo "stage: NO Expressway.TTF (ELLESMERE_FONT=/path/to/Expressway.TTF) -- a width pin will SKIP" >&2
fi
if [ "$STUB" != "1" ]; then
  echo "stage: EllesmereUI stub NOT registered -- this run measures the emulator's FRIZQT, not his face" >&2
fi

# the emulated client must load Blizzard's real FrameXML: without it GameFontNormal & co do
# not exist and every FontString the addon creates reports "Font not set" (an emulator
# artefact, not an addon bug -- found the hard way on 2026-12-05).
python3 -I - "$STUB" <<'PY'
import json, sys
d = json.load(open("wowlua.json", encoding="utf-8"))
t = d.setdefault("test", {})
t["blizzard-ui"] = True
if sys.argv[1] == "1":
    t["addons"] = ["_qm235/EllesmereUI"]
json.dump(d, open("wowlua.json", "w", encoding="utf-8"), indent=2)
PY

# tests + profiles + goldens come from the repo; the stage is disposable
mkdir -p tests
cp -r "$HERE/tests/." tests/

# --------------------------------------------------------------- machine facts
# Whether THIS machine can judge a PIXEL (a screenshot golden). wowlua draws the
# client's own TEXTURES from a game installation, and it reads one only through
# WOWLUA_WOW_PATH. A pixel assert parks itself behind @skip when the answer is
# "no" (tests/machine.wowlua, generated here and never committed), so a golden
# this machine cannot judge counts in SKIPPED with its reason instead of passing
# or failing on a colour it never had.
#
# QM-221: FONTS ARE NOT TEXTURES. Since 2026-12-12 the gateway holds the player's
# own 20 TTFs at ~/.wowlua/wowpath and the runners hand that path to wowlua, so
# "a path was given" stopped meaning "a client is here": the fonts make every
# MEASUREMENT real (that is why they are used), while the item icons still fall
# back to the magenta placeholder. textures.sh owns that question -- the client's
# CASC index/archive pair is what a pixel assert needs -- so a bless in run.sh and
# the skip here can never disagree.
read -r textures why < <(bash "$HERE/textures.sh" "${WOWLUA_WOW_PATH:-}")
why="WOWLUA_WOW_PATH=${WOWLUA_WOW_PATH:-unset}: $why"
{
  echo "-- GENERATED by tools/wowlua/stage.sh at every run -- do not commit this file."
  echo "-- Whether this machine draws with the client's own texture data (see stage.sh)."
  echo "export const clientTextures = $textures"
  echo 'export const pixelReason = "no client texture data — pixel truth waits on QM-220"'
} > tests/machine.wowlua
echo "stage: client textures = $textures ($why)" >&2

# ------------------------------------------------------- QM-235: the face facts
# Whether this run has EllesmereUI's stub AND the real Expressway.TTF in the
# stage. A pin that needs to MEASURE his face (a width, a glyph) may only run
# when both are there; without them it is a visible SKIP with this reason, never
# a pass. The path assertion itself runs with the stub alone (the path is a
# string even where the file is missing).
{
  echo "-- GENERATED by tools/wowlua/stage.sh at every run -- do not commit this file."
  echo "-- QM-235: the player's face, as this stage has it."
  echo "export const stubbed = $([ "$STUB" = "1" ] && echo true || echo false)"
  echo "export const expressway = $face"
  echo 'export const expresswayPath = "Interface\\AddOns\\EllesmereUI\\media\\fonts\\Expressway.TTF"'
  echo "export const stubReason = \"QM-235: EllesmereUI stub off (STUB_ELLESMERE=0) — the FRIZQT comparison run\""
  echo "export const fontReason = \"QM-235: no Expressway.TTF staged (ELLESMERE_FONT=/path/to/Expressway.TTF)\""
} > tests/face.wowlua
echo "stage: EllesmereUI stub=$STUB, Expressway file=$face" >&2

echo "$STAGE/Facteur"
