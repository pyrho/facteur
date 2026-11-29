#!/bin/bash
# pricing.sh -- the QM-002 pricing fixture suite against the repo src (counts PASS/FAIL; run.js exits 0 on FAIL).
export PATH="/c/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64:$PATH"
export NODE_PATH="C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"
cd "$(dirname "$0")" || exit 2
REPO="${1:-C:/Users/black/wow-addons/quartermaster/src/Quartermaster}"
node run.js "$REPO" harness.lua ../qm002/pricing.lua > "${TMPDIR:-/tmp}/qm-pricing.out" 2>&1
echo "pricing.lua :: PASS=$(grep -c '^PASS' "${TMPDIR:-/tmp}/qm-pricing.out") FAIL=$(grep -c '^FAIL' "${TMPDIR:-/tmp}/qm-pricing.out")"
