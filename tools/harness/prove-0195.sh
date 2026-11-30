#!/bin/bash
# prove-0195.sh -- the 0.19.5 re-pinned checks must DIE on the code they replaced.
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC="/c/Users/black/wow-addons/quartermaster/src/Quartermaster"
H="/c/Users/black/wow-addons/quartermaster/tools/harness"
MUT="/c/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut"
mkdir -p "$MUT"

cat > "$MUT/p1.py" <<'PY'
import sys, io
p = sys.argv[1] + "/UI/Main.lua"
s = io.open(p, encoding="utf-8").read()
old = """        if mutedVerdict[v] then
            d.counts.muted = d.counts.muted + 1
        else
            d.counts[v] = d.counts[v] + 1
            counted[#counted + 1] = r
        end"""
new = """        d.counts[v] = d.counts[v] + 1
        counted[#counted + 1] = r"""
assert old in s, "mute branch not found"
io.open(p, "w", encoding="utf-8", newline="").write(s.replace(old, new, 1))
PY

cat > "$MUT/p2.py" <<'PY'
import sys, io
p = sys.argv[1] + "/UI/Main.lua"
s = io.open(p, encoding="utf-8").read()
old = "    -- window's own OnHide hides all of them (0.19.5).\n    return menu"
new = "    -- window's own OnHide hides all of them (0.19.5).\n    ns.EscClose(\"QuartermasterMenu\")\n    return menu"
assert old in s, "menu tail not found"
io.open(p, "w", encoding="utf-8", newline="").write(s.replace(old, new, 1))
PY

mkcopy() { rm -rf "$MUT/$1"; mkdir -p "$MUT/$1"; cp -r "$SRC" "$MUT/$1/Quartermaster"; }

echo "== A: a muted verdict counted under its own verdict (old Analyze) =="
mkcopy p1
python "$(cygpath -m "$MUT/p1.py")" "$(cygpath -m "$MUT/p1/Quartermaster")"
cd "$H" || exit 2
if node run.js "$(cygpath -m "$MUT/p1/Quartermaster")" harness.lua ux1.lua 2>&1 \
    | grep '^FAIL' | grep -q 'files a muted verdict under muted'; then
    echo "   CAUGHT   ux1 [4] summary files a muted verdict under muted"
else
    echo "   SURVIVED ux1 [4] summary check"
fi

echo "== B: the row menu registered in UISpecialFrames again (old ESC) =="
mkcopy p2
python "$(cygpath -m "$MUT/p2.py")" "$(cygpath -m "$MUT/p2/Quartermaster")"
if node run.js "$(cygpath -m "$MUT/p2/Quartermaster")" harness.lua autocomplete.lua 2>&1 \
    | grep '^FAIL' | grep -q 'ESC never lists a popup'; then
    echo "   CAUGHT   autocomplete 'ESC never lists a popup'"
else
    echo "   SURVIVED autocomplete ESC check"
fi

echo "== control: unmutated tree =="
node run.js "$(cygpath -m "$SRC")" harness.lua ux1.lua 2>&1 | grep -c '^FAIL' | sed 's/^/   ux1 FAIL lines: /'
node run.js "$(cygpath -m "$SRC")" harness.lua autocomplete.lua 2>&1 | grep -c '^FAIL' | sed 's/^/   autocomplete FAIL lines: /'
