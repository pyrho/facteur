#!/bin/bash
# deploy-qm017.sh -- ship QM-017 (v0.18.0) to the game install.
# Copies the WHOLE tree (a toc line naming a file that is not installed stops
# the addon from loading), backs up every overwritten file with .bak-0180, and
# proves the result with diff + the real evidence run against the INSTALL dir.
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC="C:/Users/black/wow-addons/quartermaster/src/Quartermaster"
DST="C:/Program Files (x86)/Battle.net/World of Warcraft/_forever_/Interface/AddOns/Quartermaster"
BAK="bak-0180"
HARN="C:/Users/black/wow-addons/quartermaster/tools/harness"

echo "== versions before =="
grep -h "^## Version" "$SRC/Quartermaster.toc"
grep -h "^ns.version" "$SRC/Core/Core.lua"

echo "== bump to 0.18.0 =="
python3 "$HARN/setver.py" "$SRC" 0.18.0 || exit 2
grep -h "^## Version" "$SRC/Quartermaster.toc"
grep -h "^ns.version" "$SRC/Core/Core.lua"

echo "== back up every file this deploy overwrites =="
cd "$DST" || exit 2
for f in $(cd "$SRC" && find . -name '*.lua' -o -name '*.toc' | sed 's|^\./||'); do
    if [ -f "$DST/$f" ] && ! cmp -s "$SRC/$f" "$DST/$f"; then
        cp "$DST/$f" "$DST/$f.$BAK"
        echo "  backed up $f -> $f.$BAK"
    fi
done

echo "== copy the tree =="
cp -r "$SRC"/. "$DST"/

echo "== diff (backups excluded) =="
diff -rq -x "*.bak*" "$SRC" "$DST" && echo "  0 differ, 0 missing"

echo "== versions installed =="
grep -h "^## Version" "$DST/Quartermaster.toc"
grep -h "^ns.version" "$DST/Core/Core.lua"

echo "== evidence against the INSTALL dir =="
cd "$HARN" || exit 2
node check.js "$DST" | tail -2
bash "$HARN/compile51.sh" "$DST"
for s in autocomplete debug mailmoney ux1 ux2 ux3 splitstack syndicator qm014 qm016 qm017; do
    out="$(node run.js "$DST" harness.lua "$s.lua" 2>&1)"
    echo "== $s.lua :: PASS=$(printf '%s\n' "$out" | grep -c '^PASS') FAIL=$(printf '%s\n' "$out" | grep -c '^FAIL') =="
done
