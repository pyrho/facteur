#!/bin/bash
# compile51.sh -- compile every .lua under a directory with the REAL Lua 5.1
# compiler (lupa). Takes the directory as $1; passes an ARRAY so paths with
# spaces ("Program Files (x86)") are not word-split.
set -u
DIR="${1:-C:/Users/black/wow-addons/quartermaster/src/Facteur}"
LUPA="C:/Users/black/.local/facteur-tooling/lupa51"
[ -d "$LUPA/lupa" ] || LUPA="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/lupa51"
HERE="$(cd "$(dirname "$0")" && pwd)"
files=()
while IFS= read -r f; do files+=("$(cygpath -m "$f")"); # Live files only. deploy.sh keeps rollback copies in <addon>/backups/ (~340 .lua on the install): globbing
# them put 365 paths on ONE command line, over Windows' ~32k limit, and the launch failure was swallowed into
# "compiled ok=0 FAIL=0" -- a check that silently compiled nothing. check.js already skips them.
done < <(find "$(cygpath -u "$DIR")" -name '*.lua' ! -name '*.bak*' ! -path '*/backups/*' | sort)
cd "$HERE" || exit 2
PYTHONPATH="$LUPA" python3 lua51compile.py "${files[@]}" 2>&1 | sed 's/\r$//' | awk '/^FAIL|Traceback|Error/{print; f++} /^ok/{o++} END{print "compiled ok=" o+0 " FAIL=" f+0}'
