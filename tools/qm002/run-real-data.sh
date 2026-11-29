#!/usr/bin/env bash
# run-real-data.sh -- QM-002: the whole real-data check on one or more CraftersJournal.lua files.
#   NODE_PATH=<dir with node_modules (fengari)> tools/qm002/run-real-data.sh <save.lua> [<save2.lua> ...]
# Run it on the live save AND on its .bak: the game flips the field order (packed,time,v <-> v,time,packed)
# between writes and the tools must not care. Exit 0 only if every step passes on every file.
set -u
cd "$(dirname "$0")/../.."                       # repo root
GAME="${QM_GAME_DIR:-C:/Program Files (x86)/Battle.net/World of Warcraft/_forever_}"
ITEMS=(2589:20 2318:20 2459:20 279981:20 279978:20 8212:1:15 250615:1:15 3464:1:15)   # id:count[:classID]
rc=0
node tools/qm002/cj-save.test.js "$@" | grep -v '^PASS  order ' || true
[ "${PIPESTATUS[0]}" -eq 0 ] || rc=1
for f in "$@"; do
  echo; echo "######## cj-verdicts.js on $f"
  node tools/qm002/cj-verdicts.js src/Quartermaster "$f" "$GAME/Interface/AddOns" "${ITEMS[@]}"
  r=$?; echo "exit=$r"; [ $r -eq 0 ] || rc=1
done
echo; echo "######## pricing fixture regenerated from each file must equal the committed tools/qm002/pricing.lua"
for f in "$@"; do
  if node tools/qm002/make-pricing-fixture.js "$f" | cmp -s - tools/qm002/pricing.lua; then echo "identical: $f"; else echo "DIFFERENT: $f"; rc=1; fi
done
echo; echo "overall exit=$rc"
exit $rc
