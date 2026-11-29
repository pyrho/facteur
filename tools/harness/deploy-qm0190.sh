#!/bin/bash
# deploy-qm0190.sh -- ship QM-019 (v0.19.0) to the game install.
#
# NOT a whole-tree copy: QM-018's worker is live in the same working tree
# (Main.lua / Skin.lua / Debug.lua carry its uninstalled hunks), so a full copy
# would install a half-finished card. This ships only QM-019's own files:
#   * UI/Vendor.lua             -- new, the whole feature
#   * Quartermaster.toc         -- its toc line + ## Version 0.19.0
#   * Core/Core.lua             -- ns.version 0.19.0 (version line only)
#   * Logic/Debug.lua           -- the installed 0.18.0 copy PLUS the QM-019
#                                  vendor section only (QM-018's own debug hunk
#                                  stays out of the install)
# Every overwritten file gets a .bak-0190, and the result is proven by diff,
# the read-back versions and the full evidence run against the INSTALL dir.
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC="C:/Users/black/wow-addons/quartermaster/src/Quartermaster"
DST="C:/Program Files (x86)/Battle.net/World of Warcraft/_forever_/Interface/AddOns/Quartermaster"
BAK="bak-0190"
HARN="C:/Users/black/wow-addons/quartermaster/tools/harness"

echo "== versions in the tree =="
grep -h "^## Version" "$SRC/Quartermaster.toc"
grep -h "^ns.version" "$SRC/Core/Core.lua"
grep -h "^## Version" "$DST/Quartermaster.toc"

echo "== back up every file this deploy overwrites =="
for f in Quartermaster.toc Core/Core.lua Logic/Debug.lua; do
    if [ -f "$DST/$f" ] && ! cmp -s "$SRC/$f" "$DST/$f"; then
        cp "$DST/$f" "$DST/$f.$BAK"
        echo "  backed up $f -> $f.$BAK"
    fi
done

echo "== copy QM-019's own files =="
cp "$SRC/UI/Vendor.lua" "$DST/UI/Vendor.lua" && echo "  UI/Vendor.lua (new)"
cp "$SRC/Quartermaster.toc" "$DST/Quartermaster.toc" && echo "  Quartermaster.toc"
cp "$SRC/Core/Core.lua" "$DST/Core/Core.lua" && echo "  Core/Core.lua"

echo "== Logic/Debug.lua: the INSTALLED copy plus only the QM-019 section =="
python3 - "$SRC/Logic/Debug.lua" "$DST/Logic/Debug.lua" <<'PY' || exit 3
import sys
tree, dst = sys.argv[1], sys.argv[2]
src = open(tree, encoding="utf-8").read()
inst = open(dst, encoding="utf-8").read()
start = src.index("--- The vendor side panel (QM-019)")
end = src.index("local SECTIONS = {")
block = src[start:end]
old_tail = ('    { "prices", Prices }, { "mail", Mail }, { "money", Money }, { "frames", Frames },\n'
            '    { "overrides", Overrides }, { "errors", Errors },')
new_tail = ('    { "prices", Prices }, { "mail", Mail }, { "vendor", VendorPanel }, { "money", Money },\n'
            '    { "frames", Frames }, { "overrides", Overrides }, { "errors", Errors },')
if block in inst:
    print("  already carries the vendor section")
    sys.exit(0)
if old_tail not in inst:
    print("  REFUSED: the installed SECTIONS tail is not the 0.18.0 one")
    sys.exit(1)
inst = inst.replace("local SECTIONS = {", block + "local SECTIONS = {", 1)
inst = inst.replace(old_tail, new_tail, 1)
open(dst, "w", encoding="utf-8", newline="").write(inst)
print("  inserted the QM-019 vendor section (nothing else from the tree)")
PY

echo "== diff: every file except the four shipped ones must be untouched =="
diff -rq -x "*.bak*" "$SRC" "$DST" | sed 's/^/  /'
echo "  (expected: the QM-018 files in the tree -- Main.lua, Skin.lua -- and nothing else)"

echo "== versions installed =="
grep -h "^## Version" "$DST/Quartermaster.toc"
grep -h "^ns.version" "$DST/Core/Core.lua"
grep -h "UI..Vendor.lua" "$DST/Quartermaster.toc"

echo "== evidence against the INSTALL dir =="
cd "$HARN" || exit 2
node check.js "$DST" | tail -2
bash "$HARN/compile51.sh" "$DST"
for s in autocomplete debug mailmoney ux1 ux2 ux3 splitstack syndicator qm014 qm016 qm017 qm019; do
    out="$(node run.js "$DST" harness.lua "$s.lua" 2>&1)"
    echo "== $s.lua :: PASS=$(printf '%s\n' "$out" | grep -c '^PASS') FAIL=$(printf '%s\n' "$out" | grep -c '^FAIL') =="
done
out="$(node run.js "$DST" harness.lua 2>&1)"
echo "== harness.lua :: PASS=$(printf '%s\n' "$out" | grep -c '^PASS') FAIL=$(printf '%s\n' "$out" | grep -c '^FAIL') =="
