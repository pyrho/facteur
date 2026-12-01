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
    echo "OK    toc: $BASE.toc, Title/SavedVariables identity, $(grep -c '\.lua$' "$TOC") files listed, every one on disk, every .lua listed"
fi
exit "$bad"
