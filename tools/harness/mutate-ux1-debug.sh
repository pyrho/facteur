#!/bin/bash
# QM-008: the Debug.lua mutant -- remove the "sections" line; both suites must notice.
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC=/c/Users/black/wow-addons/quartermaster/src/Quartermaster
MUT=/c/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut/q8c-dbg
mkdir -p "$MUT"
cp -r "$SRC/." "$MUT/"
sed -i 's/{ "verdicts", Verdicts }, { "sections", Sections },/{ "verdicts", Verdicts },/' "$MUT/Logic/Debug.lua"
if diff -q "$SRC/Logic/Debug.lua" "$MUT/Logic/Debug.lua" > /dev/null; then echo "NOT APPLIED"; exit 1; fi
cd /c/Users/black/wow-addons/quartermaster/tools/harness
W=$(cygpath -m "$MUT")
echo "ux1 fails:      $(node run.js "$W" harness.lua ux1.lua 2>&1 | grep -c '^FAIL')"
echo "debug.lua fails: $(node run.js "$W" harness.lua debug.lua 2>&1 | grep -c '^FAIL')"
