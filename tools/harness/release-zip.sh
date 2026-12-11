#!/bin/bash
# release-zip.sh -- build the ONE zip shape the Windows deployer accepts, and prove it.
#
#   bash tools/harness/release-zip.sh <ref> [out.zip]
#
#   <ref>      a tag, branch or commit (the release is built from the TAG, not from the
#              working tree: a dirty tree or a stray commit must never change a payload)
#   out.zip    defaults to scratch/Facteur-<version>-<shortsha>.zip
#
# WHY THIS EXISTS (2026-12-11): the 0.29.36 morning zip was built with `src/Facteur/...`
# paths instead of `Facteur/...`. Every check anyone ran passed -- 39 entries, right
# version, right hash -- and the file still could not be installed, because
# tools/deploy-windows/deploy-facteur.cmd expects `Facteur/Facteur.toc` at the ZIP ROOT.
# The shape is now asserted here, once, instead of being remembered by whoever ships.
#
# The five things that must hold, all checked below:
#   1. every entry starts with `Facteur/` and there is no other top-level folder
#   2. entry count == the number of tracked files under src/Facteur at <ref>
#   3. `Facteur/Facteur.toc` exists at that exact path
#   4. the toc's `## Version:` == Core's `ns.version` (one number, both places)
#   5. the payload is byte-identical to the ref: sha256 of a spot file inside the zip
#      equals the blob's sha256 in git
set -eu

REF="${1:?usage: release-zip.sh <ref> [out.zip]}"
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
cd "$REPO" || exit 2

git rev-parse --verify --quiet "$REF^{commit}" >/dev/null || { echo "release-zip: no such ref '$REF'" >&2; exit 2; }
SHA="$(git rev-parse --short "$REF^{commit}")"
TOC="$(git show "$REF:src/Facteur/Facteur.toc" | sed -n 's/^## Version: *//p' | head -1)"
[ -n "$TOC" ] || { echo "release-zip: no ## Version line in the toc at $REF" >&2; exit 2; }
OUT="${2:-scratch/Facteur-${TOC}-${SHA}.zip}"
mkdir -p "$(dirname "$OUT")"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/relzip.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
git archive "$REF" src/Facteur | tar -x -C "$WORK"

python3 - "$WORK/src/Facteur" "$OUT" "$REF" <<'PY'
import hashlib, os, re, subprocess, sys, zipfile

root, out, ref = sys.argv[1], sys.argv[2], sys.argv[3]
fail = []

# 1+2: write with the Facteur/ root, count the entries
entries = 0
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for dp, _, fs in os.walk(root):
        for f in sorted(fs):
            p = os.path.join(dp, f)
            z.write(p, "Facteur/" + os.path.relpath(p, root).replace(os.sep, "/"))
            entries += 1

tracked = int(subprocess.run(
    ["git", "ls-tree", "-r", "--name-only", ref, "src/Facteur"],
    capture_output=True, text=True, check=True).stdout.count("\n"))
if entries != tracked:
    fail.append("entry count %d != %d tracked files at %s" % (entries, tracked, ref))

with zipfile.ZipFile(out) as z:
    names = z.namelist()
    stray = [n for n in names if not n.startswith("Facteur/")]
    if stray:
        fail.append("entries outside Facteur/: %s" % ", ".join(stray[:3]))
    tocname = "Facteur/Facteur.toc"
    if tocname not in names:
        fail.append("no %s at the zip root (the deployer needs exactly this path)" % tocname)
    else:
        toc = z.read("Facteur/Facteur.toc").decode("utf-8", "replace")
        core = z.read("Facteur/Core/Core.lua").decode("utf-8", "replace")
        tv = (re.search(r"## Version: *(\S+)", toc) or [None, None])[1]
        cv = (re.search(r'ns\.version *= *"([^"]+)"', core) or [None, None])[1]
        if not tv or tv != cv:
            fail.append("version pair differs: toc=%s core=%s" % (tv, cv))
    spot = "Facteur/Logic/Judge.lua"
    if spot in names:
        inzip = hashlib.sha256(z.read(spot)).hexdigest()
        inrepo = hashlib.sha256(subprocess.run(
            ["git", "show", "%s:src/Facteur/Logic/Judge.lua" % ref],
            capture_output=True, check=True).stdout).hexdigest()
        if inzip != inrepo:
            fail.append("%s differs from the blob at %s" % (spot, ref))
    else:
        fail.append("no %s in the zip" % spot)

if fail:
    print("release-zip: REFUSED -- " + "; ".join(fail), file=sys.stderr)
    for f in fail:
        print("  - " + f, file=sys.stderr)
    sys.exit(1)

print("ok  %s  entries=%d  version=%s  root=Facteur/  %d bytes"
      % (out, entries, tv, os.path.getsize(out)))
PY
