#!/bin/bash
# prove-0194.sh -- the two 0.19.4 checks must DIE on the code they fixed.
# Copies src into scratch, reverts exactly one line per copy, and requires the
# named check to FAIL (a check that has never been seen failing is not evidence).
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC="/c/Users/black/wow-addons/quartermaster/src/Quartermaster"
H="/c/Users/black/wow-addons/quartermaster/tools/harness"
MUT="/c/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut"
mkdir -p "$MUT"

cat > "$MUT/a.py" <<'PY'
import sys, io
p = sys.argv[1] + "/UI/Vendor.lua"
s = io.open(p, encoding="utf-8").read()
old = 'hdr:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 0, -HEAD_H)'
new = 'hdr:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, -HEAD_H)'
assert old in s, "anchor line not found"
io.open(p, "w", encoding="utf-8", newline="").write(s.replace(old, new, 1))
PY

cat > "$MUT/b.py" <<'PY'
import sys, io
p = sys.argv[1] + "/Core/Core.lua"
s = io.open(p, encoding="utf-8").read()
old = "local name, icon, rank, maxRank, _, _, skillLine ="
new = "local name, icon, rank, maxRank, spellOffset, skillLine ="
assert old in s, "unpack line not found"
io.open(p, "w", encoding="utf-8", newline="").write(s.replace(old, new, 1))
PY

mkcopy() {
    rm -rf "$MUT/$1"
    mkdir -p "$MUT/$1"
    cp -r "$SRC" "$MUT/$1/Quartermaster"
}

echo "== A: vendor header anchored to the panel bottom (the old line) =="
mkcopy a
python "$(cygpath -m "$MUT/a.py")" "$(cygpath -m "$MUT/a/Quartermaster")"
cd "$H" || exit 2
if node run.js "$(cygpath -m "$MUT/a/Quartermaster")" harness.lua qm019.lua 2>&1 \
    | grep '^FAIL' | grep -q 'header hit-area'; then
    echo "   CAUGHT   qm019 [1] header hit-area"
else
    echo "   SURVIVED qm019 [1] header hit-area"
fi

echo "== B: GetProfessionInfo unpacked with six names (the old line) =="
mkcopy b
python "$(cygpath -m "$MUT/b.py")" "$(cygpath -m "$MUT/b/Quartermaster")"
if node run.js "$(cygpath -m "$MUT/b/Quartermaster")" harness.lua 2>&1 \
    | grep '^FAIL' | grep -q 'professions from the client'; then
    echo "   CAUGHT   harness 'reads this character's professions from the client'"
else
    echo "   SURVIVED harness professions check"
fi

echo "== control: the same files, unmutated =="
cd "$H" || exit 2
node run.js "$(cygpath -m "$SRC")" harness.lua qm019.lua 2>&1 | grep -c '^FAIL' \
    | sed 's/^/   qm019 FAIL lines: /'
node run.js "$(cygpath -m "$SRC")" harness.lua 2>&1 | grep -c '^FAIL' \
    | sed 's/^/   harness FAIL lines: /'
