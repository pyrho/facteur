#!/bin/bash
# deploy.sh <from-version-suffix> -- copy src/Quartermaster over the game install,
# backing up every overwritten file as <name>.bak-<from-version-suffix>.
# Refuses to clobber an existing backup with the same suffix.
set -u
SUFFIX="${1:?usage: deploy.sh <from-version-suffix>   e.g. 0.19.3}"
SRC="/c/Users/black/wow-addons/quartermaster/src/Quartermaster"
DST="/c/Program Files (x86)/Battle.net/World of Warcraft/_forever_/Interface/AddOns/Quartermaster"

[ -d "$SRC" ] || { echo "FAIL no src at $SRC"; exit 2; }
[ -d "$DST" ] || { echo "FAIL no install at $DST"; exit 2; }

echo "== backups (suffix .bak-$SUFFIX) =="
cd "$SRC" || exit 2
count=0
while IFS= read -r rel; do
    if [ -f "$DST/$rel" ]; then
        if [ -e "$DST/$rel.bak-$SUFFIX" ]; then
            echo "FAIL backup already exists, refusing to clobber: $rel.bak-$SUFFIX"
            exit 3
        fi
        cp -p "$DST/$rel" "$DST/$rel.bak-$SUFFIX" || { echo "FAIL backup $rel"; exit 4; }
        count=$((count + 1))
    fi
done < <(find . -type f | sed 's|^\./||' | sort)
echo "   $count file(s) backed up"

echo "== copy =="
cp -r "$SRC/." "$DST/" || { echo "FAIL copy"; exit 5; }
echo "   copied"

echo "== verify: tree vs install (backups excluded) =="
diff -rq -x '*.bak*' "$SRC" "$DST"
echo "   diff exit=$?"

echo "== installed version =="
grep -E '^## Version' "$DST/Quartermaster.toc"
grep -n 'ns.version =' "$DST/Core/Core.lua"
