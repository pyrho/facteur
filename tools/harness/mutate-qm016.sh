#!/bin/bash
# mutate-qm016.sh -- "a green suite proves nothing until broken on purpose".
# Copies the tree, breaks ONE QM-016 claim per copy, runs the qm016 suite
# against it and expects a real FAIL line. Mutants must parse: check.js runs
# first and a copy that does not parse is reported, never counted.
#
#   bash tools/harness/mutate-qm016.sh [tag]
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC="C:/Users/black/wow-addons/quartermaster/src/Quartermaster"
HARN="C:/Users/black/wow-addons/quartermaster/tools/harness"
MUT="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut"
TAG="${1:-qm016}"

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
    out="$( cd "$HARN" && node run.js "$dir" harness.lua qm016.lua 2>&1 )"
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

# 1. A soulbound non-upgrade goes back to "keep" (the whole point of QM-016).
mut_vendor() {
    swap "$D/Logic/Judge.lua" \
        'if vendor > 0 then return "vendor", ("Vendor %s"):format(Money(vendor)) end' \
        'if vendor > 0 then return "keep", "Soulbound" end'
}
# 2. An uncached worn item reads as "not an upgrade": destroy what could not be
#    compared.
mut_unknown() {
    swap "$D/Logic/Judge.lua" \
        '            if upgrade == nil then return "keep", "Soulbound" end' \
        '            if upgrade == nil then return "vendor", "Vendor" end'
}
# 3. A bound item gets mailed to another toon (no mailbox can carry it).
mut_boundmail() {
    swap "$D/Logic/Judge.lua" \
        'return "vendor", ("Vendor %s"):format(Money(vendor)), nil,' \
        'return "mail", ("Vendor %s"):format(Money(vendor)), Enchanter(),'
}
# 4. Disenchant no longer has to beat the other homes.
mut_compare() {
    swap "$D/Logic/Judge.lua" \
        'if disenchant and disenchant > math.max(vendor, ahNet or 0) then' \
        'if disenchant and disenchant < math.max(vendor, ahNet or 0) then'
}
# 5. No enchanter: the number is dropped instead of hinted.
mut_hint() {
    swap "$D/Logic/Judge.lua" \
        '            hint = ("DE ~%s (no enchanter set)"):format(Money(disenchant))' \
        '            hint = nil'
}
# 6. Quest items are never hidden.
mut_quest() {
    swap "$D/UI/Main.lua" \
        'if ns.db.showQuestItems or type(rows) ~= "table" then return rows end' \
        'if true or type(rows) ~= "table" then return rows end'
}
# 7. Gold coins are not read: the parser finds a probability but no price.
mut_parser() {
    swap "$D/Logic/Disenchant.lua" \
        'if path:find("GoldIcon", 1, true) then' \
        'if false then'
}
# 8. The merchant role is read instead of the enchanter's.
mut_role() {
    swap "$D/Logic/Judge.lua" \
        'return ns.Alts and ns.Alts:Toon("enchanting") or nil' \
        'return ns.Alts and ns.Alts:Toon("bank") or nil'
}

D=""
for m in vendor unknown boundmail compare hint quest parser role; do
    D="$MUT/$TAG-$m"
    case "$m" in
        vendor)    run_one vendor mut_vendor ;;
        unknown)   run_one unknown mut_unknown ;;
        boundmail) run_one boundmail mut_boundmail ;;
        compare)   run_one compare mut_compare ;;
        hint)      run_one hint mut_hint ;;
        quest)     run_one quest mut_quest ;;
        parser)    run_one parser mut_parser ;;
        role)      run_one role mut_role ;;
    esac
done
