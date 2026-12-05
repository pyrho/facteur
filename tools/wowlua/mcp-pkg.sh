#!/bin/bash
# mcp-pkg.sh -- (re)build the durable package that `wowlua mcp` runs against.
#
#   bash tools/wowlua/mcp-pkg.sh [SRC_DIR]     # default src/Facteur
#
# The MCP server drives "the package in its working directory", so the Hermes profile entry points its
# `cwd` at C:/Users/black/.local/facteur-tooling/wowlua-pkg/Facteur. That folder is a SNAPSHOT of the tree at
# the moment this ran (same staging as the gate: stage.sh, tests + profiles copied in): re-run it after src
# changes, or the agent is poking at an old build. It lives outside the profile's cache/scratch because that
# is pruned after 24 h, and a vanished cwd makes the server fail to start.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
PKG="${WOWLUA_MCP_PKG:-C:/Users/black/.local/facteur-tooling/wowlua-pkg}"
OUT="$(bash "$HERE/stage.sh" "${1:-$REPO/src/Facteur}" "$PKG")"
echo "wowlua mcp package: $OUT"
echo "wowlua binary:      $(bash "$HERE/ensure-wowlua.sh")"
git -C "$REPO" log --oneline -1 2>/dev/null | sed 's/^/snapshot of:        /'
