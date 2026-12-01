#!/bin/bash
# prunecheck.sh -- QM-068: prove deploy.sh PRUNES what the tree dropped, after
# backing it up, and that the prune cannot be pushed outside the addon dir.
#
# The deploy gate this covers: deploy.sh used to copy but never remove, so a file
# deleted from src/Facteur stayed in the game install forever (0.27.0 shipped with
# Logic/Transfers.lua still installed, and its own diff reported exit=1 on a
# correct release). The install must be a MIRROR of the tree, not a superset.
#
# Every fixture is a throwaway directory under scratch/qm068/: the real install
# is never read, written or diffed by this script.
#
# Usage:  bash tools/harness/prunecheck.sh [--deploy PATH] [--no-mutants] [--quiet]
#   --deploy PATH  check that script instead of tools/harness/deploy.sh
#   --no-mutants   skip the mutation pass (the recursive invocation does this)
#   --quiet        count PASS without printing it
# Exit:   0 = every check passed and every named mutant was caught.
#
# Mutants that MUST be caught (a surviving mutant means the check is vacuous):
#   a  prune without backing up        -> [1c]/[1d] find no copy in backups/
#   b  prune follows ".."/escapes      -> [4f]..[4j] the outside file is gone
#   c  verify tolerates a leftover     -> [6b] the deploy exits 0 with diff=1
#   d  the backup dir outside backups/ -> [1c]/[3b] the rollback copy is elsewhere
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
SRC="$REPO/src/Facteur"
W_SRC="$(cygpath -m "$SRC")"
SUFFIX=0.27.0

DEPLOY="$HERE/deploy.sh"
RUN_MUTANTS=1
QUIET=0
while [ $# -gt 0 ]; do
    case "$1" in
        --deploy)     DEPLOY="${2:?--deploy needs a path}"; shift 2 ;;
        --no-mutants) RUN_MUTANTS=0; shift ;;
        --quiet)      QUIET=1; shift ;;
        *) echo "FAIL unknown argument: $1"; exit 2 ;;
    esac
done

[ -f "$DEPLOY" ] || { echo "FAIL no deploy script at $DEPLOY"; exit 2; }
[ -d "$SRC" ] || { echo "FAIL no tree at $SRC"; exit 2; }

# One scratch dir per run: a rerun of the same script starts clean, and a
# recursive (mutant) run never wipes the top-level run's mutants.
TAG="$(basename "$DEPLOY" .sh)"
FIX="$REPO/scratch/qm068/$TAG-$$"
case "$FIX" in
    "$REPO/scratch/qm068/"*) : ;;
    *) echo "FAIL refusing to clear a scratch dir outside scratch/qm068: $FIX"; exit 2 ;;
esac
python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "$(cygpath -m "$FIX")"
mkdir -p "$FIX" || exit 2

pass=0
fail=0
P() { pass=$((pass + 1)); [ "$QUIET" = 1 ] || printf 'PASS  %s\n' "$*"; }
F() { fail=$((fail + 1)); printf 'FAIL  %s\n' "$*"; }
ck() { local label="$1"; shift; if "$@"; then P "$label"; else F "$label"; fi; }
has()   { grep -qF -- "$2" "$1"; }
hasre() { grep -qE -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }
hasntre() { ! grep -qE -- "$2" "$1"; }

# mkfx <name> -> prints the fixture's install dir (Windows path). A fixture is a
# copy of the tree: exactly what a release looks like just before a deploy.
mkfx() {
    local d="$FIX/$1"
    mkdir -p "$d/inst" || return 1
    cp -r "$SRC/." "$d/inst/" || return 1
    cygpath -m "$d/inst"
}
# run_deploy <install-dir> [extra deploy args...] -> prints deploy output
run_deploy() {
    local inst="$1"; shift
    bash "$DEPLOY" "$SUFFIX" --src "$W_SRC" --dst "$inst" "$@" 2>&1
}
log() { printf '%s\n' "$2" > "$1"; }
win() { cygpath -m "$1"; }

# ---------------------------------------------------------------- [1] the prune
INST_GHOST="$(mkfx ghost)" || { echo "FAIL could not build the fixture"; exit 2; }
printf 'return {} -- ghost\n' > "$INST_GHOST/Logic/Ghost.lua"
printf 'ghosttex' > "$INST_GHOST/Media/ghost.tga"
printf 'return {} -- ghost\n' > "$FIX/ghost.logic.want"
printf 'ghosttex' > "$FIX/ghost.media.want"
diff -rq -x '*.bak*' -x backups -x scratch -- "$W_SRC" "$INST_GHOST" >/dev/null 2>&1
before=$?
ck "[1] fixture starts as a superset of the tree (diff exit=1)" test "$before" = 1

out="$(run_deploy "$INST_GHOST")"; rc=$?
log "$FIX/log1.txt" "$out"
B="$(win "$INST_GHOST")/backups/installed-$SUFFIX"
ck "[1a] Logic/Ghost.lua is pruned from the install" test ! -e "$INST_GHOST/Logic/Ghost.lua"
ck "[1b] Media/ghost.tga is pruned from the install" test ! -e "$INST_GHOST/Media/ghost.tga"
ck "[1c] the pruned Logic/Ghost.lua is in backups/installed-$SUFFIX, same bytes" \
   cmp -s "$B/Logic/Ghost.lua" "$FIX/ghost.logic.want"
ck "[1d] the pruned Media/ghost.tga is in backups/installed-$SUFFIX, same bytes" \
   cmp -s "$B/Media/ghost.tga" "$FIX/ghost.media.want"
ck "[1e] one report line per pruned file, naming its backup copy" \
   hasre "$FIX/log1.txt" "^pruned Logic/Ghost[.]lua -> backups/installed-0[.]27[.]0/Logic/Ghost[.]lua$"
ck "[1f] the verify diff goes 1 -> 0" has "$FIX/log1.txt" "diff exit=0"
ck "[1g] the deploy exits 0 on a release that only deletes files" test "$rc" = 0
diff -rq -x '*.bak*' -x backups -x scratch -- "$W_SRC" "$INST_GHOST" >/dev/null 2>&1
ck "[1h] the install mirrors the tree afterwards (diff exit=0)" test "$?" = 0

# ------------------------------------------------- [2] a release with no deletions
INST_CLEAN="$(mkfx clean)" || exit 2
out="$(run_deploy "$INST_CLEAN")"; rc=$?
log "$FIX/log2.txt" "$out"
ck "[2a] no deletions: nothing is reported as pruned" hasnt "$FIX/log2.txt" "pruned "
ck "[2b] and the run says so" has "$FIX/log2.txt" "nothing to prune"
ck "[2c] no deletions: exit 0" test "$rc" = 0

# ------------------------------- [3] dated backups and backups/ are not leftovers
INST_BAK="$(mkfx keepbak)" || exit 2
printf 'OLD26' > "$INST_BAK/Core/Core.lua.bak-0.26.3"
mkdir -p "$INST_BAK/backups/installed-0.26.3/Logic"
printf 'OLDDIR' > "$INST_BAK/backups/installed-0.26.3/Logic/Old.lua"
printf 'return {} -- ghost\n' > "$INST_BAK/Logic/Ghost.lua"
out="$(run_deploy "$INST_BAK")"; rc=$?
log "$FIX/log3.txt" "$out"
ck "[3a] Core/Core.lua.bak-0.26.3 survives untouched" \
   test "$(cat "$INST_BAK/Core/Core.lua.bak-0.26.3")" = "OLD26"
ck "[3b] backups/installed-0.26.3/Logic/Old.lua survives untouched" \
   test "$(cat "$INST_BAK/backups/installed-0.26.3/Logic/Old.lua")" = "OLDDIR"
ck "[3c] no prune line names a .bak file or an older backups/ folder as its source" \
   hasntre "$FIX/log3.txt" '^pruned ([^ ]*[.]bak|backups/|.*/backups/)'
ck "[3d] the real leftover next to them is still pruned" has "$FIX/log3.txt" "pruned Logic/Ghost.lua"
ck "[3e] exit 0: the diff ignores both" test "$rc" = 0

# -------------------------------------- [4] links and ".." are refused, not followed
INST_LINK="$(mkfx link)" || exit 2
mkdir -p "$FIX/link/outside"
printf 'KEEP' > "$FIX/link/outside/keep.lua"
MSYS_NO_PATHCONV=1 cmd.exe /c "mklink /J $(cygpath -w "$INST_LINK/Logic/Esc") $(cygpath -w "$FIX/link/outside")" >/dev/null 2>&1
ck "[4a] the fixture link exists (junction: ln -s copies on this host)" test -L "$INST_LINK/Logic/Esc"
out="$(run_deploy "$INST_LINK")"; rc=$?
log "$FIX/log4.txt" "$out"
ck "[4b] a link inside the install is refused, not pruned" \
   has "$FIX/log4.txt" "REFUSED not pruning a link: Logic/Esc"
ck "[4c] the file the link points at is untouched" \
   test "$(cat "$FIX/link/outside/keep.lua")" = "KEEP"
ck "[4d] nothing was read through the link into the backup dir" \
   test ! -e "$INST_LINK/backups/installed-$SUFFIX/Logic/Esc"
ck "[4e] a refused prune fails the deploy instead of reporting success" test "$rc" != 0

INST_DOTDOT="$(mkfx dotdot)" || exit 2
mkdir -p "$FIX/dotdot/outside"
printf 'SECRET' > "$FIX/dotdot/outside/secret.lua"
printf '../../outside/secret.lua\n' > "$FIX/dotdot/list.txt"
out="$(run_deploy "$INST_DOTDOT" --prune-list "$(win "$FIX/dotdot/list.txt")")"; rc=$?
log "$FIX/log4b.txt" "$out"
ck "[4f] a '..' candidate is refused" \
   has "$FIX/log4b.txt" "REFUSED not pruning a path that escapes the addon dir: ../../outside/secret.lua"
ck "[4g] the file outside the addon dir still exists" \
   test "$(cat "$FIX/dotdot/outside/secret.lua")" = "SECRET"
ck "[4h] nothing was copied out of the addon dir" \
   bash -c 'test -z "$(find "$1" -name secret.lua -print -quit)"' _ "$INST_DOTDOT"
ck "[4i] a refused '..' prune exits nonzero" test "$rc" != 0

printf 'Logic/../Logic/Ghost.lua\n' > "$FIX/dotdot/list2.txt"
printf 'return {} -- ghost\n' > "$INST_DOTDOT/Logic/Ghost.lua"
out="$(run_deploy "$INST_DOTDOT" --prune-list "$(win "$FIX/dotdot/list2.txt")")"; rc=$?
log "$FIX/log4c.txt" "$out"
ck "[4j] a '..' that resolves back inside is still refused" \
   has "$FIX/log4c.txt" "REFUSED not pruning a path that escapes the addon dir: Logic/../Logic/Ghost.lua"
ck "[4k] and the file it named is still on disk" test -f "$INST_DOTDOT/Logic/Ghost.lua"

mkdir -p "$FIX/wtf/WTF/Facteur"
cp "$SRC/Facteur.toc" "$FIX/wtf/WTF/Facteur/"
out="$(bash "$DEPLOY" "$SUFFIX" --src "$W_SRC" --dst "$(win "$FIX/wtf/WTF/Facteur")" 2>&1)"; rc=$?
log "$FIX/log4d.txt" "$out"
ck "[4l] a --dst naming WTF is refused outright" test "$rc" = 2
ck "[4m] and says why" has "$FIX/log4d.txt" "refusing to deploy into WTF/SavedVariables"

# ---------------------------------------------------- [5] run it twice
out="$(run_deploy "$INST_GHOST")"; rc=$?
log "$FIX/log5.txt" "$out"
ck "[5a] the second run finds nothing to prune" hasnt "$FIX/log5.txt" "pruned "
ck "[5b] the second run exits 0" test "$rc" = 0
ck "[5c] and still verifies" has "$FIX/log5.txt" "diff exit=0"

# ------------------------------------ [6] the verify is a gate, not a print
# A leftover this run was told not to prune (empty --prune-list): the diff must
# still be nonzero and the deploy must still fail. This is the check that a
# "diff exit forced to 0" mutant cannot survive.
INST_GATE="$(mkfx gate)" || exit 2
printf 'return {} -- ghost\n' > "$INST_GATE/Logic/Ghost.lua"
: > "$FIX/gate/list.txt"
out="$(run_deploy "$INST_GATE" --prune-list "$(win "$FIX/gate/list.txt")")"; rc=$?
log "$FIX/log6.txt" "$out"
ck "[6a] a leftover still in the install reads diff exit=1" has "$FIX/log6.txt" "diff exit=1"
ck "[6b] and the deploy fails" test "$rc" != 0
ck "[6c] naming the mirror failure" has "$FIX/log6.txt" "FAIL the install does not mirror the tree"

# ------------------------------------------------------------------ mutants
caught=0; survived=0; invalid=0; mutof=0
if [ "$RUN_MUTANTS" = 1 ]; then
    python3 - "$(cygpath -m "$DEPLOY")" "$(cygpath -m "$FIX")" <<'PY'
import os, sys
src, fix = sys.argv[1], sys.argv[2]
base = open(src, encoding="utf-8").read()

GUARD_DOTDOT = ('    if has_dotdot "$rel" || [ "${rel#/}" != "$rel" ]; then\n'
                '        echo "REFUSED not pruning a path that escapes the addon dir: $rel"\n'
                '        refused=1; continue\n'
                '    fi\n')
GUARD_CONTAIN = ('    parent="$(realpath -m -- "$(dirname -- "$DST/$rel")")"\n'
                 '    case "$parent/" in\n'
                 '        "$REAL_DST/"*) : ;;\n'
                 '        *) echo "REFUSED not pruning outside the addon dir: $rel (parent $parent)"\n'
                 '           refused=1; continue ;;\n'
                 '    esac\n')
GATE = ('if [ "$d" != 0 ]; then\n'
        '    echo "FAIL the install does not mirror the tree (diff exit=$d)"\n'
        '    exit 6\n'
        'fi\n')
BACKUP_CALL = ('    backup_one "$rel" || { echo "FAIL could not back up the file it must prune: $rel"; exit 4; }\n')

MUTANTS = [
    # (a) prune without backing up
    ("a-prune-without-backup", [(BACKUP_CALL, '')]),
    # (b) prune follows ".." / escapes the addon dir: both escape guards gone
    ("b-prune-follows-dotdot", [(GUARD_DOTDOT, ''), (GUARD_CONTAIN, '')]),
    # (c) verify tolerates a leftover (diff exit forced to 0)
    ("c-verify-forced-to-zero", [(GATE, '')]),
    # (d) the rollback copy written outside backups/
    ("d-backup-dir-outside-backups", [('BACKUP_DIR="$BACKUPS/installed-$SUFFIX"',
                                       'BACKUP_DIR="$DST/rollback-$SUFFIX"')]),
]

for tag, edits in MUTANTS:
    text = base
    ok = True
    for old, new in edits:
        if text.count(old) != 1:
            print("APPLY FAILED %s (pattern occurs %d times)" % (tag, text.count(old)))
            ok = False
            break
        text = text.replace(old, new, 1)
    if not ok:
        continue
    path = os.path.join(fix, "mut-" + tag + ".sh")
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text)
    print("APPLIED %s" % tag)
PY
    mutof=$(ls "$FIX"/mut-*.sh 2>/dev/null | wc -l)
    mutof=$((mutof + 0))
    if [ "$mutof" != 4 ]; then
        invalid=$((invalid + 1))
        printf 'INVALID  %-34s only %s of the 4 mutants applied -- a pattern in deploy.sh moved\n' "apply" "$mutof"
    fi
    # The four mutant runs are independent: run them together, then read the
    # verdicts in order so the output stays readable.
    mtags=(); mouts=()
    for m in "$FIX"/mut-*.sh; do
        [ -e "$m" ] || continue
        tag="$(basename "$m" .sh)"; tag="${tag#mut-}"
        mout_file="$FIX/mutout-$((${#mtags[@]} + 1)).txt"
        mtags+=("$tag")
        mouts+=("$mout_file")
        bash "$0" --deploy "$m" --no-mutants --quiet > "$mout_file" 2>&1 &
    done
    wait
    for idx in "${!mtags[@]}"; do
        tag="${mtags[$idx]}"
        mout_file="${mouts[$idx]}"
        summary="$(sed -n 's/^SUMMARY ok=\([0-9]*\) fail=\([0-9]*\)$/\1 \2/p' "$mout_file")"
        if [ -z "$summary" ]; then
            invalid=$((invalid + 1))
            printf 'INVALID  %-34s the check run produced no verdict\n' "$tag"
            tail -3 "$mout_file" | sed 's/^/         /'
            continue
        fi
        mpass="${summary%% *}"; mfail="${summary##* }"
        if [ "$mfail" = 0 ]; then
            survived=$((survived + 1))
            printf 'SURVIVED %-34s %s PASS / 0 FAIL\n' "$tag" "$mpass"
        else
            caught=$((caught + 1))
            printf 'CAUGHT   %-34s %s PASS / %s FAIL\n' "$tag" "$mpass" "$mfail"
            grep '^FAIL' "$mout_file" | head -3 | sed 's/^/         /'
        fi
    done
fi

printf 'SUMMARY ok=%s fail=%s\n' "$pass" "$fail"
if [ "$RUN_MUTANTS" = 1 ]; then
    printf 'MUTANTS caught=%s survived=%s invalid=%s of %s\n' "$caught" "$survived" "$invalid" "${mutof:-4}"
    if [ "$fail" != 0 ] || [ "$survived" != 0 ] || [ "$invalid" != 0 ] || [ "$caught" = 0 ]; then
        echo "FAIL  prunecheck: fixtures kept at $FIX"
        exit 1
    fi
    [ "$caught" = "$mutof" ] || { echo "FAIL  prunecheck: only $caught of $mutof mutants applied and caught"; exit 1; }
else
    [ "$fail" = 0 ] || exit 1
fi
python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "$(cygpath -m "$FIX")"
exit 0
