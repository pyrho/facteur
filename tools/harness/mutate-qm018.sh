#!/bin/bash
# mutate-qm018.sh -- "a green suite proves nothing until broken on purpose".
# Copies the tree, breaks ONE QM-018 claim per copy, runs the qm018 suite
# against it and expects a real FAIL line. Mutants must parse: check.js runs
# first and a copy that does not parse is reported, never counted.
#
#   bash tools/harness/mutate-qm018.sh [tag]
set -u
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC="C:/Users/black/wow-addons/quartermaster/src/Quartermaster"
HARN="C:/Users/black/wow-addons/quartermaster/tools/harness"
MUT="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut"
TAG="${1:-qm018}"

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
    out="$( cd "$HARN" && node run.js "$dir" harness.lua qm018.lua 2>&1 )"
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

# 1. The headers never get the drop script: the whole feature is dead.
mut_script() {
    swap "$D/UI/Main.lua" \
        'h:SetScript("OnReceiveDrag", function(self) Main.HeaderDrop(self) end)' \
        'h:SetScript("NoDropAtAll", function(self) Main.HeaderDrop(self) end)'
}
# 2. The drop ignores the header and always writes vendor.
mut_verdict() {
    swap "$D/UI/Main.lua" \
        '    local verdict, to = Main.DropVerdict(h)' \
        '    local verdict, to = "vendor", nil'
}
# 3. The combat guard is gone: a drop in combat writes an override.
mut_combat() {
    swap "$D/UI/Main.lua" \
        '    if InCombat() then
        lastDrop = "ignored: combat (" .. key .. ")"' \
        '    if false then
        lastDrop = "ignored: combat (" .. key .. ")"'
}
# 4. The item is left stuck on the cursor (no ClearCursor).
mut_release() {
    swap "$D/UI/Main.lua" \
        '    Main.ReleaseCursor()
    if InCombat() then' \
        '    if InCombat() then'
}
# 5. No header ever lights up as a drop target.
mut_highlight() {
    swap "$D/UI/Main.lua" \
        '            ns.Skin.DropTarget(h, able and Main.DropVerdict(h) ~= nil)' \
        '            ns.Skin.DropTarget(h, false)'
}
# 6. The Muted header becomes a drop target (it writes look).
mut_muted() {
    swap "$D/UI/Main.lua" \
        '    if v == nil or v == "muted" then return nil end' \
        '    if v == nil then return nil end
    if v == "muted" then v = "look" end'
}
# 7. The drop writes to the bags (a Pickup) -- the read-only rule broken.
mut_bagwrite() {
    swap "$D/UI/Main.lua" \
        '    Main.ReleaseCursor()
    if InCombat() then' \
        '    ns.Call({ "C_Container.PickupContainerItem" }, 0, 1)
    Main.ReleaseCursor()
    if InCombat() then'
}
# 8. The poll backstop never resolves a drop the script did not deliver.
mut_poll() {
    swap "$D/UI/Main.lua" \
        '            if Main.Drop.armed then' \
        '            if false then'
}
# 9. The combat refusal nags on every drop instead of once.
mut_once() {
    swap "$D/UI/Main.lua" \
        '        if not Main.Drop.warnedCombat then' \
        '        if true then'
}
# 10. Anything on the cursor counts as an item (a spell gets classified).
mut_cursortype() {
    swap "$D/UI/Main.lua" \
        '            if kind ~= "item" then return nil, tostring(kind) end' \
        '            if false then return nil, tostring(kind) end'
}

for m in script verdict combat release highlight muted bagwrite poll once cursortype; do
    D="$MUT/$TAG-$m"
    case "$m" in
        script)     run_one script mut_script ;;
        verdict)    run_one verdict mut_verdict ;;
        combat)     run_one combat mut_combat ;;
        release)    run_one release mut_release ;;
        highlight)  run_one highlight mut_highlight ;;
        muted)      run_one muted mut_muted ;;
        bagwrite)   run_one bagwrite mut_bagwrite ;;
        poll)       run_one poll mut_poll ;;
        once)       run_one once mut_once ;;
        cursortype) run_one cursortype mut_cursortype ;;
    esac
done
