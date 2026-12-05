#!/bin/bash
# ensure-wowlua.sh -- fetch the PINNED wowlua release, verify its sha256, unpack it.
#
#   bash tools/wowlua/ensure-wowlua.sh        # prints the path of wowlua.exe on stdout
#
# Why pinned: wowlua is 0.x and its emulator changes under you (a screenshot golden or a
# matcher can move between releases). The version and the digest below are the contract;
# bump both on purpose, re-bless the goldens in the same commit.
#
# Why NOT the vendor's `irm ... | iex` installer: it writes into ~/.wowlua/bin and edits
# nothing we can review. This script downloads one zip, compares one digest, unzips into
# one folder under hermes/tools (where node already lives). Nothing is put on PATH and
# nothing under the game install is touched.
set -eu
VER="0.13.17"
SHA="9f71febf69606decc158689be5d01a7b17befacb4edb1990c5529997646d772c"
ZIP="wowlua-v${VER}-x86_64-pc-windows-msvc.zip"
URL="https://github.com/DomenikIrrgang/wowlua/releases/download/v${VER}/${ZIP}"
DEST="${WOWLUA_DIR:-/c/Users/black/AppData/Local/hermes/tools/wowlua-${VER}-win32-x64}"
EXE="$DEST/wowlua.exe"

if [ -x "$EXE" ] && "$EXE" --version 2>/dev/null | grep -q "wowlua ${VER}"; then
  echo "$EXE"; exit 0
fi

# download into its own new, empty directory (untrusted archive rule)
WORK="$(mktemp -d "${TMPDIR:-/tmp}/wowlua-dl.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
# native curl cannot write to an MSYS "/tmp/..." path: hand it a Windows path
curl -sSL -o "$(cygpath -m "$WORK")/$ZIP" "$URL"
GOT="$(sha256sum "$WORK/$ZIP" | cut -d' ' -f1)"
if [ "$GOT" != "$SHA" ]; then
  echo "ensure-wowlua: sha256 MISMATCH for $ZIP" >&2
  echo "  want $SHA" >&2
  echo "  got  $GOT" >&2
  exit 3
fi
mkdir -p "$DEST"
# native python wants a Windows path; -I so nothing in cwd can shadow the stdlib
WZ="$(cygpath -m "$WORK/$ZIP")"; WD="$(cygpath -m "$WORK")/x"
python3 -I -c "import zipfile,sys; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" "$WZ" "$WD"
cp "$WORK/x/wowlua-v${VER}-x86_64-pc-windows-msvc/wowlua.exe" "$EXE"
cp "$WORK/x/wowlua-v${VER}-x86_64-pc-windows-msvc/LICENSE" "$DEST/LICENSE"
"$EXE" --version | grep -q "wowlua ${VER}" || { echo "ensure-wowlua: installed binary does not report ${VER}" >&2; exit 4; }
echo "$EXE"
