#!/bin/bash
# QM-009 mutation run: break one line of UI/Main.lua (or Logic/Debug.lua) in a copy, expect the ux2 suite to FAIL.
# Usage: mutate-ux2.sh <tag>   (copies land in scratch/qm-mut/<tag>-N; the repo is never touched)
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/.local/facteur-tooling/node_modules"
SRC=/c/Users/black/wow-addons/quartermaster/src/Facteur
HARN=/c/Users/black/wow-addons/quartermaster/tools/harness
MUT=/c/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/qm-mut
TAG=${1:-q9}

i=0
run_mut() {
  i=$((i+1))
  local name="$1" expr="$2" file="${3:-UI/Main.lua}"
  local dir="$MUT/$TAG-$i"
  mkdir -p "$dir"
  cp -r "$SRC/." "$dir/"
  sed -i "$expr" "$dir/$file"
  if diff -q "$SRC/$file" "$dir/$file" >/dev/null; then
    echo "m$i  NOT APPLIED  ($name)"
    return
  fi
  local winpath
  winpath=$(cygpath -m "$dir")
  local res
  res=$(cd "$HARN" && node run.js "$winpath" harness.lua ux2.lua 2>&1)
  local fails passes first
  fails=$(echo "$res" | grep -c "^FAIL")
  passes=$(echo "$res" | grep -c "^PASS")
  first=$(echo "$res" | grep -m1 "^FAIL\|RUN error\|LOAD FAILED\|SYNTAX" | cut -c1-140)
  if [ "$fails" -gt 0 ] || echo "$res" | grep -q "RUN error\|LOAD FAILED\|SYNTAX"; then
    echo "m$i  CAUGHT   ($name)  pass=$passes fail=$fails  :: $first"
  else
    echo "m$i  SURVIVED ($name)  pass=$passes"
  fi
}

run_mut "ApplyVerdict refreshes twice"      's/^    if Main.Refresh then Main.Refresh() end$/    if Main.Refresh then Main.Refresh() Main.Refresh() end/'
run_mut "ApplyVerdict does not dedupe"      's/^        if not seen\[id\] then$/        if true then/'
run_mut "ctrl-click only adds"              's/if selected\[id\] then selected\[id\] = nil else selected\[id\] = true end/selected[id] = true/'
run_mut "plain click does not clear"        's/^        selected = { \[id\] = true }$/        selected[id] = true/'
run_mut "Render keeps vanished items"       's/if not listed\[id\] then selected\[id\] = nil end/if false then selected[id] = nil end/'
run_mut "Ctrl+A takes muted rows"           's/if not vr.isMuted and vr.itemID then/if vr.itemID then/'
run_mut "menu offers the current toon"      's/if name == "" or ns.SameToon(name, me) then return end/if name == "" then return end/'
run_mut "bulk click ignores combat"         's/if InCombat() or (self.IsEnabled and not self:IsEnabled()) then return end/if false then return end/'
run_mut "chip cycling ignores combat"       '/^function Main.ClickChip/,/^end/ s/if InCombat() then return end/if false then return end/'
run_mut "nothing under the mouse applies"   's/if not verdict then lastDrop = "no target: cursor over " .. tostring(where) return end/if not verdict then verdict = "vendor" end/'
run_mut "release outside still fires"       's/if not inside then lastDrop = "cancelled: released outside the window" return end/if false then return end/'
run_mut "4px rule removed"                  's/return (dx \* dx + dy \* dy) >= DRAG_PX \* DRAG_PX/return true/'
run_mut "mouse-up after a drag is a click"  's/elseif not suppressClick then/else/'
run_mut "drag from unselected row"          's/^    if not selected\[e.itemID\] then$/    if false then/'
run_mut "shift-click header selects nothing" 's/if SelectSection then SelectSection(self.__rows) end/-- no-op/'
run_mut "no mouse-up backstop"              's/if LeftReleased() then FinishDrag(dragRow) return end/-- no backstop/'
run_mut "selection survives closing"        's/if Main.ClearSelection then Main.ClearSelection() end/-- keep/'
run_mut "bulk bar always shown"             's/local show = n >= 1/local show = true/'
run_mut "leaving the window does not cancel" 's/if not CursorInWindow() then CancelDrag("cancelled: cursor left the window") return end/-- stays/'
run_mut "hint text changed"                 's/drag onto a group to move/drag onto a section to move/'
run_mut "muted rows inside a range"         's/(not vr.isMuted or idx == anchorIdx or idx == targetIdx)/true/'
run_mut "<4px release is not a click"       's/^        ClickRow(r)$/        -- no click/'
run_mut "ghost strata"                      's/ghost:SetFrameStrata("TOOLTIP")/ghost:SetFrameStrata("DIALOG")/'
run_mut "ghost size"                        's/ghost:SetSize(180, 22)/ghost:SetSize(160, 22)/'
run_mut "Mail enabled with no toon"         's/local ok = (not inCombat) and hasMailTarget/local ok = (not inCombat)/'
run_mut "Mail button drop guesses a toon"   's/if #cands > 1 then$/if false then/'
run_mut "drop onto the Muted header"        's/if cand.__verdict and cand.__verdict ~= "muted" then/if cand.__verdict then/'
run_mut "debug drops the selection count"   's/ selected=%d drop=%s/ drop=%s/' Logic/Debug.lua
# t_eb2fc058 (TEMPORARY, the ITEMS drag diagnostic): the recorder's own rules --
# off is off, the buffer is bounded, and the unselected-row state is recorded.
run_mut "trace records while off"           's/^    if not trace.on then return end$/    if false then return end/'
run_mut "trace buffer unbounded"            's/^    if #trace.lines >= TRACE_MAX then$/    if false then/'
run_mut "trace forgets the unselected row"  's/^    local inSel = selected\[e.itemID\] and true or false$/    local inSel = true/'
run_mut "trace drops the 4px crossing"      's/^            TracePoint("watch:cross", "%s passed the 4px test", TraceRow(pendingDrag))$/            -- no watch point/'
