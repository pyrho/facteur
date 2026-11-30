#!/bin/bash
# toccheck.sh -- Quartermaster.toc and the tree must agree, both ways.
#
#   1. every file the toc loads exists on disk  -> a toc line naming a missing
#      file stops the WHOLE addon from loading in the client (not just that file);
#   2. every .lua in the tree is loaded by the toc -> an unlisted file is dead
#      code that ships and never runs.
#
# Usage:  bash tools/harness/toccheck.sh [src dir]
#         (default: the repo's src/Quartermaster)
# Exit:   0 = agree, 1 = at least one mismatch, 2 = no toc found.
# Cheap and offline: reads two sets of names, no game files, no node.
set -u

DIR="${1:-$(cd "$(dirname "$0")/../../src/Quartermaster" && pwd)}"
TOC="$DIR/Quartermaster.toc"
[ -f "$TOC" ] || { echo "FAIL  no toc at $TOC"; exit 2; }

bad=0

# 1. listed -> present on disk
while IFS= read -r line; do
    line="${line%$'\r'}"                       # CRLF tocs are common on Windows
    [ -z "$line" ] && continue
    case "$line" in \#*) continue ;; esac
    rel="${line//\\//}"
    [ -f "$DIR/$rel" ] || { echo "FAIL  listed in the toc, missing on disk: $rel"; bad=1; }
done < "$TOC"

# 2. present on disk -> listed in the toc
listed="$(sed 's/\\/\//g' "$TOC")"
while IFS= read -r f; do
    rel="${f#"$DIR"/}"
    printf '%s\n' "$listed" | grep -qxF "$rel" \
        || { echo "FAIL  .lua not listed in the toc: $rel"; bad=1; }
done < <(find "$DIR" -name '*.lua' | sort)

if [ "$bad" = 0 ]; then
    echo "OK    toc: $(grep -c '\.lua$' "$TOC") files listed, every one on disk, every .lua listed"
fi
exit "$bad"
