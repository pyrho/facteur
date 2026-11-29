#!/bin/bash
# mutate-qm012.sh -- "a green suite proves nothing until broken on purpose".
# Copies the tree, breaks ONE thing per copy, runs the syndicator suite against
# it and expects FAIL. Prints the first FAIL line each mutant produced.
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
SRC="C:/Users/black/wow-addons/quartermaster/src/Quartermaster"
HARN="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck"
MUT="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut"
TAG="${1:-qm012}"

run_one() {
    local name="$1"; shift
    local dir="$MUT/$TAG-$name"
    mkdir -p "$dir"
    cp -r "$SRC"/. "$dir"/
    "$@" "$dir"
    # parse first: a mutant that does not parse is not evidence
    if ! ( cd "$HARN" && node check.js "$dir" >/dev/null 2>&1 ); then
        echo "$name: SYNTAX broken -- not counted"
        return
    fi
    local out
    out="$( cd "$HARN" && node run.js "$dir" harness.lua syndicator.lua 2>&1 )"
    local fails
    fails="$(printf '%s\n' "$out" | grep -c '^FAIL')"
    if [ "$fails" -gt 0 ]; then
        echo "$name: CAUGHT ($fails FAIL)"
        printf '%s\n' "$out" | grep '^FAIL' | head -3 | sed 's/^/    /'
    else
        echo "$name: MISSED -- suite stayed green"
    fi
}

mut_span()  { sed -i 's/^local STOCK_SPAN = 2$/local STOCK_SPAN = 1/' "$1/Logic/Syndicator.lua"; }
mut_hook()  { sed -i 's/^    if ns.Synd and ns.Synd.Annotate then ns.Synd:Annotate(rows) end$/    -- hook removed by the mutation run/' "$1/Logic/Judge.lua"; }
# Keep ns.Silent's pcall semantics, drop only its muting: the counters must move
# and the suite must say so (this is the "silent degrade" claim under test).
mut_silent() { sed -i 's/^    muted = muted + 1$/    muted = muted + 0/' "$1/Core/Core.lua"; }
mut_summary() { sed -i 's/step.result == "attached" then/step.result ~= "never" then/' "$1/Logic/Mail.lua"; }

run_one span mut_span
run_one hook mut_hook
run_one silent mut_silent
run_one summary mut_summary
