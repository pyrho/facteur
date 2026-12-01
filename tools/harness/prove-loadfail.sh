#!/bin/bash
# prove-loadfail.sh -- QM-085 acceptance 3 and 4.
#
# A file that throws while it is being LOADED must be named (`LOAD error: <file>:
# <why>`), must fail the run even when every other check passes, and must keep
# countall.sh's TOTAL from going green. Proved on FIXTURE COPIES of src/ -- the
# real tree is only read, never edited:
#
#   a/  Logic/Credits.lua throws on line 3   -> the suite's own loadFresh names
#                                               it and the run exits non-zero
#   b/  Logic/Orders.lua  throws on line 3   -> every goldcredit check still
#                                               passes, the run is STILL failed
#   c/  countall.sh over fixture a/           -> TOTAL is not green, exit != 0
#
# Usage: bash prove-loadfail.sh [<src/Facteur>] [<scratch dir>]
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
H="$(cd "$(dirname "$0")" && pwd)"
SRC="${1:-C:/Users/black/wow-addons/quartermaster/src/Facteur}"
W="${2:-/c/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm085-loadfail}"
pass=0; fail=0
ok() { pass=$((pass + 1)); printf 'PASS  %s\n' "$1"; }
no() { fail=$((fail + 1)); printf 'FAIL  %s  :: %s\n' "$1" "${2:-}"; }

rm -rf "$W"; mkdir -p "$W/a"
SRCU="$(cygpath -u "$SRC")"
cp -R "$SRCU/." "$W/a/"
cd "$H" || exit 2

inject() {  # $1 fixture dir, $2 relative file: throw on line 3
    awk 'NR == 3 { print "error(\"QM-085 fixture: deliberate throw on line 3\")" } { print }' \
        "$1/$2" > "$1/$2.new" && mv "$1/$2.new" "$1/$2"
}

# --- a/ the QM-080 shape: the module the suite reads is the one that throws
inject "$W/a" "Logic/Credits.lua"
FA="$(cygpath -m "$W/a")"
node run.js "$FA" harness.lua goldcredit.lua > "$W/a.out" 2>&1
rc=$?
if grep -q '^LOAD error: Logic/Credits\.lua: ' "$W/a.out"; then
    ok "loadFresh names the throwing file: $(grep -m1 '^LOAD error' "$W/a.out")"
else
    no "loadFresh names the throwing file" "$(grep -m1 -E 'LOAD error|RUN error|failed' "$W/a.out")"
fi
if [ "$rc" -ne 0 ]; then ok "the run exits non-zero (rc=$rc)"; else no "the run exits non-zero" "rc=0"; fi
if grep -q '^FAIL  \[1\] the credit module is there' "$W/a.out"; then
    ok "...and the suite's own [1] reports the missing module"
else
    no "...and the suite's own [1] reports the missing module" "no [1] FAIL line"
fi

# --- b/ a throw in a module the suite does not read: checks green, run RED
rm -rf "$W/b"; mkdir -p "$W/b"; cp -R "$SRCU/." "$W/b/"
inject "$W/b" "Logic/Orders.lua"
FB="$(cygpath -m "$W/b")"
node run.js "$FB" harness.lua goldcredit.lua > "$W/b.out" 2>&1
rcb=$?
if grep -q '^LOAD error: Logic/Orders\.lua: ' "$W/b.out"; then
    ok "an unrelated throwing file is named too"
else
    no "an unrelated throwing file is named too" "$(grep -m1 -E 'LOAD error|RUN error' "$W/b.out")"
fi
if grep -q 'passed, 0 failure' "$W/b.out" && [ "$rcb" -ne 0 ]; then
    ok "...all checks pass but the run is still red (rc=$rcb) -- RUN error"
else
    no "...all checks pass but the run is still red" "rc=$rcb $(grep -m1 -E 'passed|RUN error' "$W/b.out")"
fi

# --- c/ the gate: countall.sh over the broken fixture cannot report a green TOTAL
bash "$H/countall.sh" "$FA" "$W/c.gate" > "$W/c.out" 2>&1
rcc=$?
if grep -q '^TOTAL ok=[0-9]* fail=0$' "$W/c.gate"; then
    no "countall TOTAL is not green with a file that failed to load" "$(grep '^TOTAL' "$W/c.gate")"
else
    ok "countall TOTAL is not green: $(grep '^TOTAL' "$W/c.gate")"
fi
if [ "$rcc" -ne 0 ]; then ok "countall.sh exits non-zero (rc=$rcc)"; else no "countall.sh exits non-zero" "rc=0"; fi
if grep -q 'err=' "$W/c.gate"; then
    ok "...and the per-suite line carries err ($(grep -m1 'err=' "$W/c.gate"))"
else
    no "...and the per-suite line carries err" "no err= line"
fi

# --- d/ sanity: the real tree is still green (the fixture is the only difference)
node run.js "$SRC" harness.lua goldcredit.lua > "$W/d.out" 2>&1
if grep -q 'passed, 0 failure(s)' "$W/d.out"; then
    ok "the real tree still loads and passes ($(grep -m1 'passed, 0 failure' "$W/d.out"))"
else
    no "the real tree still loads and passes" "$(grep -m1 -E 'LOAD error|FAIL|RUN error' "$W/d.out")"
fi

printf '\nprove-loadfail: %d passed, %d failure(s)\n' "$pass" "$fail"
[ "$fail" -eq 0 ] || exit 1
exit 0
