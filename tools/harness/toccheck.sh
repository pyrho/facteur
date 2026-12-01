#!/bin/bash
# toccheck.sh -- Facteur.toc and the tree must agree, both ways.
#
#   1. every file the toc loads exists on disk  -> a toc line naming a missing
#      file stops the WHOLE addon from loading in the client (not just that file);
#   2. every .lua in the tree is loaded by the toc -> an unlisted file is dead
#      code that ships and never runs;
#   3. the toc's IDENTITY matches the folder (QM-047): <Folder>/<Folder>.toc,
#      ## Title: <Folder>, ## SavedVariables: <Folder>DB. WoW names the saved
#      file after the folder and the global after the toc line, so a mismatch
#      silently orphans the database.
#   4. every load line is LOADABLE (QM-056): Lua or XML only. A texture line
#      (Media\FacteurIcon32.tga) is handed to the code loader and takes the
#      whole addon down with it -- textures are drawn by path from Lua.
#   5. the VERSION PAIR holds (QM-086): ## Version: == ns.version, and the
#      version ranks at or above the 0.12.0 floor. Mutants for it live in
#      mutate-versionpair.py, so the rule cannot rot back to a comment.
#
# Usage:  bash tools/harness/toccheck.sh [src dir]
#         (default: the repo's src/Facteur)
# Exit:   0 = agree, 1 = at least one mismatch, 2 = no toc found.
# Cheap and offline: reads two sets of names, no game files, no node.
set -u

DIR="${1:-$(cd "$(dirname "$0")/../../src/Facteur" && pwd)}"
DIR="${DIR%/}"
BASE="$(basename "$DIR")"
TOC="$DIR/$BASE.toc"
[ -f "$TOC" ] || { echo "FAIL  no toc at $TOC"; exit 2; }

bad=0

# 0. identity: folder name, toc file name, title and saved-variables global
TITLE="$(sed -n 's/^## Title:[[:space:]]*//p' "$TOC" | head -1 | tr -d '\r')"
SAVED="$(sed -n 's/^## SavedVariables:[[:space:]]*//p' "$TOC" | head -1 | tr -d '\r')"
[ "$TITLE" = "$BASE" ] \
    || { echo "FAIL  ## Title: '$TITLE' does not match the folder '$BASE'"; bad=1; }
[ "$SAVED" = "${BASE}DB" ] \
    || { echo "FAIL  ## SavedVariables: '$SAVED' is not '${BASE}DB' (folder-derived)"; bad=1; }

# 0b. the VERSION PAIR (QM-086): ## Version: in the toc and ns.version in
# Core/Core.lua are ONE number in two places, and both are read by different
# eyes -- the client shows the toc one in the addon list, the debug header prints
# the code one. A one-sided bump ships a build that lies about itself.
# The 0.12.0 floor is a FLOOR, not a snapshot: a ship to 1.0.0 must stay green,
# and only a version that goes BACKWARDS (or loses its triple) fails. Same rank
# as debug.lua's baseline check, so the two gates cannot disagree.
VERSION_FLOOR="0.12.0"
TOCVER="$(sed -n 's/^## Version:[[:space:]]*//p' "$TOC" | head -1 | tr -d '\r' | sed 's/[[:space:]]*$//')"
CORE="$DIR/Core/Core.lua"
COREVER=""
[ -f "$CORE" ] && COREVER="$(sed -n 's/^[[:space:]]*ns\.version[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$CORE" | head -1 | tr -d '\r')"
[ -n "$TOCVER" ] || { echo "FAIL  the toc has no ## Version: line"; bad=1; }
[ -n "$COREVER" ] || { echo "FAIL  no ns.version = \"x.y.z\" in Core/Core.lua"; bad=1; }
if [ -n "$TOCVER" ] && [ -n "$COREVER" ] && [ "$TOCVER" != "$COREVER" ]; then
    echo "FAIL  version pair: ## Version: '$TOCVER' != ns.version '$COREVER' in Core/Core.lua"
    bad=1
fi
# x.y.z -> one comparable integer (0.12.0 = 1200); empty when it is not a triple
vrank() {
    printf '%s' "$1" | awk -F. 'NF == 3 && $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]+$/ \
        { printf "%d", $1 * 10000 + $2 * 100 + $3; exit } { print "" }'
}
if [ -n "$COREVER" ]; then
    VR="$(vrank "$COREVER")"
    VF="$(vrank "$VERSION_FLOOR")"
    if [ -z "$VR" ]; then
        echo "FAIL  ns.version '$COREVER' is not an x.y.z triple"
        bad=1
    elif [ "$VR" -lt "$VF" ]; then
        echo "FAIL  version '$COREVER' is below the $VERSION_FLOOR floor (a floor, not a snapshot: newer is fine)"
        bad=1
    fi
fi

# 1. listed -> present on disk
while IFS= read -r line; do
    line="${line%$'\r'}"                       # CRLF tocs are common on Windows
    [ -z "$line" ] && continue
    case "$line" in \#*) continue ;; esac
    rel="${line//\\//}"
    # QM-056 (4th rule): a toc line names something the client LOADS, i.e. Lua
    # or XML. A texture line (Media\FacteurIcon32.tga) is not loadable -- the
    # client hands it to the Lua loader and the whole addon fails to load.
    # Textures are drawn by path from Lua instead; keep them out of the toc.
    case "${rel,,}" in
        *.lua|*.xml) ;;
        *) echo "FAIL  the toc lists a file the client cannot load: $rel (only .lua/.xml load)"; bad=1 ;;
    esac
    [ -f "$DIR/$rel" ] || { echo "FAIL  listed in the toc, missing on disk: $rel"; bad=1; }
done < "$TOC"

# 2. present on disk -> listed in the toc
listed="$(sed 's/\\/\//g' "$TOC")"
while IFS= read -r f; do
    rel="${f#"$DIR"/}"
    printf '%s\n' "$listed" | grep -qxF "$rel" \
        || { echo "FAIL  .lua not listed in the toc: $rel"; bad=1; }
done < <(find "$DIR" -name '*.lua' -not -name '*.bak*' -not -path '*/backups/*' -not -path '*/scratch/*' | sort)

if [ "$bad" = 0 ]; then
    echo "OK    toc: $BASE.toc, Title/SavedVariables identity, version pair $TOCVER (floor $VERSION_FLOOR), $(grep -c '\.lua$' "$TOC") files listed, every one on disk, every .lua listed"
fi
exit "$bad"
