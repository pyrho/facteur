#!/bin/bash
# deploy-qm014.sh -- copy the working tree into the Forever install, backing up
# every file it overwrites with a .bak-<version> suffix (never clobbering an
# older deploy's backups). Prints one line per file and the version it shipped.
set -eu
SRC="/c/Users/black/wow-addons/quartermaster/src/Quartermaster"
DST="/c/Program Files (x86)/Battle.net/World of Warcraft/_forever_/Interface/AddOns/Quartermaster"
VER="$1"
[ -n "$VER" ] || { echo "usage: deploy-qm014.sh <version>"; exit 2; }

cd "$SRC"
files="$(find . -type f \( -name '*.lua' -o -name '*.toc' \) | sed 's|^\./||')"
n=0; backed=0
for f in $files; do
    mkdir -p "$DST/$(dirname "$f")"
    if [ -f "$DST/$f" ]; then
        if ! cmp -s "$SRC/$f" "$DST/$f"; then
            cp "$DST/$f" "$DST/$f.bak-$VER"
            backed=$((backed + 1))
            echo "updated (backup .bak-$VER): $f"
        else
            echo "same: $f"
        fi
    else
        echo "new: $f"
    fi
    cp "$SRC/$f" "$DST/$f"
    n=$((n + 1))
done
echo "copied $n file(s), $backed backup(s) taken"
echo "installed version: $(grep '^## Version' "$DST/Quartermaster.toc")"
echo "installed ns.version: $(grep '^ns.version' "$DST/Core/Core.lua")"
