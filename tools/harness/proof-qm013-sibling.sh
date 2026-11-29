#!/bin/bash
# QM-013 proof: the same snapshot with QM-014's ONE hint-string change reverted.
# If autocomplete goes back to 111/0, the only failures on the tree are that
# card's, not this one's.
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
S=/c/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm013-proof3
rm -rf "$S" 2>/dev/null
mkdir -p "$S"
cp -r /c/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm013-proof2/Quartermaster "$S/Quartermaster"
python3 - "$S/Quartermaster/Logic/Gold.lua" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
old = "it rides a Fill mail to %s, not this one"
new = "press Mail the extra to %s, not this one"
if old not in s:
    print("pattern not found - abort"); sys.exit(3)
open(p, "w", encoding="utf-8").write(s.replace(old, new, 1))
print("reverted QM-014's hint string in the copy only")
PY
cd /c/Users/black/wow-addons/quartermaster/tools/harness || exit 2
P="$(cygpath -m "$S/Quartermaster")"
out="$(node run.js "$P" harness.lua autocomplete.lua 2>&1)"
echo "== autocomplete.lua :: PASS=$(printf '%s\n' "$out" | grep -c '^PASS') FAIL=$(printf '%s\n' "$out" | grep -c '^FAIL')"
out="$(node run.js "$P" harness.lua ux3.lua 2>&1)"
echo "== ux3.lua :: PASS=$(printf '%s\n' "$out" | grep -c '^PASS') FAIL=$(printf '%s\n' "$out" | grep -c '^FAIL')"
