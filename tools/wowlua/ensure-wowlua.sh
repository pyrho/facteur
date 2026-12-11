#!/bin/bash
# ensure-wowlua.sh -- fetch the PINNED wowlua release for THIS host OS, verify its sha256, unpack it.
#
#   bash tools/wowlua/ensure-wowlua.sh      # prints (stdout) the path to EXECUTE; chatter is stderr
#
#   Windows  ->  <dest>/wowlua.exe                      ... unchanged behaviour and paths
#   Linux    ->  <dest>/wowlua-v0.13.17-.../wowlua      when the host glibc is new enough
#                <dest>/wowlua-run                     otherwise: a 3-line exec wrapper that
#                                                      side-loads a newer glibc (see below)
#
# Both OSes pin the SAME release (0.13.17) and their own published sha256; the version and the
# digest are the contract (a 0.x emulator can move a golden or a matcher between releases).
# Bump both on purpose, re-bless the goldens in the same commit.
#
# Why NOT the vendor's `irm ... | iex` installer: it writes into ~/.wowlua/bin and edits nothing
# we can review. This script downloads one archive, compares one digest, unpacks into one folder
# under ~/.local/facteur-tooling (Linux) or hermes/tools (Windows). Nothing goes on PATH and
# nothing under the game install is touched.
#
# Linux host requirements (both belong to the host, not to the repo):
#   * glibc >= 2.43   -- the 0.13.17 Linux build is linked against it; Debian 13 ships 2.41.
#                        Fixed WITHOUT touching the system libc: the pinned libc6 .deb is unpacked
#                        into ~/.local/facteur-tooling/glibc-2.44 and its dynamic loader is
#                        side-loaded by the generated `wowlua-run` wrapper. Automatic.
#   * an AVX2 CPU     -- a VM presented as a generic QEMU CPU (avx but no avx2) SIGILLs the
#                        prebuilt binary (exit 132, nothing printed) before it discovers a test.
#                        Present the host CPU model to the VM. Check: grep -o avx2 /proc/cpuinfo
set -eu
VER="0.13.17"
SHA_WINDOWS="9f71febf69606decc158689be5d01a7b17befacb4edb1990c5529997646d772c"
SHA_LINUX="c34f26dc5d57e63ba09139977701aac9d247130981cbdad2dc303127d849d831"
# Debian sid libc6, used only as a side-loadable loader for the Linux binary. Pinned by digest:
# if Debian prunes this exact build, drop the .deb at $GLIBC_ROOT/libc6-<ver>_amd64.deb and this
# script unpacks it from there instead of downloading.
GLIBC_VERSION="2.44-4"
GLIBC_SHA="684563ace965b70f31d97b82be37fcedf396deedd64f5de240e0435d9e071fe2"
GLIBC_URL="http://deb.debian.org/debian/pool/main/g/glibc/libc6_${GLIBC_VERSION}_amd64.deb"

case "$(uname -s 2>/dev/null || echo unknown)" in
  MINGW*|MSYS*|CYGWIN*) HOST_OS="windows" ;;
  Linux)                HOST_OS="linux" ;;
  *) echo "ensure-wowlua: unsupported host OS '$(uname -s)' -- Windows and Linux only" >&2; exit 2 ;;
esac

# ---------------------------------------------------------------------------------------------
# Windows -- the original script, unchanged: MSVC zip, cygpath paths, native python unzip.
# ---------------------------------------------------------------------------------------------
if [ "$HOST_OS" = "windows" ]; then
  SHA="$SHA_WINDOWS"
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
  exit 0
fi

# ---------------------------------------------------------------------------------------------
# Linux -- GNU tarball under ~/.local/facteur-tooling; loader wrapper when the host glibc is old.
# An already-unpacked binary is reused (delete $DEST to force a fresh, digest-checked fetch).
# ---------------------------------------------------------------------------------------------
ASSET="wowlua-v${VER}-x86_64-unknown-linux-gnu"
TARBALL="$ASSET.tar.gz"
URL="https://github.com/DomenikIrrgang/wowlua/releases/download/v${VER}/${TARBALL}"
DEST="${WOWLUA_DIR:-$HOME/.local/facteur-tooling/wowlua-${VER}-linux-x64}"
BIN="$DEST/$ASSET/wowlua"
RUN="$DEST/wowlua-run"

reports_pinned_version() { "$@" --version 2>/dev/null | grep -q "wowlua ${VER}"; }

if [ ! -x "$BIN" ]; then
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/wowlua-dl.XXXXXX")"
  trap 'rm -rf "$WORK"' EXIT
  echo "ensure-wowlua: fetching $TARBALL" >&2
  curl -sSL -o "$WORK/$TARBALL" "$URL"
  GOT="$(sha256sum "$WORK/$TARBALL" | cut -d' ' -f1)"
  if [ "$GOT" != "$SHA_LINUX" ]; then
    echo "ensure-wowlua: sha256 MISMATCH for $TARBALL" >&2
    echo "  want $SHA_LINUX" >&2
    echo "  got  $GOT" >&2
    exit 3
  fi
  mkdir -p "$DEST"
  tar -xzf "$WORK/$TARBALL" -C "$DEST"
  [ -x "$BIN" ] || { echo "ensure-wowlua: $TARBALL did not contain $ASSET/wowlua" >&2; exit 4; }
fi

# Fast path: the host's own loader can run it (glibc already at or above the binary's floor).
if reports_pinned_version "$BIN"; then
  echo "$BIN"; exit 0
fi

# Slow path: side-load a newer glibc. Nothing on the system is touched -- one .deb is unpacked
# into $GLIBC_ROOT and this wrapper calls ITS loader with ITS library dir.
GLIBC_ROOT="${WOWLUA_GLIBC_ROOT:-$HOME/.local/facteur-tooling/glibc-2.44}"
DEB="$GLIBC_ROOT/libc6-${GLIBC_VERSION}_amd64.deb"
LOADER="$GLIBC_ROOT/root/usr/lib64/ld-linux-x86-64.so.2"
LIBP="$GLIBC_ROOT/root/usr/lib/x86_64-linux-gnu"
if [ ! -e "$LOADER" ]; then
  mkdir -p "$GLIBC_ROOT"
  if [ ! -f "$DEB" ]; then
    echo "ensure-wowlua: host glibc cannot run ${VER}; fetching libc6 ${GLIBC_VERSION} to side-load" >&2
    curl -fsSL -o "$DEB" "$GLIBC_URL" || {
      echo "ensure-wowlua: could not download libc6 ${GLIBC_VERSION}" >&2
      echo "  drop the .deb at $DEB and re-run (URL: $GLIBC_URL)" >&2
      exit 5
    }
  fi
  GOT="$(sha256sum "$DEB" | cut -d' ' -f1)"
  if [ "$GOT" != "$GLIBC_SHA" ]; then
    echo "ensure-wowlua: sha256 MISMATCH for libc6 ${GLIBC_VERSION}" >&2
    echo "  want $GLIBC_SHA" >&2
    echo "  got  $GOT" >&2
    exit 3
  fi
  dpkg-deb -x "$DEB" "$GLIBC_ROOT/root"
  [ -e "$LOADER" ] || { echo "ensure-wowlua: $DEB did not carry $LOADER" >&2; exit 4; }
fi

if ! reports_pinned_version "$LOADER" --library-path "$LIBP" "$BIN"; then
  echo "ensure-wowlua: wowlua ${VER} still will not start under the side-loaded glibc." >&2
  echo "  Exit 132 (SIGILL) with no output means this CPU lacks the AVX2 baseline the prebuilt" >&2
  echo "  binary needs: present the host CPU model to the VM, or build from source for" >&2
  echo "  baseline x86-64. Check: grep -o avx2 /proc/cpuinfo" >&2
  exit 6
fi

cat > "$RUN" <<RUNEOF
#!/bin/sh
# generated by tools/wowlua/ensure-wowlua.sh -- side-loads glibc for wowlua ${VER}
exec "$LOADER" --library-path "$LIBP" "$BIN" "\$@"
RUNEOF
chmod +x "$RUN"
echo "$RUN"
