#!/bin/bash
# QM-008 mutation run: break one line of UI/Main.lua in a copy, expect the ux1 suite to FAIL.
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC=/c/Users/black/wow-addons/quartermaster/src/Quartermaster
HARN=/c/Users/black/wow-addons/quartermaster/tools/harness
MUT=/c/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut
TAG=${1:-q8}

i=0
run_mut() {
  i=$((i+1))
  local name="$1" expr="$2"
  local dir="$MUT/$TAG-$i"
  mkdir -p "$dir"
  cp -r "$SRC/." "$dir/"
  sed -i "$expr" "$dir/UI/Main.lua"
  if diff -q "$SRC/UI/Main.lua" "$dir/UI/Main.lua" >/dev/null; then
    echo "m$i  NOT APPLIED  ($name)"
    return
  fi
  local winpath
  winpath=$(cygpath -m "$dir")
  local res
  res=$(cd "$HARN" && node run.js "$winpath" harness.lua ux1.lua 2>&1)
  local fails passes
  fails=$(echo "$res" | grep -c "^FAIL")
  passes=$(echo "$res" | grep -c "^PASS")
  local first
  first=$(echo "$res" | grep -m1 "^FAIL\|RUN error\|LOAD FAILED\|SYNTAX" | cut -c1-150)
  if [ "$fails" -gt 0 ] || echo "$res" | grep -q "RUN error\|LOAD FAILED\|SYNTAX"; then
    echo "m$i  CAUGHT   ($name)  pass=$passes fail=$fails  :: $first"
  else
    echo "m$i  SURVIVED ($name)  pass=$passes"
  fi
}

run_mut "cycle order swapped"            's/^local CYCLE = { "keep", "mail", "auction", "vendor", "look" }/local CYCLE = { "keep", "auction", "mail", "vendor", "look" }/'
run_mut "mail not skipped without target" 's/^            if to then return "mail", to end/            do return "mail", to end/'
run_mut "filter ignored"                 's/if filterText == "" or Name_of(e):lower():find(filterText, 1, true) then/if true then/'
run_mut "fold ignored"                   's/^        if not folded then/        if true then/'
run_mut "mail piles smallest first"      's/return counts\[a\] > counts\[b\] end/return counts[a] < counts[b] end/'
run_mut "summary loses vendor count"     's/("vendor %d"):format(d.counts.vendor),/("vend %d"):format(d.counts.vendor),/'
run_mut "muted rows not dimmed"          's/FillRow(w, r, s.verdict == "muted")/FillRow(w, r, false)/'
run_mut "no mailbox line"                's/if not MailboxOpen() then empty = empty/if false then empty = empty/'
run_mut "shift ignored"                  's/Main.ClickChip(row, ShiftDown())/Main.ClickChip(row, false)/'
run_mut "override never set"             's/local ok, why = judge:SetOverride(id, verdict, to)/local ok, why = true/'
run_mut "Fill mail takes 2nd pile"       's/local to = MailTargets(rows)\[1\]/local to = MailTargets(rows)[2]/'
run_mut "common items get a colour"      's/^local QUALITY_RGB = {/local QUALITY_RGB = { [1] = { 1, 1, 1 },/'
run_mut "chip text wrong colour"         's/chip.label:SetText(("|c%s%s|r"):format(color, TAG\[verdict\] or "?"))/chip.label:SetText(("|c%s%s|r"):format(COLOR.look, TAG[verdict] or "?"))/'
run_mut "old window size"                's/^local WIN_W, WIN_H = 620, 560/local WIN_W, WIN_H = 440, 470/'
run_mut "no price total"                 's/if d.value > 0 and ns.Prices and ns.Prices.Money then/if false and ns.Prices.Money then/'
run_mut "typing rescans the bags"        's/^            filterText = text$/            filterText = text; Refresh(); return/'
run_mut "empty-bag line gone"            's/empty = "Bags are empty " .. DASH .. " Rescan"/empty = ""/'
run_mut "chip right-click cycles"        's/if button == "RightButton" then$/if false then/'
