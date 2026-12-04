#!/bin/bash
# claude-card.sh -- run ONE parked card through Claude Code (sonnet-5.5), then
# hand the tree back to the PM. Read/Write/Edit only: no shell, no commit, no
# tag, no deploy, no version bump. The PM gates the result exactly like any
# other worker's.
#
# Why this exists: the dispatcher can only spawn profile-model workers, so a
# card that the human routed to Claude has to be parked (`hermes kanban
# schedule`) and started by hand. One card, one session, one tree.
#
# Usage:
#   bash tools/harness/claude-card.sh <card-id> <body-file> [out-json] [max-turns]
#
# Preconditions it enforces:
#   - the body file exists and is a real card (>= 2000 chars)
#   - the working tree is clean apart from scratch/ and notes/thinking/ (a
#     second writer in the same files is how two cards corrupt each other)
# Postconditions it reports:
#   - subtype / is_error / num_turns / cost, the git diffstat, and the files
#     the session touched
set -u

CLAUDE="/c/Users/black/.local/claude-code/claude"
REPO="C:/Users/black/wow-addons/quartermaster"
REPO_U="/c/Users/black/wow-addons/quartermaster"

CARD="${1:-}"; BODY="${2:-}"; OUT="${3:-}"; BUDGET="${4:-3}"
if [ -z "$CARD" ] || [ -z "$BODY" ]; then
    echo "usage: claude-card.sh <card-id> <body-file> [out-json] [max-budget-usd]" >&2
    exit 2
fi
[ -f "$BODY" ] || { echo "no such card body: $BODY" >&2; exit 2; }
chars=$(wc -c < "$BODY" | tr -d ' ')
[ "$chars" -ge 2000 ] || { echo "card body is only $chars chars -- refusing to spend a session on it" >&2; exit 2; }
[ -x "$CLAUDE" ] || { echo "claude CLI missing at $CLAUDE (see quartermaster-addon-dev: install notes)" >&2; exit 2; }
[ -n "$OUT" ] || OUT="$REPO_U/scratch/claude-$CARD.json"

cd "$REPO_U" || exit 2

# --- one writer per tree ------------------------------------------------------
dirty=$(git status --porcelain | grep -v -E '^\?\? (scratch/|notes/thinking/)' || true)
if [ -n "$dirty" ]; then
    echo "REFUSING: the tree is not quiet -- another writer is in these files:" >&2
    echo "$dirty" >&2
    exit 3
fi
running=$(hermes kanban --board quartermaster list --status running 2>/dev/null | grep -c "t_[0-9a-f]\+" || true)
[ "${running:-0}" -gt 0 ] && echo "NOTE: $running card(s) still running -- confirm none of them own this card's files before continuing" >&2

SYSTEM="You are a worker on one card of the Facteur WoW addon. Repo: $REPO (Lua 5.1
client, interface 16001). Read PM.md, this card's body and the files it names
before editing. You may Read, Glob, Grep, Write and Edit files. You cannot and
must not run shell commands: no git, no deploy, no tests. The PM runs the gate.
Write your decision ledger to notes/thinking/<card>.md, one line per decision.
Touch only the files the card lists. When you are done, print a short report:
every file changed with its line ranges, the acceptance numbers you can reason
about from the code, and anything the PM must verify itself."

echo "== card $CARD ($chars chars) -> sonnet-5.5, max \$$BUDGET"
start=$(date +%s)
"$CLAUDE" -p "$(cat "$BODY")" \
    --model claude-sonnet-5-5 \
    --effort high \
    --max-budget-usd "$BUDGET" \
    --allowedTools "Read,Write,Edit,Glob,Grep" \
    --append-system-prompt "$SYSTEM" \
    --output-format json > "$OUT" 2> "$OUT.err"
rc=$?
elapsed=$(( $(date +%s) - start ))

echo "== exit $rc after ${elapsed}s; json at $OUT"
python3 - "$OUT" <<'PY' 2>/dev/null || tail -5 "$OUT.err"
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
models = list((d.get("modelUsage") or {}).keys())
print(f"   subtype={d.get('subtype')} is_error={d.get('is_error')} turns={d.get('num_turns')} "
      f"cost=${d.get('total_cost_usd', 0):.4f} dur={d.get('duration_ms', 0)/1000:.0f}s")
print("   model:", ", ".join(models) or "(not reported)")
r = (d.get("result") or "")
print("   result:", r[:600].replace("\n", "\n   "))
# The CLI's default is claude-opus-5-5, so an omitted/mis-typed --model bills the expensive
# route silently. Never trust the flag: read back the model the session actually used.
if models and not any(m.startswith("claude-sonnet") for m in models):
    print("!! WRONG MODEL: this session did not run on sonnet --", ", ".join(models), file=sys.stderr)
    sys.exit(9)
PY
PYRC=$?
if [ "$PYRC" -eq 9 ]; then
    echo "!! the session ran on the WRONG MODEL -- its edits are still on disk, review them before trusting" >&2
    exit 9
fi

echo "== what changed"
git status --porcelain | sed 's/^/   /'
git diff --stat | sed 's/^/   /'

# A session that dies mid-write is worse than no session: make it loud.
if [ "$rc" -ne 0 ]; then
    echo "!! the session did not exit cleanly -- review every changed file before trusting the tree" >&2
    exit "$rc"
fi
