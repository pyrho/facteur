#!/bin/bash
# prove-nomodule.sh -- QM-086 acceptance: the load funnel cannot be silent.
#
# QM-086 was diagnosed from a FAIL line that listed five modules missing from
# `ns` with no `LOAD error:` anywhere. The real cause: the run was handed a
# SHORTER file list than the release ships (a frozen copy of run.js, 21 names,
# no Credits/Recipes/Orders/Auctionator), so the files were never loaded at all
# -- nothing was skipped and nothing threw. This script pins all three ways a
# load can go wrong, on COPIES of the tree (the real src/ is only read):
#
#   a/ a module file that compiles, runs and defines NOTHING
#        -> `LOAD error: <file>: loaded but defined no module (ns unchanged)`
#        -> the run exits non-zero even though every check passed
#   b/ a file list SHORTER than Facteur.toc (the QM-086 shape)
#        -> run.js refuses before loading: `RUN error: ... disagree`,
#           `never loaded (N): <the exact names>`, exit non-zero
#   c/ --trace-load on the real tree
#        -> one `loaded <file> -> ns.X=table` line per file, all 26 of them
#   d/ the real tree is still green (the fixtures are the only difference)
#
# Usage: bash prove-nomodule.sh [<src/Facteur>] [<scratch dir>]
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
H="$(cd "$(dirname "$0")" && pwd)"
SRC="${1:-C:/Users/black/wow-addons/quartermaster/src/Facteur}"
W="${2:-/c/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm086-nomodule}"
pass=0; fail=0
ok() { pass=$((pass + 1)); printf 'PASS  %s\n' "$1"; }
no() { fail=$((fail + 1)); printf 'FAIL  %s  :: %s\n' "$1" "${2:-}"; }

SRCU="$(cygpath -u "$SRC")"
rm -rf "$W"; mkdir -p "$W"
cd "$H" || exit 2

# --- a/ loads fine, defines nothing -----------------------------------------
cp -R "$SRCU/." "$W/a/"
# keep the file's own comment block head, replace the body with a no-op: it
# compiles and runs clean, exactly like a truncated/emptied copy of a module.
printf -- '-- QM-086 fixture: compiles, runs, and defines nothing.\nlocal _, ns = ...\nns = ns\n' \
    > "$W/a/Logic/Recipes.lua"
FA="$(cygpath -m "$W/a")"
node run.js "$FA" harness.lua goldcredit.lua > "$W/a.out" 2>&1
rca=$?
if grep -q '^LOAD error: Logic/Recipes\.lua: loaded but defined no module' "$W/a.out"; then
    ok "a file that defines nothing is named: $(grep -m1 '^LOAD error' "$W/a.out")"
else
    no "a file that defines nothing is named" "$(grep -m1 -E 'LOAD error|passed,' "$W/a.out")"
fi
if [ "$rca" -ne 0 ]; then ok "the run exits non-zero (rc=$rca)"; else no "the run exits non-zero" "rc=0"; fi
if grep -q 'passed, 0 failure' "$W/a.out"; then
    ok "...all of goldcredit's own checks still pass ($(grep -m1 'passed, 0 failure' "$W/a.out"))"
else
    no "...all of goldcredit's own checks still pass" "$(grep -m1 -E 'FAIL ' "$W/a.out")"
fi

# --- b/ the QM-086 shape: the file list is shorter than the manifest --------
cp "$H/run.js" "$W/stale-run.js"
grep -v -E "^  'Logic/(Credits|Recipes)\.lua',$" "$H/run.js" > "$W/stale-run.js"
if grep -q "'Logic/Recipes.lua'" "$W/stale-run.js"; then
    no "the stale-list fixture really drops two names" "grep still finds Logic/Recipes.lua"
else
    ok "the stale-list fixture really drops two names ($(grep -cE "^  '" "$W/stale-run.js") of $(grep -cE "^  '" "$H/run.js") left)"
fi
node "$(cygpath -m "$W/stale-run.js")" "$SRC" harness.lua goldcredit.lua > "$W/b.out" 2>&1
rcb=$?
if grep -q 'RUN error: the file list and Facteur\.toc disagree' "$W/b.out"; then
    ok "a short list is refused: $(grep -m1 'RUN error' "$W/b.out")"
else
    no "a short list is refused" "$(grep -m1 -E 'RUN error|passed,' "$W/b.out")"
fi
if grep -q 'never loaded (2): Logic/Credits\.lua, Logic/Recipes\.lua' "$W/b.out"; then
    ok "...naming the files the funnel never got"
else
    no "...naming the files the funnel never got" "$(grep -m1 'never loaded' "$W/b.out")"
fi
if [ "$rcb" -ne 0 ] && ! grep -q '^PASS' "$W/b.out"; then
    ok "...and nothing ran (rc=$rcb, no PASS lines)"
else
    no "...and nothing ran" "rc=$rcb $(grep -c '^PASS' "$W/b.out") PASS lines"
fi

# --- c/ --trace-load names every file and the module it set -----------------
node run.js "$SRC" --trace-load harness.lua goldcredit.lua > "$W/c.out" 2>&1
n=$(grep '^loaded ' "$W/c.out" | sed 's/ -> .*//' | sort -u | wc -l)
if [ "$n" = 26 ]; then ok "--trace-load names all 26 files uniquely ($n)"; else no "--trace-load names all 26 files uniquely" "saw $n"; fi
for want in "loaded Logic/Credits.lua -> ns.Credits=table" \
            "loaded Logic/Recipes.lua -> ns.Recipes=table" \
            "loaded Logic/Orders.lua -> ns.Orders=table" \
            "loaded UI/Orders.lua -> ns.OrdersUI=table" \
            "loaded Logic/Auctionator.lua -> ns.ShopList=table"; do
    if grep -qF "$want" "$W/c.out"; then ok "trace: $want"; else no "trace: $want" "line missing"; fi
done
if grep -q '^toc coverage: 26/26 files in Facteur.toc handed to the funnel' "$W/c.out"; then
    ok "the manifest and the funnel agree (26/26)"
else
    no "the manifest and the funnel agree" "$(grep -m1 'toc coverage' "$W/c.out")"
fi

# --- d/ the real tree is still green ---------------------------------------
node run.js "$SRC" harness.lua goldcredit.lua > "$W/d.out" 2>&1
if grep -q 'passed, 0 failure(s)' "$W/d.out"; then
    ok "the real tree still loads and passes ($(grep -m1 'passed, 0 failure' "$W/d.out"))"
else
    no "the real tree still loads and passes" "$(grep -m1 -E 'LOAD error|FAIL|RUN error' "$W/d.out")"
fi
node run.js "$SRC" harness.lua orders-recipe.lua > "$W/e.out" 2>&1
if grep -q 'orders-recipe: 102 passed, 0 failed' "$W/e.out"; then
    ok "orders-recipe still runs to the end ($(grep -m1 'orders-recipe:' "$W/e.out"))"
else
    no "orders-recipe still runs to the end" "$(grep -m1 -E 'LOAD error|FAIL|orders-recipe:' "$W/e.out")"
fi

printf '\nprove-nomodule: %d passed, %d failure(s)\n' "$pass" "$fail"
[ "$fail" -eq 0 ] || exit 1
exit 0
