#!/bin/bash
# textures.sh -- does THIS game path carry the client's TEXTURE data? (QM-221)
#
#   bash tools/wowlua/textures.sh [PATH]      # default: $WOWLUA_WOW_PATH
#   -> one line on stdout: "true <where it found it>" | "false <why not>"
#
# Why this is its own script: two callers ask the question -- stage.sh (which
# writes tests/machine.wowlua, the fact every pixel assert reads) and run.sh
# (which refuses BLESS=1 without textures, because `-u` would write goldens with
# the magenta placeholder and DROP the ones it never compared). One rule, one
# place, so a bless can never disagree with the skip.
#
# Why Data/ and not "the directory exists": since 2026-12-12 the gateway holds
# the player's own 20 TTFs at ~/.wowlua/wowpath. Fonts are NOT textures -- that
# tree makes every font measurement real and still draws every item icon as the
# magenta "missing texture" placeholder, so judging on existence alone would
# hard-fail 12 pixel asserts on a machine that cannot see one icon. The textures
# live in the client's CASC, which sits at <install>/Data (retail-family roots)
# or <install>/_forever_/Data (a flavour-local CASC). Anything else is a partial
# copy: fonts only.
#
# Exit status is 0 either way: this answers a question, it does not check a rule.
set -u
P="${1:-${WOWLUA_WOW_PATH:-}}"
if [ -z "$P" ]; then
  echo "false WOWLUA_WOW_PATH is unset"
  exit 0
fi
if [ ! -d "$P" ]; then
  echo "false $P is not a directory"
  exit 0
fi
# A directory NAMED Data/ is not evidence of a CASC store: partial installs and
# empty mountpoints exist, and an empty Data/ would flip 12 pixel asserts from a
# visible SKIP to a hard failure on the placeholder. A readable install carries
# both CASC index files and at least one non-empty data archive: WoW lays them
# out as Data/indices/*.idx and Data/data/data.* (the .idx files point into the
# archive bytes). Require the pair, non-empty.
for d in "$P/Data" "$P/_forever_/Data"; do
  [ -d "$d" ] || continue
  has_index=false
  has_archive=false
  if [ -d "$d/indices" ]; then
    while IFS= read -r -d '' f; do
      [ -s "$f" ] && { has_index=true; break; }
    done < <(find "$d/indices" -type f -name '*.idx' -print0 2>/dev/null)
  fi
  if [ -d "$d/data" ]; then
    while IFS= read -r -d '' f; do
      [ -s "$f" ] && { has_archive=true; break; }
    done < <(find "$d/data" -type f -name 'data.*' -print0 2>/dev/null)
  fi
  if [ "$has_index" = true ] && [ "$has_archive" = true ]; then
    echo "true $d (non-empty CASC indices/*.idx and data/data.* found)"
    exit 0
  fi
done
echo "false $P has no CASC index/archive pair (needs non-empty Data/indices/*.idx and Data/data/data.*; fonts, or an empty Data/, is not enough)"
exit 0
