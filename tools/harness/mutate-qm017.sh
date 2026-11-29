#!/bin/bash
# mutate-qm017.sh -- "a green suite proves nothing until broken on purpose".
# Copies the tree, breaks ONE QM-017 claim per copy, runs the qm017 suite
# against it and expects a real FAIL line. Mutants must parse: check.js runs
# first and a copy that does not parse is reported, never counted.
#
#   bash tools/harness/mutate-qm017.sh [tag]
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC="C:/Users/black/wow-addons/quartermaster/src/Quartermaster"
HARN="C:/Users/black/wow-addons/quartermaster/tools/harness"
MUT="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut"
TAG="${1:-qm017}"

run_one() {
    local name="$1"; shift
    local dir="$MUT/$TAG-$name"
    mkdir -p "$dir"
    cp -r "$SRC"/. "$dir"/
    if ! "$@"; then
        echo "$name: APPLY FAILED (pattern not found)"
        return
    fi
    if ! ( cd "$HARN" && node check.js "$dir" >/dev/null 2>&1 ); then
        echo "$name: SYNTAX broken -- not counted"
        return
    fi
    local out fails
    out="$( cd "$HARN" && node run.js "$dir" harness.lua qm017.lua 2>&1 )"
    fails="$(printf '%s\n' "$out" | grep -c '^FAIL')"
    if [ "$fails" -gt 0 ]; then
        echo "$name: CAUGHT ($fails FAIL)"
        printf '%s\n' "$out" | grep '^FAIL' | head -2 | sed 's/^/    /'
    else
        echo "$name: MISSED -- suite stayed green"
    fi
}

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

# 1. Stacks are no longer grouped at all: one row per bag stack again.
mut_group() {
    swap "$D/UI/Main.lua" \
        '        if e.itemID ~= nil then' \
        '        if false then'
}
# 2. The group's total is not summed (it keeps the first stack's count).
mut_total() {
    swap "$D/UI/Main.lua" \
        '            g.group.total = g.group.total + (tonumber(e.count) or 1)' \
        '            g.group.total = g.group.total'
}
# 3. The "N total in K stacks" subtext is never written.
mut_subtext() {
    swap "$D/UI/Main.lua" \
        '    if g and (tonumber(g.stacks) or 0) > 1 then' \
        '    if false then'
}
# 4. Folding no longer turns the chevron.
mut_caret() {
    swap "$D/UI/Main.lua" \
        '        h.caret:SetOpen(not collapsed[s.key])' \
        '        h.caret:SetOpen(true)'
}
# 5. The caret arms are drawn horizontal: no chevron.
mut_angle() {
    swap "$D/UI/Skin.lua" \
        '    up:SetRotation(math.rad(45))' \
        '    up:SetRotation(0)'
}
# 6. Sections stack with no breathing room.
mut_sectiongap() {
    swap "$D/UI/Main.lua" \
        '        if n > 1 then y = y + SECTION_GAP end' \
        '        if false then y = y + SECTION_GAP end'
}
# 7. Rows touch again.
mut_rowgap() {
    swap "$D/UI/Main.lua" \
        '                y = y + ROW_H + ROW_GAP' \
        '                y = y + ROW_H'
}
# 8. The coin is summed per GROUP instead of per stack (the second stack's
#    money would vanish).
mut_value() {
    swap "$D/UI/Main.lua" \
        '    d.value = PileValue(all)' \
        '    d.value = PileValue(rows)'
}

for m in group total subtext caret angle sectiongap rowgap value; do
    D="$MUT/$TAG-$m"
    case "$m" in
        group)      run_one group mut_group ;;
        total)      run_one total mut_total ;;
        subtext)    run_one subtext mut_subtext ;;
        caret)      run_one caret mut_caret ;;
        angle)      run_one angle mut_angle ;;
        sectiongap) run_one sectiongap mut_sectiongap ;;
        rowgap)     run_one rowgap mut_rowgap ;;
        value)      run_one value mut_value ;;
    esac
done
