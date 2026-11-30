#!/bin/bash
# mutate-qm020b.sh -- "a green suite proves nothing until broken on purpose".
# Copies the tree, breaks ONE QM-020b claim per copy, runs the qm020b suite
# against it and expects a real FAIL line naming a check. A copy that does not
# parse is reported, never counted; a run with 0 PASS / 0 FAIL did not run.
#
#   bash tools/harness/mutate-qm020b.sh [tag]
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC="C:/Users/black/wow-addons/quartermaster/src/Quartermaster"
HARN="C:/Users/black/wow-addons/quartermaster/tools/harness"
MUT="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut"
TAG="${1:-qm020b}"

# One literal replacement in one file, refusing to run if the text moved.
swap() {
    local file="$1"; local old="$2"; local new="$3"
    python3 - "$file" "$old" "$new" <<'PY'
import sys
path, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(path, encoding="utf-8").read()
if old not in text:
    sys.exit(1)
open(path, "w", encoding="utf-8", newline="").write(text.replace(old, new, 1))
PY
}

run_one() {
    local name="$1"; shift
    local dir="$MUT/$TAG-$name"
    mkdir -p "$dir"
    cp -r "$SRC"/. "$dir"/
    if ! "$@"; then
        echo "$name: APPLY FAILED (pattern not found) -- not counted"
        return
    fi
    if ! ( cd "$HARN" && node check.js "$dir" >/dev/null 2>&1 ); then
        echo "$name: SYNTAX broken -- not counted"
        return
    fi
    local out fails passes
    out="$( cd "$HARN" && node run.js "$dir" harness.lua qm020b.lua 2>&1 )"
    fails="$(printf '%s\n' "$out" | grep -c '^FAIL')"
    passes="$(printf '%s\n' "$out" | grep -c '^PASS')"
    if [ "$passes" -eq 0 ] && [ "$fails" -eq 0 ]; then
        echo "$name: SUITE DID NOT RUN (0 PASS, 0 FAIL) -- not counted"
        return
    fi
    if [ "$fails" -gt 0 ]; then
        echo "$name: CAUGHT ($passes PASS, $fails FAIL)"
        printf '%s\n' "$out" | grep '^FAIL' | head -2 | sed 's/^/    /'
    else
        echo "$name: MISSED -- suite stayed green ($passes PASS)"
    fi
}

# 1. Destination pick: the short roster is never used, everything goes to the bank.
mut_pick() {
    swap "$D/Logic/Judge.lua" \
        '    if short[n] then
        route.taken = n
        return short[n], nil
    end' \
        '    if false then
        route.taken = n
        return short[n], nil
    end'
}
# 2. Self-skip: the toon you are on stays on the roster and gets the first stack.
mut_selfskip() {
    swap "$D/Logic/Judge.lua" \
        'and name ~= "" and not ns.SameToon(name, me) then' \
        'and name ~= "" then'
}
# 3. Short-list exhausted: the last short character takes the rest, not the bank.
mut_exhausted() {
    swap "$D/Logic/Judge.lua" \
        '    return bank, ("everyone has %d - surplus to the bank"):format(floor)' \
        '    return short[#short], ("everyone has %d - surplus to the bank"):format(floor)'
}
# 4. nil vs empty: "nobody checked" is reported as "nobody is short".
mut_nilhint() {
    swap "$D/Logic/Judge.lua" \
        '        return bank, ("everyone needs %d (nobody checked: syndicator off)"):format(floor)' \
        '        return bank, ("everyone has %d - surplus to the bank"):format(floor)'
}
# 5. One line per plan: every pass re-announces the same plan.
mut_chatrescan() {
    swap "$D/Logic/Judge.lua" \
        '        if line and line ~= lastFillLine then' \
        '        if line then'
}

for m in pick selfskip exhausted nilhint chatrescan; do
    D="$MUT/$TAG-$m"
    run_one "$m" "mut_$m"
done
