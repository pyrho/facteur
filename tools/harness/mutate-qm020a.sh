#!/bin/bash
# mutate-qm020a.sh -- "a green suite proves nothing until broken on purpose".
# Copies the tree, breaks ONE QM-020a claim per copy, runs the qm020a suite
# against it and expects a real FAIL line naming a check. A copy that does not
# parse is reported, never counted; a run with 0 PASS / 0 FAIL did not run.
#
#   bash tools/harness/mutate-qm020a.sh [tag]
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC="C:/Users/black/wow-addons/quartermaster/src/Quartermaster"
HARN="C:/Users/black/wow-addons/quartermaster/tools/harness"
MUT="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut"
TAG="${1:-qm020a}"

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
    local out fails passes summary
    out="$( cd "$HARN" && node run.js "$dir" harness.lua qm020a.lua 2>&1 )"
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

# 1. The floor walk: nothing ever straddles, so a stack past the floor is kept.
mut_walk() {
    swap "$D/Logic/Judge.lua" \
        'elseif already + count > floor then' \
        'elseif already + count > floor + 1000 then'
}
# 2. The floor no longer wins: with a cap set on the same item the cap path runs.
mut_floorwins() {
    swap "$D/Logic/Judge.lua" \
        '        if floor then
            -- QM-020b/c read this to know the row came from a floor rule.' \
        '        if floor and not cap then
            -- QM-020b/c read this to know the row came from a floor rule.'
}
# 3. On the bank alt the floor is enforced again (it must not be).
mut_bankalt() {
    swap "$D/Logic/Judge.lua" \
        '            if onBankAlt then
                -- The bank alt holds the surplus: keep the lot, no floor here.' \
        '            if false then
                -- The bank alt holds the surplus: keep the lot, no floor here.'
}
# 4. The row fields stop matching the walk: everything is sent at this point.
mut_sendcount() {
    swap "$D/Logic/Judge.lua" \
        '                    row.verdict, row.reason, row.to = "mail", reason, bank
                    row.sendCount, row.keepCount = send, keepHere' \
        '                    row.verdict, row.reason, row.to = "mail", reason, bank
                    row.sendCount, row.keepCount = count, keepHere'
}
# 5. "who is short" is inverted: the toons who already HAVE it are listed.
mut_held() {
    swap "$D/Logic/Syndicator.lua" \
        'if held < floor then' \
        'if held > floor then'
}
# 6. "cannot answer" turns into "nobody is short" (an empty table, not nil).
mut_nilempty() {
    swap "$D/Logic/Syndicator.lua" \
        '    if not Probe() then return nil, "syndicator off" end' \
        '    if not Probe() then return {}, nil end'
}

# 7. The floor value never reaches the row, so the next card cannot see it.
mut_floorfield() {
    swap "$D/Logic/Judge.lua" \
        '            row.floor = floor' \
        '            row.floor = nil'
}

# 8-10. QM-020e: one mutant per guard. Each must be caught by the named [11]
# check, not merely by a count somewhere.
# 8. The soulbound guard is dropped: a bound row goes through the floor walk.
mut_skipbound() {
    swap "$D/Logic/Judge.lua" \
        '    if entry.bound == true then return "bound" end' \
        '    if false then return "bound" end'
}
# 9. The quest-item guard is dropped.
mut_skipquest() {
    swap "$D/Logic/Judge.lua" \
        '    if row.questItem or entry.quest or entry.classID == QUEST then return "quest" end' \
        '    if false then return "quest" end'
}
# 10. The player-classification guard is dropped.
mut_skipoverride() {
    swap "$D/Logic/Judge.lua" \
        '    if PlayerOverride(entry) then return "override" end' \
        '    if false then return "override" end'
}

for m in walk floorwins bankalt sendcount held nilempty floorfield \
    skipbound skipquest skipoverride; do
    D="$MUT/$TAG-$m"
    run_one "$m" "mut_$m"
done
