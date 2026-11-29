#!/bin/bash
# mutate-qm014.sh -- "a green suite proves nothing until broken on purpose".
# Copies the tree, breaks ONE QM-014 claim per copy, runs the qm014 suite against
# it and expects a real FAIL line. Mutants must parse (check.js runs first).
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC="C:/Users/black/wow-addons/quartermaster/src/Quartermaster"
HARN="C:/Users/black/wow-addons/quartermaster/tools/harness"
MUT="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut"
TAG="${1:-qm014}"

run_one() {
    local name="$1"; shift
    local dir="$MUT/$TAG-$name"
    mkdir -p "$dir"
    cp -r "$SRC"/. "$dir"/
    "$@" "$dir"
    if ! ( cd "$HARN" && node check.js "$dir" >/dev/null 2>&1 ); then
        echo "$name: SYNTAX broken -- not counted"
        return
    fi
    local out fails
    out="$( cd "$HARN" && node run.js "$dir" harness.lua qm014.lua 2>&1 )"
    fails="$(printf '%s\n' "$out" | grep -c '^FAIL')"
    if [ "$fails" -gt 0 ]; then
        echo "$name: CAUGHT ($fails FAIL)"
        printf '%s\n' "$out" | grep '^FAIL' | head -3 | sed 's/^/    /'
    else
        echo "$name: MISSED -- suite stayed green"
    fi
}

# The 0.15.2 defect exactly: the colon-style call AND no table recovery.
mut_caller() {
    sed -i 's|pcall(ns.Gold.FillMailMoney, to)|pcall(ns.Gold.FillMailMoney, ns.Gold, to)|' "$1/UI/Main.lua"
    sed -i 's|    if type(to) == "table" then to = second end|    -- recovery removed by the mutation run|' "$1/Logic/Gold.lua"
}
# Back to a silent nil when there is no surplus.
mut_silent() {
    sed -i 's|^    if excess <= 0 then$|    if excess <= 0 then return nil end if false then|' "$1/Logic/Gold.lua"
}
# The dead button back in the footer, as a real button that keeps its label
# (PaintMailButton repaints only the Fill mail label, so a click-visible
# "Rescan" button is what a player would get).
mut_button() {
    sed -i 's|^    mailButton = Make("Fill mail", 210|    local rescanBtn = Make("Rescan", 80, function() Refresh() end) mailButton = Make("Fill mail", 210|' "$1/UI/Main.lua"
}
# /gold no longer reaches the settings page.
mut_slash() {
    sed -i 's|^SLASH_QUARTERMASTERGOLD1 = "/gold"$|SLASH_QUARTERMASTERGOLD1 = "/qmg"|' "$1/UI/Settings.lua"
}
# A truncated purse (the exactness claim: BoxMoney, never Prices.Money).
mut_ledger() {
    sed -i 's|row.money:SetText(ns.Gold.BoxMoney(entry.copper))|row.money:SetText(ns.Prices.Money(entry.copper))|' "$1/UI/Settings.lua"
}

run_one caller mut_caller
run_one silent mut_silent
run_one button mut_button
run_one slash mut_slash
run_one ledger mut_ledger
