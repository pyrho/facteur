#!/bin/bash
# card-branch.sh -- give one card its own worktree and branch, so N cards can
# write at once without touching main or each other.
#
#   bash tools/harness/card-branch.sh <task-id> [--base main] [--dir DIR]
#
# Prints two lines a card body and a worker can paste:
#   WORKTREE=<path>
#   BRANCH=wt/<task-id>
#
# Rules this encodes (the reason parallel cards used to break):
#   * one branch per card, always `wt/<task-id>`; never a shared branch
#   * the worktree lives OUTSIDE the repo (default C:/Users/black/wow-addons/qm-worktrees)
#     so `git status` in the main tree can never see a sibling's work
#   * a card may only start when its files are not declared by another live card --
#     that is a PM check, not this script's, but this script refuses a branch that
#     already exists with unmerged commits, which is the same collision seen late
set -u

TASK="${1:-}"
BASE="main"
DIR=""
if [ -z "$TASK" ]; then
    sed -n '2,20p' "$0"; exit 2
fi
shift
while [ $# -gt 0 ]; do
    case "$1" in
        --base) BASE="${2:?--base needs a branch}"; shift 2 ;;
        --dir)  DIR="${2:?--dir needs a path}"; shift 2 ;;
        *) echo "FAIL unknown argument: $1" >&2; exit 2 ;;
    esac
done

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
cd "$REPO" || exit 2

# Worktree root: OUTSIDE the tracked tree. Linux gateway uses the gitignored
# .worktrees/ inside the clone; git-bash keeps the historical Windows dir.
if [ -z "$DIR" ]; then
    if [ "$(uname -s)" = "Linux" ]; then DIR="$REPO/.worktrees"; else DIR="C:/Users/black/wow-addons/qm-worktrees"; fi
fi

BRANCH="wt/$TASK"
WT="$DIR/$TASK"

git rev-parse --verify --quiet "refs/heads/$BASE" >/dev/null || { echo "FAIL no base branch: $BASE" >&2; exit 2; }

if git worktree list --porcelain | grep -qx "branch refs/heads/$BRANCH"; then
    EXISTING="$(git worktree list --porcelain | awk -v b="branch refs/heads/$BRANCH" '
        /^worktree /{w=$2} $0==b{print w}')"
    echo "WORKTREE=$EXISTING"
    echo "BRANCH=$BRANCH"
    echo "== reused an existing worktree (branch already checked out)" >&2
    exit 0
fi

if git rev-parse --verify --quiet "refs/heads/$BRANCH" >/dev/null; then
    AHEAD="$(git rev-list --count "$BASE..$BRANCH")"
    if [ "${AHEAD:-0}" -gt 0 ]; then
        echo "REFUSING: $BRANCH already has $AHEAD commit(s) not in $BASE --" >&2
        echo "either merge it (tools/harness/merge-gate.sh $BRANCH) or delete it:" >&2
        echo "  git branch -D $BRANCH" >&2
        exit 3
    fi
    git branch -f "$BRANCH" "$BASE" >/dev/null || exit 3
else
    git branch "$BRANCH" "$BASE" >/dev/null || exit 3
fi

mkdir -p "$DIR" || exit 3
git worktree add --quiet "$WT" "$BRANCH" || exit 3

echo "WORKTREE=$WT"
echo "BRANCH=$BRANCH"
echo "== $BRANCH off $BASE" >&2
echo "== a worker edits $WT; its gate runs there, with that worktree's own tools/harness" >&2
