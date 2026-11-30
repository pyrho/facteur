#!/bin/bash
# QM-020c mutation run: break ONE line of UI/Main.lua or UI/Settings.lua in a copy,
# expect the ux4 suite to FAIL on a named check.
# Usage: mutate-ux4.sh <fresh-tag>   (copies land in scratch/qm-mut/<tag>-N; the repo is never touched)
# CAUGHT only counts a real "FAIL <check name>" line: a SYNTAX / LOAD FAILED / RUN error is
# printed as BROKEN and is NOT a catch, and a 0 PASS / 0 FAIL run is SUITE-DID-NOT-RUN.
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC=/c/Users/black/wow-addons/quartermaster/src/Quartermaster
HARN=/c/Users/black/wow-addons/quartermaster/tools/harness
MUT=/c/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut
TAG=${1:-ux4m}

i=0
caught=0
total=0
run_mut() {
  i=$((i+1))
  total=$((total+1))
  local name="$1" expr="$2" file="${3:-UI/Main.lua}"
  local dir="$MUT/$TAG-$i"
  mkdir -p "$dir"
  cp -r "$SRC/." "$dir/"
  sed -i "$expr" "$dir/$file"
  if diff -q "$SRC/$file" "$dir/$file" >/dev/null; then
    echo "m$i  NOT APPLIED  ($name)"
    return
  fi
  local winpath res fails passes first
  winpath=$(cygpath -m "$dir")
  res=$(cd "$HARN" && node run.js "$winpath" harness.lua ux4.lua 2>&1)
  fails=$(echo "$res" | grep -c "^FAIL")
  passes=$(echo "$res" | grep -c "^PASS")
  if echo "$res" | grep -q "SYNTAX\|LOAD FAILED\|harness load error"; then
    echo "m$i  BROKEN   ($name)  does not parse/load - NOT a catch"
    return
  fi
  if [ "$fails" -eq 0 ] && [ "$passes" -eq 0 ]; then
    echo "m$i  SUITE-DID-NOT-RUN ($name)"
    return
  fi
  first=$(echo "$res" | grep -m1 "^FAIL" | cut -c1-150)
  if [ "$fails" -gt 0 ]; then
    caught=$((caught+1))
    echo "m$i  CAUGHT   ($name)  pass=$passes fail=$fails  :: $first"
  else
    echo "m$i  SURVIVED ($name)  pass=$passes"
  fi
}

run_mut "menu entry opens the KEEP prompt"   's/add("Everyone needs at least...", function() Main.OpenMinPrompt(row) end)/add("Everyone needs at least...", function() OpenKeepPrompt(row) end)/'
run_mut "menu label renamed"                 's/add("Everyone needs at least...", function()/add("Everyone needs...", function()/'
run_mut "Enter does not apply"               's/box:SetScript("OnEnterPressed", Main.ApplyMinPrompt)/-- no enter/'
run_mut "Esc applies the box"                's/box:SetScript("OnEscapePressed", function() p:Hide() end)/box:SetScript("OnEscapePressed", function() Main.ApplyMinPrompt() end)/'
run_mut "bad value is accepted as a number"  's/elseif text:match("^%d+$") then/elseif true then/'
run_mut "prompt never prefills"              's/p.box:SetText(current and tostring(current) or "")/p.box:SetText("")/'
run_mut "prompt registered for ESC"          's/^    p:SetBackdropColor(0, 0, 0, 0.96)$/    p:SetBackdropColor(0, 0, 0, 0.96) table.insert(UISpecialFrames, "QuartermasterMinPrompt")/'
run_mut "window close leaves the prompt up"  's/^        if Main.minPrompt then Main.minPrompt:Hide() end$/        -- prompt survives/'
run_mut "floor hint dropped from the row"    's/^        or Main.FloorHint(e.itemID) or hint$/        or hint/'
run_mut "floor hint overwrites the reason"   's/^        or Main.FloorHint(e.itemID) or hint$/        or Main.FloorHint(e.itemID) or hint if Main.FloorHint(e.itemID) then widget.reason:SetText(hint) end/'
run_mut "Judge floorHint shadowed by generic" 's/^    hint = (type(r.floorHint) == "string" and r.floorHint ~= "" and r.floorHint)$/    hint = false/'
run_mut "floor hint is never clipped"        's/^    hint = hint ~= "" and Truncate(hint, 46) or ""$/    hint = hint/'
run_mut "hint never names who is short"      's/^    if type(list) == "table" and #list > 0 then$/    if false then/'
run_mut "settings Clear does not clear"      's/^    ns.Judge:ClearMinimum(id)$/    -- kept/' UI/Settings.lua
run_mut "settings Clear all clears nothing"  's/for _, e in ipairs(FloorList()) do ns.Judge:ClearMinimum(e.id) end/for _, e in ipairs({}) do ns.Judge:ClearMinimum(e.id) end/' UI/Settings.lua
run_mut "settings has no empty-state line"   's/^        floorUI.empty:Show()$/        floorUI.empty:Hide()/' UI/Settings.lua
run_mut "settings unknown item has no fallback" 's/return "item " .. tostring(id)$/return ""/' UI/Settings.lua

echo "== $caught of $total mutants CAUGHT by a named FAIL =="
