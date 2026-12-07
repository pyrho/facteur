#!/bin/bash
# ensure-tooling.sh -- keep the gate's non-repo dependencies somewhere the
# 24-hour scratch prune cannot reach (it has eaten them three times: luacheck's
# node_modules twice, lupa51 once).
#
# Two dependencies live outside the repo:
#   fengari + luaparse -> node_modules  (run.js executes the Lua suites on them)
#   lupa               -> lupa51        (compile51.sh compiles with the real 5.1)
#
# They are copied from the scratch cache when it still has them, and installed
# from the network only when it does not. Idempotent: run it any time, it
# reports what it found and fixes only what is missing.
#
# Usage:  bash tools/harness/ensure-tooling.sh [--check]
#         --check exits 2 when something would have to be installed.
#
# After this passes, the gate wants:
#   export NODE_PATH="<root>/node_modules"
#   PYTHONPATH="<root>/lupa51"   (compile51.sh sets this from LUPA)
set -u

# Linux gateway: the durable tooling root lives here (see countall.sh); the
# Windows default stays for git-bash.
if [ "$(uname -s)" = "Linux" ]; then
    ROOT="${FACTEUR_TOOLING:-/home/pyrho/.local/facteur-tooling}"
else
    ROOT="${FACTEUR_TOOLING:-C:/Users/black/.local/facteur-tooling}"
fi
ROOT_U="/c/Users/black/.local/facteur-tooling"
NODE_MODS="$ROOT/node_modules"
LUPA="$ROOT/lupa51"
SCRATCH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch"
SCRATCH_U="/c/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch"

# Linux gateway: no MSYS /c mount and no win32 node bundle. POSIX paths, the
# node on PATH, and this profile's Hermes scratch as the copy-from cache.
if [ "$(uname -s)" = "Linux" ]; then
    ROOT_U="$ROOT"
    SCRATCH="/home/pyrho/.hermes/profiles/van-cleef/cache/scratch"
    SCRATCH_U="$SCRATCH"
fi

missing=0
say() { printf '%-8s %s\n' "$1" "$2"; }

# --- newest node the Hermes install bundles (the dir is version-stamped) ------
node_bin=""
if [ "$(uname -s)" = "Linux" ]; then
    if command -v node >/dev/null 2>&1; then
        node_bin="$(dirname "$(command -v node)")"
        say "ok" "node $(node -v) at $node_bin"
    else
        say "FAIL" "no node on PATH -- run.js cannot start"
        missing=1
    fi
else
    for d in /c/Users/black/AppData/Local/hermes/tools/node-*-win32-x64; do
        [ -x "$d/node.exe" ] && node_bin="$d"
    done
    if [ -z "$node_bin" ]; then
        say "FAIL" "no node in the Hermes tools dir -- run.js cannot start"
        missing=1
    else
        say "ok" "node $("$node_bin/node.exe" -v) at $node_bin"
    fi
fi

# --- fengari + luaparse -------------------------------------------------------
if [ -f "$NODE_MODS/fengari/src/fengari.js" ] && [ -d "$NODE_MODS/luaparse" ]; then
    say "ok" "node_modules present ($(ls "$NODE_MODS" | wc -l | tr -d ' ') packages)"
elif [ "${1:-}" = "--check" ]; then
    say "MISSING" "node_modules (fengari/luaparse) -- would copy from scratch or npm install"
    missing=1
elif [ -d "$SCRATCH_U/luacheck/node_modules/fengari" ]; then
    mkdir -p "$ROOT_U" && cp -r "$SCRATCH_U/luacheck/node_modules" "$ROOT_U/" \
        && say "copied" "node_modules from the scratch cache"
else
    mkdir -p "$ROOT_U"
    ( export PATH="$node_bin:$PATH"
      npm install --prefix "$ROOT" --no-audit --no-fund --loglevel=error fengari luaparse ) \
        && say "installed" "node_modules via npm"
fi

# --- lupa (Lua 5.1 compiler) --------------------------------------------------
if [ -d "$LUPA/lupa" ]; then
    say "ok" "lupa51 present ($(du -sh "$LUPA" 2>/dev/null | cut -f1))"
elif [ "${1:-}" = "--check" ]; then
    say "MISSING" "lupa51 -- would copy from scratch or pip install"
    missing=1
elif [ -d "$SCRATCH_U/lupa51/lupa" ]; then
    mkdir -p "$ROOT_U" && cp -r "$SCRATCH_U/lupa51" "$ROOT_U/" \
        && say "copied" "lupa51 from the scratch cache"
else
    mkdir -p "$ROOT_U" && pip install --quiet --target "$ROOT/lupa51" lupa \
        && say "installed" "lupa51 via pip"
fi

echo
echo "export NODE_PATH=\"$NODE_MODS\""
echo "export PYTHONPATH=\"$LUPA\""
[ "$missing" -eq 0 ] || exit 2
