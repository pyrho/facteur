#!/bin/bash
# QM-004 mutation run: break one line of Judge.lua / Mail.lua in a COPY, expect the
# splitstack suite to FAIL. Usage: tools/harness/mutate-split.sh <fresh-tag>
# (copies land in scratch/qm-mut/<tag>-N; the repo is never touched).
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC=/c/Users/black/wow-addons/quartermaster/src/Quartermaster
HARN=/c/Users/black/wow-addons/quartermaster/tools/harness
MUT=/c/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut
TAG=${1:-q4}

i=0
run_mut() {
  i=$((i+1))
  local name="$1" file="$2" expr="$3"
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
  res=$(cd "$HARN" && node run.js "$winpath" harness.lua splitstack.lua 2>&1)
  fails=$(echo "$res" | grep -c "^FAIL")
  passes=$(echo "$res" | grep -c "^PASS")
  first=$(echo "$res" | grep -m1 "^FAIL\|RUN error\|LOAD FAILED\|SYNTAX" | cut -c1-140)
  if [ "$fails" -gt 0 ] || echo "$res" | grep -q "RUN error\|LOAD FAILED\|SYNTAX"; then
    echo "m$i  CAUGHT   ($name)  pass=$passes fail=$fails  :: $first"
  else
    echo "m$i  SURVIVED ($name)  pass=$passes"
  fi
}

# Judge: how much of a straddling stack is mailed
run_mut "keepHere ignores units already kept"  Logic/Judge.lua 's/local keepHere = cap - already/local keepHere = cap/'
run_mut "mails the whole straddling stack"    Logic/Judge.lua 's/local send = count - keepHere/local send = count/'
run_mut "split flag never set"               Logic/Judge.lua 's/split = sendCount < stackCount,/split = false,/'
run_mut "stack equal to the cap is mailed"   Logic/Judge.lua 's/elseif already + count > cap then/elseif already + count >= cap then/'
# Mail: the split itself
run_mut "splits one too few"                 Logic/Mail.lua 's/"C_Container.SplitContainerItem" }, bag, slot, need)/"C_Container.SplitContainerItem" }, bag, slot, need - 1)/'
run_mut "attaches before the split settles"  Logic/Mail.lua 's/if gotID == itemID and gotCount == need and not locked then/if gotID == itemID and gotCount == need then/'
run_mut "splits a stack that equals the count" Logic/Mail.lua 's/stackCount > need)$/stackCount >= need)/'
run_mut "oversize attachment kept"           Logic/Mail.lua 's/actual > wantCount then/actual > wantCount + 1000 then/'
run_mut "split may land in any bag family"   Logic/Mail.lua 's/(free == nil or free > 0) and family == 0 then/(free == nil or free > 0) then/'
run_mut "no timeout on a stuck split"        Logic/Mail.lua 's/if tries >= Mail.SPLIT_TRIES then/if false then/'
run_mut "mailbox close ignored mid-split"    Logic/Mail.lua '/local function WaitSplit()/,/tries = tries + 1/ s/if Aborted() then return end/if false then return end/'
run_mut "combat ignored mid-split"           Logic/Mail.lua '/if InCombatLockdown and InCombatLockdown() then/ s/if InCombatLockdown and InCombatLockdown() then/if false then/'
# Mail: which stack
run_mut "exact bag/slot ignored"             Logic/Mail.lua 's/if item.bag ~= nil and item.slot ~= nil then/if false then/'
run_mut "finder skips the reagent bag"       Logic/Mail.lua 's/^    local bags = BagIDs()$/    local bags = { 0, 1, 2, 3, 4 }/'
run_mut "item ID no longer checked"          Logic/Mail.lua 's/if wantID and id ~= wantID then return false, "other" end//'
run_mut "locked stack still taken"           Logic/Mail.lua 's/if locked then return false, "locked" end//'
run_mut "link text decides again"            Logic/Mail.lua 's/^    if not wantID then$/    if true then/'
run_mut "mail slot 1 overwritten"            Logic/Mail.lua 's/if ok and not held then return i end/if ok then return i end/'
run_mut "skip reason dropped"                Logic/Mail.lua 's/local why = type(slot) == "string" and slot or "no stack found"/local why = "no stack found"/'
