#!/bin/bash
# deploy.sh <from-version-suffix> [--src DIR] [--dst DIR] [--prune-list FILE]
#
# Copy src/Facteur over the game install and make the install a MIRROR of the
# tree, not a superset (QM-068):
#   1. back up every file the copy overwrites        -> <file>.bak-<suffix> in
#                                                       place, plus a copy in
#                                                       backups/installed-<suffix>/<rel>
#   2. copy the tree over the install
#   3. PRUNE every file the install has and the tree no longer has -- after
#      putting it in the same backups/installed-<suffix>/ folder, so one
#      release = one rollback folder
#   4. diff and REQUIRE exit 0; a leftover file is a failed deploy, not a note
#
# Why pruning matters: a stale .lua that a previous toc still listed (or that a
# later card re-adds under another name) is how "the old behaviour is still
# happening in game" ghosts appear. The install must be exactly the tree.
#
# Exclusions, the same both in prune and verify: *.bak*, backups/, scratch/.
# Refused, never followed: any path with a ".." component, any symlink or
# junction (mklink /J), anything whose real parent is outside the addon dir.
# WTF/ and SavedVariables/ are outside the addon dir and never touched: a --dst
# that names them is rejected outright.
#
# --src / --dst / --prune-list exist for the harness (tools/harness/prunecheck.sh)
# so the fixture proof never runs against the real install. --prune-list takes
# candidate relative paths from a file instead of scanning the install; every
# candidate still goes through the guards, so it can only narrow a prune.
set -u

SUFFIX="${1:-}"
if [ -z "$SUFFIX" ] || [ "${SUFFIX#-}" != "$SUFFIX" ]; then
    echo "usage: deploy.sh <from-version-suffix> [--src DIR] [--dst DIR] [--prune-list FILE]"
    echo "       e.g. deploy.sh 0.26.7      (backs up as <file>.bak-0.26.7)"
    exit 2
fi
shift

SRC="${FACTEUR_SRC:-/c/Users/black/wow-addons/quartermaster/src/Facteur}"
DST="${FACTEUR_DST:-/c/Program Files (x86)/Battle.net/World of Warcraft/_forever_/Interface/AddOns/Facteur}"
PRUNE_LIST=""
while [ $# -gt 0 ]; do
    case "$1" in
        --src)        SRC="${2:?--src needs a directory}";         shift 2 ;;
        --dst)        DST="${2:?--dst needs a directory}";         shift 2 ;;
        --prune-list) PRUNE_LIST="${2:?--prune-list needs a file}"; shift 2 ;;
        *) echo "FAIL unknown argument: $1"; exit 2 ;;
    esac
done
SRC="${SRC%/}"
DST="${DST%/}"

[ -d "$SRC" ] || { echo "FAIL no src at $SRC"; exit 2; }
[ -d "$DST" ] || { echo "FAIL no install at $DST"; exit 2; }
[ -f "$DST/Facteur.toc" ] || { echo "FAIL $DST is not a Facteur install (no Facteur.toc)"; exit 2; }
case "${SRC,,}|${DST,,}" in
    *wtf*|*savedvariables*)
        echo "FAIL refusing to deploy into WTF/SavedVariables: $SRC -> $DST"
        exit 2 ;;
esac
REAL_SRC="$(realpath -m -- "$SRC")"
REAL_DST="$(realpath -m -- "$DST")"
[ "$REAL_SRC" = "$REAL_DST" ] && { echo "FAIL src and dst are the same directory: $REAL_DST"; exit 2; }
case "$REAL_DST/" in "$REAL_SRC/"*) echo "FAIL dst is inside src: $REAL_DST"; exit 2 ;; esac
case "$REAL_SRC/" in "$REAL_DST/"*) echo "FAIL src is inside dst: $REAL_SRC"; exit 2 ;; esac

BACKUPS="$DST/backups"
BACKUP_DIR="$BACKUPS/installed-$SUFFIX"
{ [ -d "$BACKUP_DIR" ] || [ ! -e "$BACKUP_DIR" ]; } || { echo "FAIL backup path is a file: $BACKUP_DIR"; exit 2; }

# Excluded from both the prune and the verify: dated backups, the rollback
# folder tree, and scratch work.
excluded() {
    case "${1,,}" in
        *.bak*|backups|backups/*|scratch|scratch/*) return 0 ;;
    esac
    return 1
}

# A path component that is exactly ".." (a backslash is a separator on Windows).
has_dotdot() {
    local rest="${1//\\//}" part
    local IFS='/'
    for part in $rest; do
        [ "$part" = ".." ] && return 0
    done
    return 1
}

# Put the install's copy of <rel> into backups/installed-<suffix>/<rel>.
# A rerun finds the same bytes there and keeps them; different bytes are never
# clobbered.
backup_one() {
    local rel="$1" dest="$BACKUP_DIR/$1"
    if [ -e "$dest" ] || [ -L "$dest" ]; then
        cmp -s -- "$DST/$rel" "$dest" && return 0
        echo "FAIL backup already holds different bytes, refusing to clobber: backups/installed-$SUFFIX/$rel"
        return 3
    fi
    mkdir -p -- "$(dirname -- "$dest")" || return 4
    cp -p -- "$DST/$rel" "$dest" || return 4
    return 0
}

echo "== backups (suffix .bak-$SUFFIX, plus backups/installed-$SUFFIX/) =="
cd "$SRC" || exit 2
count=0
while IFS= read -r rel; do
    [ -f "$DST/$rel" ] || [ -L "$DST/$rel" ] || continue
    if [ -e "$DST/$rel.bak-$SUFFIX" ]; then
        # A second run with the same suffix is a rerun, not a collision.
        cmp -s -- "$DST/$rel" "$DST/$rel.bak-$SUFFIX" \
            || { echo "FAIL backup already exists, refusing to clobber: $rel.bak-$SUFFIX"; exit 3; }
    else
        cp -p -- "$DST/$rel" "$DST/$rel.bak-$SUFFIX" || { echo "FAIL backup $rel"; exit 4; }
    fi
    backup_one "$rel" || exit $?
    count=$((count + 1))
done < <(find . -type f | sed 's|^\./||' | sort)
echo "   $count file(s) backed up"

echo "== copy =="
cp -r "$SRC/." "$DST/" || { echo "FAIL copy"; exit 5; }
echo "   copied"

echo "== prune: files the install has and the tree no longer has =="
refused=0
pruned=0
while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    excluded "$rel" && continue
    # In the tree (as a file, a dir, or a link)? Then it is not a prune.
    [ -e "$SRC/$rel" ] && continue
    [ -L "$SRC/$rel" ] && continue

    if has_dotdot "$rel" || [ "${rel#/}" != "$rel" ]; then
        echo "REFUSED not pruning a path that escapes the addon dir: $rel"
        refused=1; continue
    fi
    if [ -L "$DST/$rel" ]; then
        echo "REFUSED not pruning a link: $rel -> $(readlink -- "$DST/$rel" 2>/dev/null)"
        refused=1; continue
    fi
    parent="$(realpath -m -- "$(dirname -- "$DST/$rel")")"
    case "$parent/" in
        "$REAL_DST/"*) : ;;
        *) echo "REFUSED not pruning outside the addon dir: $rel (parent $parent)"
           refused=1; continue ;;
    esac

    backup_one "$rel" || { echo "FAIL could not back up the file it must prune: $rel"; exit 4; }
    rm -f -- "$DST/$rel" || { echo "FAIL prune $rel"; exit 5; }
    echo "pruned $rel -> backups/installed-$SUFFIX/$rel"
    pruned=$((pruned + 1))
done < <(
    if [ -n "$PRUNE_LIST" ]; then
        sed 's/\r$//' "$PRUNE_LIST"
    else
        cd "$DST" && find . -mindepth 1 \( -type f -o -type l \) | sed 's|^\./||' | sort
    fi
)

# A folder the tree dropped is a leftover too: prune it once it is empty, or the
# diff reports "Only in <dst>: Foo" and turns a correct release red.
while IFS= read -r drel; do
    [ -n "$drel" ] || continue
    excluded "$drel" && continue
    [ -d "$SRC/$drel" ] && continue
    if has_dotdot "$drel" || [ "${drel#/}" != "$drel" ]; then
        echo "REFUSED not pruning a path that escapes the addon dir: $drel"
        refused=1; continue
    fi
    [ -L "$DST/$drel" ] && continue           # links were refused above
    rmdir -- "$DST/$drel" 2>/dev/null || continue   # still holds files: leave it
    echo "pruned dir $drel"
    pruned=$((pruned + 1))
done < <(cd "$DST" && find . -mindepth 1 -type d | sed 's|^\./||' | sort -r)

[ "$pruned" = 0 ] && echo "   nothing to prune"

echo "== verify: tree vs install (backups/scratch/*.bak* excluded) =="
diff -rq -x '*.bak*' -x backups -x scratch -- "$SRC" "$DST"
d=$?
echo "   diff exit=$d"

if [ "$refused" != 0 ]; then
    echo "FAIL refused to prune at least one leftover -- the install is not a mirror; see REFUSED above"
    exit 7
fi
if [ "$d" != 0 ]; then
    echo "FAIL the install does not mirror the tree (diff exit=$d)"
    exit 6
fi

echo "== installed version =="
grep -E '^## Version' "$DST/Facteur.toc"
grep -n 'ns.version =' "$DST/Core/Core.lua"
exit 0
