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
        '        if InCombat() then
        state.lastBlock = "in combat"' \
        '        if false then
        state.lastBlock = "in combat"'
}
# 3. No vendor-open check: the click sells with the window shut.
mut_vendoropen() {
    swap "$D/UI/Vendor.lua" \
        '    local open, whyNot = VendorOpen(true)' \
        '    local open, whyNot = true, nil'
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
# 10. QM-024 (was "the row does not redraw after a sale" -- 0.19.5 removed the
#     inline Draw(), so that mutant no longer applied): the cold item cache never
#     triggers a redraw, so the first vendor stays empty until it is reopened.
mut_cacheclosed() {
    swap "$D/UI/Vendor.lua" \
        '    if frame and frame:IsShown() then Vendor.Draw() end
    local Main = ns.Main' \
        '    if false then Vendor.Draw() end
    local Main = ns.Main'
}
# 13. QM-024: the event is registered but never handled (no cold-cache refresh).
mut_cacheevent() {
    swap "$D/UI/Vendor.lua" \
        '    if event == "ITEM_DATA_LOAD_RESULT" then Vendor.ItemLoaded(a, b) end' \
        '    if false then Vendor.ItemLoaded(a, b) end'
}
# 14. QM-024: no coalescing -- one full rescan per item the client caches.
mut_cachedebounce() {
    swap "$D/UI/Vendor.lua" \
        '    if cacheQueued then return false end' \
        '    if false then return false end'
}
# 15. QM-024: a 0x0 merchant rect anchors the panel to it (screen bottom-left).
mut_zerorect() {
    swap "$D/UI/Vendor.lua" \
        '    if w <= 0 or h <= 0 then return nil end' \
        '    if false then return nil end'
}
# 16. QM-024: the screen-edge fallback is sticky again -- never re-place.
mut_stickyfallback() {
    swap "$D/UI/Vendor.lua" \
        '    if state.anchored == "screen" and not state.moved then ArmRetry() end' \
        '    if false then ArmRetry() end'
}
# 17. QM-024: the retry ticks but never places anything.
mut_noretry() {
    swap "$D/UI/Vendor.lua" \
        '    retryTicks = (retryTicks or 0) - 1
    PlaceNow()' \
        '    retryTicks = (retryTicks or 0) - 1'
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

# ---- QM-025: right-click keeps -------------------------------------------------
# 18. The row registers only the left button: the client never delivers the
#     right-click at all (the hand-called OnClick would still work -- this is
#     exactly the failure a suite that drives OnClick cannot see by itself).
mut_keepreg() {
    swap "$D/UI/Vendor.lua" \
        '    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")' \
        '    row:RegisterForClicks("LeftButtonUp")'
}
# 19. The right-click branch was never written: right-click does nothing.
mut_keepdrop() {
    swap "$D/UI/Vendor.lua" \
        '    row:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            return Vendor:KeepRow(self)
        end
        return Vendor:SellRow(self)
    end)' \
        '    row:SetScript("OnClick", function(self, button)
        if button ~= "RightButton" then return Vendor:SellRow(self) end
        return false
    end)'
}
# 20. The right-click is routed into the SALE: it must not sell.
mut_keepbranch() {
    swap "$D/UI/Vendor.lua" \
        '    row:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            return Vendor:KeepRow(self)
        end
        return Vendor:SellRow(self)
    end)' \
        '    row:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            return Vendor:SellRow(self)
        end
        return Vendor:SellRow(self)
    end)'
}
# 21. No immediate redraw: the kept row stays on the panel (no event would move it).
mut_keepdraw() {
    swap "$D/UI/Vendor.lua" \
        '    -- No event will fire for this: draw now, or the row sits there contradicting
    -- the verdict it just wrote.
    Vendor.Draw()
    return true' \
        '    return true'
}
# 22. The override is never written: nothing changes on the next scan.
mut_keepnoverride() {
    swap "$D/UI/Vendor.lua" \
        '        ok, why = judge:SetOverride(itemID, "keep")' \
        '        ok, why = true, nil'
}
# 23. The wrong verdict is written: the item stays vend and the row stays too.
mut_keepwrong() {
    swap "$D/UI/Vendor.lua" \
        '        ok, why = judge:SetOverride(itemID, "keep")' \
        '        ok, why = judge:SetOverride(itemID, "vendor")'
}
# 24. The player is not told: the keep happens silently.
mut_keepchat() {
    swap "$D/UI/Vendor.lua" \
        '    ns.Print("Kept " .. name .. " - it will not be offered to a vendor")' \
        '    local _ = name'
}
# 25. The keep is not counted for /qm debug.
mut_keepcount() {
    swap "$D/UI/Vendor.lua" \
        '    state.kept = (state.kept or 0) + 1' \
        '    state.kept = state.kept or 0'
}
# 26. The tooltip still advertises the old single-button row.
mut_keeptooltip() {
    swap "$D/UI/Vendor.lua" \
        '        GameTooltip:AddLine("Right-click: keep it (stop offering it here)",' \
        '        GameTooltip:AddLine("Click: sell one stack to this vendor",'
}
# 27. The keep path grows a combat guard: a mid-fight right-click dies (it only
#     writes SavedVariables, so it has no reason to).
mut_keepcombat() {
    swap "$D/UI/Vendor.lua" \
        '    local judge = ns.Judge
    local ok, why = false, "no judge"' \
        '    if InCombat() then return false end
    local judge = ns.Judge
    local ok, why = false, "no judge"'
}

for m in filter combat vendoropen cursor rejudge twostacks side cover total cacheclosed cacheevent cachedebounce zerorect stickyfallback noretry close live \
    keepreg keepdrop keepbranch keepdraw keepnoverride keepwrong keepchat keepcount keeptooltip keepcombat; do
    D="$MUT/$TAG-$m"
    run_one "$m" "mut_$m"
done
