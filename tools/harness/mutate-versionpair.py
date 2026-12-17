#!/usr/bin/env python3
"""mutate-versionpair.py -- QM-086: prove toccheck.sh owns the toc<->code
version pair.

-- anchors: Facteur.toc: Version
-- anchors: Core/Core.lua: ns.version

Before this card the pair had no proof left. The CHECK survived: harness.lua's
wiring run asserts `## Version:` == `ns.version` (QM-066 moved it there when
`goldtransfers.lua` died). What died with that suite was the MUTANT -- V1/V2/V3
in mutate-qm062.py -- so the check was believed, not proved: nothing showed it
could still go red. And `debug.lua` cannot see a .toc edit at all -- it stubs
GetAddOnMetadata with `_G.__tocVersion` and only proves the mismatch is
*reported*.

So this card gives the rule a second, node-free gate where the pair also
matters -- `toccheck.sh` rule 5, which runs on a shipped tree at deploy time --
and this script pins THAT gate with real .toc edits: the gate cannot rot back
into a comment again.

The gate is `toccheck.sh` rule 5: `## Version:` in Facteur.toc == `ns.version`
in Core/Core.lua, and the version ranks at or above the 0.12.0 floor. This
script copies the tree, edits one or both version lines, and runs the real
toccheck.sh against the copy:

  S0  the tree as it stands                        -> must stay GREEN
  V1  the toc is bumped, Core keeps the old number -> must FAIL
  V2  Core is bumped, the toc keeps the old number  -> must FAIL
  V3  BOTH go to the next patch (a version this    -> must stay GREEN
      gate never saw: a guard that pins the
      current number is the bug, not the guard)
  V4  BOTH go to the next whole major (1.0.0)      -> must stay GREEN
      (the floor is a floor, not a snapshot)
  V5  BOTH go BELOW the floor (0.11.9), pair holds -> must FAIL
      (the pair is not enough: rank is the rule)

Every version is read out of the tree at run time, so a ship re-points nothing.

Run:  python tools/harness/mutate-versionpair.py
CAUGHT   = the expected FAIL line appeared (red mutant), or the control stayed
           green (a green control that behaves is a working mutant too).
SURVIVED = the mutated copy still passed a red expectation, or a green control
           went red -- the gate is not guarding what it claims.
INVALID  = the pattern was not applied, or toccheck did not really run
           (exit 2, a crash with no FAIL line): nothing was proven.

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
This runner runs no harness suite -- it edits the version lines and drives
toccheck.sh -- so there is no suite summary to reach. It imports no mutguard;
tools/harness/test-mutguard.py skips it and proves the rule for every runner
that does run one.
"""
import os
import re
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = REPO + "/tools/harness"
SRC = REPO + "/src/Facteur"
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut")


# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
def native(path):
    # mutations.sh exports QM_MUT as an MSYS path (/c/Users/...), which a native
    # python reads as C:\c\Users\... -- the copy would land somewhere bash's
    # /c/Users/... cannot see, and toccheck would report "no toc" (exit 2).
    if len(path) > 2 and path[0] == "/" and path[1].isalpha() and path[2] == "/":
        return path[1].upper() + ":" + path[2:]
    return path


MUT = native(MUT)
TOCHECK = HARNESS + "/toccheck.sh"
# `bash` on PATH is C:\Windows\system32\bash (WSL), which cannot see C:/... paths
# from a native python. Prefer the Git bash this repo's harness is written for.
BASH = os.environ.get("QM_BASH") or (
    "C:/Program Files/Git/bin/bash.exe"
    if os.path.exists("C:/Program Files/Git/bin/bash.exe") else "bash")

# (tag, [(file, old, new)...], expected "red" | "green")
# {VER} {NEXT} {NEXTMAJOR} {BELOW} are filled from the tree at run time.
MUTANTS = [
    ("S0-unmutated-tree", [], "green"),
    ("V1-toc-bumped-only", [
        ("Facteur.toc", "## Version: {VER}", "## Version: {NEXT}"),
    ], "red"),
    ("V2-core-bumped-only", [
        ("Core/Core.lua", 'ns.version = "{VER}"', 'ns.version = "{NEXT}"'),
    ], "red"),
    ("V3-both-bumped-next-patch", [
        ("Facteur.toc", "## Version: {VER}", "## Version: {NEXT}"),
        ("Core/Core.lua", 'ns.version = "{VER}"', 'ns.version = "{NEXT}"'),
    ], "green"),
    ("V4-both-bumped-1-0-0", [
        ("Facteur.toc", "## Version: {VER}", "## Version: {NEXTMAJOR}"),
        ("Core/Core.lua", 'ns.version = "{VER}"', 'ns.version = "{NEXTMAJOR}"'),
    ], "green"),
    ("V5-both-below-the-floor", [
        ("Facteur.toc", "## Version: {VER}", "## Version: {BELOW}"),
        ("Core/Core.lua", 'ns.version = "{VER}"', 'ns.version = "{BELOW}"'),
    ], "red"),
]


def current_version():
    with open(SRC + "/Core/Core.lua", encoding="utf-8") as fh:
        m = re.search(r'ns\.version\s*=\s*"([^"]+)"', fh.read())
    if not m:
        raise SystemExit("no ns.version in Core/Core.lua")
    return m.group(1)


def fresh_copy(tag):
    dst = MUT + "/versionpair-" + tag
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/Facteur")
    return dst + "/Facteur"


def apply(root, rel, old, new):
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    if text.count(old) != 1:
        return False
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text.replace(old, new, 1))
    return True


def run_toccheck(addon_dir):
    proc = subprocess.run([BASH, TOCHECK, addon_dir.replace("\\", "/")],
                          cwd=HARNESS, capture_output=True, text=True,
                          encoding="utf-8", errors="replace", timeout=300)
    return proc.returncode, (proc.stdout or "") + (proc.stderr or "")


def main():
    os.makedirs(MUT, exist_ok=True)
    ver = current_version()
    major, minor, patch = (int(x) for x in ver.split("."))
    tokens = {
        "{VER}": ver,
        "{NEXT}": "%d.%d.%d" % (major, minor, patch + 1),
        "{NEXTMAJOR}": "%d.0.0" % (major + 1),
        "{BELOW}": "0.11.9",
    }
    print("tree version: %s -> mutants bump to %s / %s, below floor %s\n"
          % (ver, tokens["{NEXT}"], tokens["{NEXTMAJOR}"], tokens["{BELOW}"]))

    def expand(text):
        for k, v in tokens.items():
            text = text.replace(k, v)
        return text

    caught = survived = invalid = 0
    for tag, edits, expect in MUTANTS:
        root = fresh_copy(tag)
        applied = True
        for rel, old, new in edits:
            if not apply(root, rel, expand(old), expand(new)):
                print("INVALID  %-28s pattern gone from %s" % (tag, rel))
                applied = False
                invalid += 1
                break
        if not applied:
            continue

        rc, out = run_toccheck(root)
        lines = out.splitlines()
        fails = [l for l in lines if l.startswith("FAIL")]
        oks = [l for l in lines if l.startswith("OK")]
        named = [l for l in fails if "version" in l.lower()]
        run_error = rc not in (0, 1)

        if run_error or (rc == 1 and not fails):
            print("INVALID  %-28s toccheck exit=%d with %d FAIL lines (it did not really run)"
                  % (tag, rc, len(fails)))
            for l in lines[-2:]:
                print("         " + l[:170])
            invalid += 1
            continue

        if expect == "green":
            if rc == 0 and oks:
                caught += 1
                print("OK-GREEN %-28s exit=0  %s" % (tag, oks[0][:120]))
            else:
                survived += 1
                print("SURVIVED %-28s expected GREEN, exit=%d" % (tag, rc))
                for l in (fails or lines[-2:])[:3]:
                    print("         " + l[:170])
            continue

        if named:
            caught += 1
            print("CAUGHT   %-28s exit=%d  %s" % (tag, rc, named[0][:120]))
        else:
            survived += 1
            print("SURVIVED %-28s exit=%d, no FAIL line about the version" % (tag, rc))
            for l in (fails or lines[-2:])[:3]:
                print("         " + l[:170])

    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
