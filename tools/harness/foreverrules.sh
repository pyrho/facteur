#!/bin/bash
# foreverrules.sh -- the WoW Forever addon-author checklist as greps (static, ~1 s, no node).
#
#   bash tools/harness/foreverrules.sh [ADDON_DIR]      # default: src/Facteur
#
# Source: wowforeverguides.com/addons/developers "Verification Checklist" + the system
# prompt on /addons/ai-prompts (fetched 2026-12-05; the guide's own checks: beta
# 1.60.1.69913, live 1.60.1.71139). Those rules are REPORTED, not Blizzard-published, so
# this script only fails on the ones the hated-wow API index also backs (removed globals,
# CLEU, 16001, Lua 5.2 tokens, banned calls). The rest WARN (a human decides).
#
# Prints PASS / FAIL / WARN lines. Exit 1 on any FAIL. It does not replace check.js
# (5.1 parse + compile caps) or the suites; it covers rules those cannot see.
set -u
D="${1:-C:/Users/black/wow-addons/quartermaster/src/Facteur}"
fail=0
pass() { echo "PASS $1"; }
bad()  { echo "FAIL $1"; fail=1; }
warn() { echo "WARN $1"; }

# Live files only: the install carries backups/ (old copies) and *.bak-* twins that the toc
# never loads. find + -print0 also survives "Program Files (x86)" (xargs without it did not).
files() { find "$D" -type f -name '*.lua' ! -name '*.bak*' ! -path '*/backups/*' -print0; }
# code lines only (the comment filter keys on ":<line>:" because a Windows path already has "C:")
code() { files | xargs -0 grep -nE "$1" 2>/dev/null | grep -v -E ':[0-9]+:[[:space:]]*--'; }

# 1. every toc declares 16001 (alone or in a list)
for t in "$D"/*.toc; do
  case "$t" in *.bak*) continue;; esac
  if grep -q -E '^## Interface:.*16001' "$t"; then pass "01 toc interface 16001: $(basename "$t")"
  else bad "01 toc interface is not 16001: $t"; fi
done

# 2. Lua 5.2+ tokens / missing libraries (5.1 parse is check.js's job; this is the rest)
hits="$(code '(^|[^A-Za-z_.])(goto[[:space:]]+[A-Za-z_]|_ENV|require[[:space:]]*\(|dofile[[:space:]]*\(|loadfile[[:space:]]*\()|[])A-Za-z0-9_][[:space:]]+//[[:space:]]+[(A-Za-z0-9_]|(^|[^A-Za-z_.])(io|os)\.[a-z]+')"
[ -z "$hits" ] && pass "02 no goto / // / _ENV / require / io / os" || { bad "02 Lua 5.2+ token or missing library:"; echo "$hits" | head -5; }

# 3. globals the client dropped (bare call; C_Item.GetItemInfo etc. are fine)
hits="$(code '(^|[^._A-Za-z])(GetSpellInfo|GetItemInfo|GetSpellBookItemName|GetNumTalentTabs|GetTalentInfo|GetNumSkillLines|GetAddOnMetadata)[[:space:]]*\(')"
[ -z "$hits" ] && pass "03 no removed global called bare" || { bad "03 removed global:"; echo "$hits" | head -5; }

# 5. combat log
hits="$(code 'COMBAT_LOG_EVENT_UNFILTERED|CombatLogGetCurrentEventInfo')"
[ -z "$hits" ] && pass "05 no combat-log reader" || { bad "05 combat log:"; echo "$hits" | head -5; }

# 8. calls the guide reports as tainting / dead (and the snippet loader)
hits="$(code 'ChatFrame_OpenChat|ChatEdit_ActivateChat|SetSuperTrackedUserWaypoint|loadstring_untainted')"
[ -z "$hits" ] && pass "08 no tainting chat/waypoint call" || { bad "08 banned call:"; echo "$hits" | head -5; }

# 7. WOW_PROJECT_ID branching (warn: legitimate if it compares CAMELOT + probes the API)
hits="$(code 'WOW_PROJECT_(ID|CLASSIC|MAINLINE)')"
[ -z "$hits" ] && pass "07 no WOW_PROJECT_ID branch" || { warn "07 WOW_PROJECT_ID branch, check it also probes the API:"; echo "$hits" | head -3; }

# 6. secret values: a file that reads unit data must mention issecretvalue
UNIT='Unit(Health|HealthMax|Name|Power|Exists|CanAttack)[[:space:]]*\('
any6=0
while IFS= read -r -d '' f; do
  grep -qE "$UNIT" "$f" || continue
  any6=1
  grep -q 'issecretvalue' "$f" && pass "06 $(basename "$f") guards unit data" || warn "06 $(basename "$f") reads unit data with no issecretvalue guard"
done < <(files)
[ "$any6" = 0 ] && pass "06 no unit-data reads (nothing to guard)"

# 9. SavedVariables: each toc SV must be named in a file that also handles ADDON_LOADED
sv="$(grep -h -E '^## SavedVariables:' "$D"/Facteur.toc "$D"/*.toc 2>/dev/null | head -1 | sed 's/^## SavedVariables:[[:space:]]*//; s/,/ /g; s///')"
for v in $sv; do
  ok9=0
  while IFS= read -r -d '' f; do
    grep -q "$v" "$f" && grep -q 'ADDON_LOADED' "$f" && { ok9=1; break; }
  done < <(files)
  [ "$ok9" = 1 ] && pass "09 $v is bound in an ADDON_LOADED file" || warn "09 $v is not tied to ADDON_LOADED anywhere"
done

# 10. combat lockdown: informational
n="$(code 'InCombatLockdown' | wc -l)"
[ "$n" -gt 0 ] && pass "10 InCombatLockdown used in $n places" || warn "10 no InCombatLockdown check (fine if no protected frame is touched)"

[ "$fail" = 0 ] && echo "foreverrules: OK" || echo "foreverrules: FAILED"
exit "$fail"
