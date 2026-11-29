#!/bin/bash
# deploy-qm0181.sh -- ship QM-018 (v0.19.1) to the game install.
#
# NOT a whole-tree copy: the tree also carries QM-019's Vendor panel, which its
# own deploy (0.19.0) already installed. This ships only QM-018's own files:
#   * UI/Main.lua       -- the header drop script, Main.HeaderDrop and the cursor
#                          poll, the SyncDropTargets calls
#   * UI/Skin.lua       -- Skin.DropTarget (the accent outline + wash)
#   * Logic/Debug.lua   -- the curs= field on the sections line
#   * Quartermaster.toc -- ## Version 0.19.1
#   * Core/Core.lua     -- ns.version 0.19.1
# Every overwritten file gets a .bak-0191. Proven by diff (0 differ / 0 missing),
# the read-back versions, and the full evidence run against the INSTALL dir.
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC="C:/Users/black/wow-addons/quartermaster/src/Quartermaster"
DST="C:/Program Files (x86)/Battle.net/World of Warcraft/_forever_/Interface/AddOns/Quartermaster"
BAK="bak-0191"
HARN="C:/Users/black/wow-addons/quartermaster/tools/harness"

echo "== versions in the tree =="
grep -h "^## Version" "$SRC/Quartermaster.toc"
grep -h "^ns.version" "$SRC/Core/Core.lua"
echo "== versions in the install (before) =="
grep -h "^## Version" "$DST/Quartermaster.toc"
grep -h "^ns.version" "$DST/Core/Core.lua"

echo "== back up every file this deploy overwrites =="
for f in Quartermaster.toc Core/Core.lua Logic/Debug.lua UI/Main.lua UI/Skin.lua; do
    if [ -f "$DST/$f" ] && ! cmp -s "$SRC/$f" "$DST/$f"; then
        cp "$DST/$f" "$DST/$f.$BAK"
        echo "  backed up $f -> $f.$BAK"
    fi
done

echo "== copy QM-018's own files =="
for f in UI/Main.lua UI/Skin.lua Logic/Debug.lua Quartermaster.toc Core/Core.lua; do
    cp "$SRC/$f" "$DST/$f" && echo "  $f"
done

echo "== verify: diff src vs install (backup files excluded) =="
differ=$(diff -rq --exclude='*.bak*' "$SRC" "$DST" | tee /tmp/qm018-diff.txt | grep -c 'differ')
only=$(grep -c '^Only in' /tmp/qm018-diff.txt)
echo "  differ=$differ missing=$only"
grep '^Only in' /tmp/qm018-diff.txt | sed 's/^/    /'

echo "== read the installed version back =="
grep -h "^## Version" "$DST/Quartermaster.toc"
grep -h "^ns.version" "$DST/Core/Core.lua"
echo "== the installed files carry the feature =="
grep -c "SyncDropTargets" "$DST/UI/Main.lua" | sed 's/^/  Main.lua SyncDropTargets refs: /'
grep -c "function Skin.DropTarget" "$DST/UI/Skin.lua" | sed 's/^/  Skin.DropTarget: /'
grep -c "curs=" "$DST/Logic/Debug.lua" | sed 's/^/  Debug curs=: /'
echo "== evidence re-run against the INSTALL dir =="
REPO_M="$(cygpath -m "$DST")"
bash "$HARN/runall.sh" "$REPO_M" 2>&1 | tail -26
