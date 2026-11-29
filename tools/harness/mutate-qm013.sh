#!/bin/bash
# QM-013 mutation run: break ONE line of the visual layer in a copy, expect the
# ux3 suite to FAIL. A suite that has never been seen failing is not evidence.
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
SRC=/c/Users/black/wow-addons/quartermaster/src/Quartermaster
HARN=/c/Users/black/wow-addons/quartermaster/tools/harness
MUT="${TMPDIR:-/tmp}/qm-mut"
TAG=${1:-q13}

i=0
# Baseline: the pristine tree must pass, or the mutants prove nothing.
base=$(cd "$HARN" && node run.js "$(cygpath -m "$SRC")" harness.lua ux3.lua 2>&1)
if [ "$(echo "$base" | grep -c '^FAIL')" -ne 0 ]; then
  echo "BASELINE BROKEN -- aborting"; echo "$base" | grep '^FAIL'; exit 1
fi
echo "baseline  PASS ($(echo "$base" | grep -c '^PASS') checks)"
run_mut() {
  i=$((i+1))
  local name="$1" file="$2" expr="$3"
  local dir="$MUT/$TAG-$i"
  mkdir -p "$dir"
  cp -r "$SRC/." "$dir/"
  sed -i "$expr" "$dir/$file"
  if diff -q "$SRC/$file" "$dir/$file" >/dev/null; then
    echo "m$i  NOT APPLIED  ($name)"
    FAILED=$(( ${FAILED:-0} + 1 ))
    return
  fi
  local winpath res fails passes first
  winpath=$(cygpath -m "$dir")
  res=$(cd "$HARN" && node run.js "$winpath" harness.lua ux3.lua 2>&1)
  fails=$(echo "$res" | grep -c "^FAIL")
  passes=$(echo "$res" | grep -c "^PASS")
  first=$(echo "$res" | grep -m1 "^FAIL\|RUN error\|LOAD FAILED\|SYNTAX" | cut -c1-140)
  if [ "$fails" -gt 0 ] || echo "$res" | grep -q "RUN error\|LOAD FAILED\|SYNTAX"; then
    echo "m$i  CAUGHT   ($name)  pass=$passes fail=$fails  :: $first"
  else
    echo "m$i  SURVIVED ($name)  pass=$passes"
    FAILED=$(( ${FAILED:-0} + 1 ))
  fi
}

run_mut "no row band at all"        UI/Main.lua 's/if ns.Skin then ns.Skin.RowStripe(w, nRows) end/if false then end/'
run_mut "band on every row"         UI/Skin.lua 's/if (tonumber(index) or 0) % 2 == 0 then/if true then/'
run_mut "band is a slab"            UI/Skin.lua 's/stripe    = hex("#ffffff0a")/stripe    = hex("#ffffff80")/'
run_mut "no title band"             UI/Skin.lua 's/local bar = Solid(frame, "BACKGROUND", -6, T.panel)/local bar = Solid(frame, "BACKGROUND", -6, T.footer)/'
run_mut "no version chip"           UI/Main.lua 's/if ns.Skin then ns.Skin.VersionChip(frame, close) end/if false then end/'
run_mut "pressed wash never shows"  UI/Skin.lua 's/^        if p then p:Show() end$/        -- mutant/'
run_mut "no section underline"      UI/Skin.lua 's/local rule = Solid(h, "BORDER", 9, T.accentRule, 0.55)/local rule = Solid(h, "BORDER", 9, T.border, 0.55)/'
run_mut "hint text unreadable"      UI/Skin.lua 's/textDim   = hex("#c2c5cc")/textDim   = hex("#2a2a2a")/'
run_mut "hex alpha read first"      UI/Skin.lua 's/a = (tonumber(h:sub(7, 8), 16) or 255) \/ 255/a = (tonumber(h:sub(1, 2), 16) or 255) \/ 255/'
run_mut "accent becomes grey"       UI/Skin.lua 's/accent      = hex("#58a6ffe6")/accent      = hex("#808080e6")/'
run_mut "mute chip has no box"      UI/Main.lua 's/if ns.Skin then ns.Skin.ChipActive(chip, mutedVerdict\[v\]) end/if false then end/'

# QM-013 round 2: the settings page (/gold) chrome.
run_mut "settings loses its ground" UI/Settings.lua 's/^        ns.Skin.Ground(frame, px)$/        -- mutant/'
run_mut "settings loses its band"   UI/Settings.lua 's/^        ns.Skin.HeaderBar(frame, HEAD_H, px)$/        -- mutant/'
run_mut "settings loses its footer" UI/Settings.lua 's/^        ns.Skin.FooterBar(frame, FOOT_H, px)$/        -- mutant/'
run_mut "GOLD underline gone"       UI/Settings.lua 's/    if ns.Skin then ns.Skin.TitleRule(frame, goldTitle) end/    -- mutant/'
run_mut "WHO IS WHO underline gone" UI/Settings.lua 's/    if ns.Skin then ns.Skin.TitleRule(frame, whoTitle) end/    -- mutant/'
run_mut "popup is a bare frame"     UI/Settings.lua 's/^        ns.Skin.Popup(list)$/        list.__qmPopup = nil/'

echo
if [ "${FAILED:-0}" -eq 0 ]; then echo "all $i mutants CAUGHT"; else echo "${FAILED:-0} of $i mutant(s) MISSED"; exit 1; fi
