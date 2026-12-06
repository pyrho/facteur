#!/bin/bash
# compile51.sh -- compile every .lua under a directory with the REAL Lua 5.1
# compiler (lupa). Takes the directory as $1; passes an ARRAY so paths with
# spaces ("Program Files (x86)") are not word-split.
set -u
# Linux gateway: POSIX paths, FACTEUR_TOOLING root, and a CPython that can
# import lupa51 (it is built for cp314; a 3.13 python3 silently compiles
# nothing -- "compiled ok=0 FAIL=0" is a tooling failure, never a pass).
if [ "$(uname -s)" = "Linux" ]; then
    DIR="${1:-/home/pyrho/projects/facteur/src/Facteur}"
    LUPA="${FACTEUR_TOOLING:-/home/pyrho/.local/facteur-tooling}/lupa51"
    [ -d "$LUPA/lupa" ] || LUPA="/home/pyrho/.hermes/profiles/van-cleef/cache/scratch/lupa51"
    CYG_M() { printf '%s' "$1"; }
    CYG_U() { printf '%s' "$1"; }
else
    DIR="${1:-C:/Users/black/wow-addons/quartermaster/src/Facteur}"
    LUPA="C:/Users/black/.local/facteur-tooling/lupa51"
    [ -d "$LUPA/lupa" ] || LUPA="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/lupa51"
    CYG_M() { cygpath -m "$1"; }
    CYG_U() { cygpath -u "$1"; }
fi
HERE="$(cd "$(dirname "$0")" && pwd)"
files=()
while IFS= read -r f; do files+=("$(CYG_M "$f")"); # Live files only. deploy.sh keeps rollback copies in <addon>/backups/ (~340 .lua on the install): globbing
# them put 365 paths on ONE command line, over Windows' ~32k limit, and the launch failure was swallowed into
# "compiled ok=0 FAIL=0" -- a check that silently compiled nothing. check.js already skips them.
done < <(find "$(CYG_U "$DIR")" -name '*.lua' ! -name '*.bak*' ! -path '*/backups/*' | sort)
cd "$HERE" || exit 2
# lupa51 is cp314: pick a python that can import it, or the compile is fake.
PY=python3
PYTHONPATH="$LUPA" "$PY" -c 'import lupa.lua51' 2>/dev/null || {
    PY="$(command -v python3.14 2>/dev/null || echo /home/pyrho/.local/share/uv/python/cpython-3.14-linux-x86_64-gnu/bin/python3)"
}
PYTHONPATH="$LUPA" "$PY" lua51compile.py "${files[@]}" 2>&1 | sed 's/\r$//' | awk '/^FAIL|Traceback|Error/{print; f++} /^ok/{o++} END{print "compiled ok=" o+0 " FAIL=" f+0}'
