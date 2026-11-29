#!/bin/bash
# mutate-qm019.sh -- "a green suite proves nothing until broken on purpose".
# Copies the tree, breaks ONE QM-019 claim per copy, runs the qm019 suite
# against it and expects a real FAIL line. Mutants must parse: check.js runs
# first and a copy that does not parse is reported, never counted.
#
#   bash tools/harness/mutate-qm019.sh [tag]
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC="C:/Users/black/wow-addons/quartermaster/src/Quartermaster"
HARN="C:/Users/black/wow-addons/quartermaster/tools/harness"
MUT="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut"
TAG="${1:-qm019}"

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
    out="$( cd "$HARN" && node run.js "$dir" harness.lua qm019.lua 2>&1 )"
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

# 1. Every verdict class is listed, not just `vendor`.
mut_filter() {
    swap "$D/UI/Vendor.lua" \
        'if e and r.verdict == "vendor" and not r.questItem and e.itemID then' \
        'if e and e.itemID then'
}
# 2. The combat guard is gone: the click sells mid-fight.
mut_combat() {
    swap "$D/UI/Vendor.lua" \
        '    if InCombat() then
        ns.Print("Not while in combat.")
        return false
    end' \
        '    if false then
        return false
    end'
}
# 3. No vendor-open check: the click sells with the window shut.
mut_vendoropen() {
    swap "$D/UI/Vendor.lua" \
        '    if not VendorOpen(true) then' \
        '    if false then'
}
# 4. No cursor check: a held item is swapped instead of refused.
mut_cursor() {
    swap "$D/UI/Vendor.lua" \
        '    if ns.Call("GetCursorInfo") then' \
        '    if false then'
}
# 5. The stack is not re-judged before the sale (a keep stack would sell).
mut_rejudge() {
    swap "$D/UI/Vendor.lua" \
        '            if e and e.itemID == itemID and r.verdict == "vendor" and not r.questItem then' \
        '            if e and e.itemID == itemID and not r.questItem then'
}
# 6. One click sells two stacks.
mut_twostacks() {
    swap "$D/UI/Vendor.lua" \
        '    local okCall, err = ns.PCall({ "C_Container.UseContainerItem", "UseContainerItem" },
        target.bag, target.slot)' \
        '    local okCall, err = ns.PCall({ "C_Container.UseContainerItem", "UseContainerItem" },
        target.bag, target.slot)
    ns.PCall({ "C_Container.UseContainerItem", "UseContainerItem" }, target.bag, target.slot)'
}
# 7. Always the right side: no room check.
mut_side() {
    swap "$D/UI/Vendor.lua" \
        '    local side = fits("RIGHT") and "RIGHT" or (fits("LEFT") and "LEFT" or "RIGHT")' \
        '    local side = "RIGHT"'
}
# 8. The /qm window is covered when it is open.
mut_cover() {
    swap "$D/UI/Vendor.lua" \
        '    if main and Overlaps(rect(side), main)' \
        '    if false and Overlaps(rect(side), main)'
}
# 9. Stacks of one item are not summed (the first stack's count only).
mut_total() {
    swap "$D/UI/Vendor.lua" \
        '                group.total = group.total + count' \
        '                group.total = group.total'
}
# 10. The row does not redraw after a sale.
mut_redraw() {
    swap "$D/UI/Vendor.lua" \
        '    state.sold = (state.sold or 0) + count
    Vendor.Draw()' \
        '    state.sold = (state.sold or 0) + count'
}
# 11. MERCHANT_CLOSED leaves the panel up.
mut_close() {
    swap "$D/UI/Vendor.lua" \
        '    if frame and frame:IsShown() then frame:Hide() end' \
        '    if false then frame:Hide() end'
}
# 12. BAG_UPDATE never refreshes the open panel.
mut_live() {
    swap "$D/UI/Vendor.lua" \
        '    if event == "BAG_UPDATE" then Vendor.QueueRefresh() end' \
        '    if event == "NEVER" then Vendor.QueueRefresh() end'
}

for m in filter combat vendoropen cursor rejudge twostacks side cover total redraw close live; do
    D="$MUT/$TAG-$m"
    run_one "$m" "mut_$m"
done
