#!/usr/bin/env python3

"""
-- anchors: UI/Minimap.lua: Minimap

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
"""mutate-qm056.py -- prove the QM-056 checks are not vacuous.

QM-056 ships the addon's own mark on the minimap button, and the suite owns
four promises. One mutant each:

  M1  ICON goes back to Interface\\Icons\\INV_Misc_Bag_08 (the borrowed
      Blizzard bag): media.lua [1] must FAIL on the path, and [4] on the scan.
  M2  the toc gets a `Media\\FacteurIcon32.tga` LOAD line: toccheck.sh must
      REJECT it (only .lua/.xml load; a texture line breaks the addon's load).
      -- judged by the script's exit code, not by a suite PASS count.
  M3  the Blizzard ring is drawn again (Hide() removed): [2] must FAIL -- the
      doubled ring the player reported on the close button.
  M4  the shipped minimap .tga is deleted: [3] must FAIL by name (the code would ask
      for a texture that is not there).

A mutant counts as CAUGHT only when a real FAIL line naming the expected check
appears (or, for M2, toccheck exits non-zero naming the line). ``0 PASS / 0
FAIL`` is SUITE-DID-NOT-RUN, a pattern that no longer exists is INVALID, and a
suite that ends in ``RUN error`` is RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm056.py [--keep]
"""
import glob
import os
import shutil
import subprocess
import sys
import mutguard   # QM-253: a mutant run must reach its suite's end line to count

# QM-155: resolve off this file, not one operator's home. The Windows defaults
# sent every copy to a path the gateway cannot create, so the script died before
# its first mutant and printed no summary. QM_REPO / QM_SRC / QM_HARNESS /
# QM_MUT / QM_NODE / QM_NODE_MODULES still win -- the sweep hands a frozen
# export in through them.
IS_WIN = (os.name == "nt")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = (os.environ.get("QM_REPO")
        or ("C:/Users/black/wow-addons/quartermaster" if IS_WIN
            else os.path.dirname(os.path.dirname(HERE))))
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
HERMES_TOOLS = (r"C:\Users\black\AppData\Local\hermes\tools" if IS_WIN else "")
MODULES = (os.environ.get("QM_NODE_MODULES")
           or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
               else "/home/pyrho/.local/facteur-tooling/node_modules"))
MUTROOT = os.environ.get("QM_MUT") or os.path.join(REPO, "scratch", "qm-mut")


# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
def native(p):
    # mutations.sh exports QM_MUT as an MSYS path (/c/Users/...): a native python
    # writes to C:\c\Users\..., which bash's /c/Users/... cannot see, and toccheck
    # would answer "no toc" (exit 2) -- an INVALID for the wrong reason. Linux
    # has no such split, so this is a Windows-only rewrite.
    if IS_WIN and len(p) > 2 and p[0] == "/" and p[1].isalpha() and p[2] == "/":
        return p[1].upper() + ":" + p[2:]
    return p


MUTROOT = native(MUTROOT)

MINIMAP = os.path.join("UI", "Minimap.lua")
TOC = "Facteur.toc"

NEW_ICON = 'local ICON = "Interface\\\\AddOns\\\\Facteur\\\\Media\\\\FacteurIcon64"\n'
OLD_ICON = 'local ICON = "Interface\\\\Icons\\\\INV_Misc_Bag_08"\n'

# (name, [(file, original, replacement)], expected FAIL text, what it breaks)
MUTANTS = [
    ("M1 ICON back to the Blizzard bag icon", [
        (MINIMAP, NEW_ICON, OLD_ICON),
    ], "[1] the icon texture asks for the addon's minimap icon",
     "the button draws INV_Misc_Bag_08 again"),
    ("M3 the Blizzard ring is drawn on top again", [
        (MINIMAP, 'ring:SetPoint("CENTER", 0, 0)\n    ring:Hide()\n',
         'ring:SetPoint("CENTER", 0, 0)\n'),
    ], "[2] Blizzard's minimap ring is hidden",
     "two rings around the mark (the doubled-glyph shape the player reported)"),
    ("M4 the shipped minimap .tga is gone", [
        (os.path.join("Media", "FacteurIcon64.tga"), None, None),
    ], "[3] src/Facteur/Media/FacteurIcon64.tga is shipped (the minimap icon)",
     "the code asks for a texture that does not ship"),
]


def resolve_bash():
    """The bash this repo's scripts are written for.

    A bare "bash" from a Windows Python is a trap: CreateProcess searches
    C:\\Windows\\system32 BEFORE PATH, so it finds WSL's bash.exe, which cannot
    see C:/Users/... paths ("No such file or directory", exit 127) -- and a
    mutant would then read as SURVIVED for the wrong reason. Pin the MSYS/git
    bash the harness was written against; fall back to PATH last.
    """
    for cand in ((glob.glob(os.path.join(HERMES_TOOLS, "git-*", "usr", "bin", "bash.exe"))
                  if IS_WIN else [])):
        if os.path.isfile(cand):
            return cand
    return shutil.which("bash") or "bash"


def env():
    e = dict(os.environ)
    node_dir = os.path.dirname(NODE)
    e["PATH"] = ((node_dir + os.pathsep + e.get("PATH", "")) if node_dir
                 else e.get("PATH", ""))
    e["NODE_PATH"] = MODULES
    return e


def run_suite(addon_src):
    return subprocess.run(
        [NODE, "run.js", addon_src, "harness.lua", "media.lua"],
        cwd=HARNESS, env=env(), capture_output=True, text=True, timeout=600,
    )


def run_toccheck(addon_src):
    return subprocess.run(
        [resolve_bash(), os.path.join(HARNESS, "toccheck.sh"), addon_src],
        cwd=REPO, env=env(), capture_output=True, text=True, timeout=120,
    )


def check_mediasuite(addon_src, want, breaks):
    res = run_suite(addon_src)
    text = mutguard.guard_out(res)
    passes = sum(1 for l in text.splitlines() if l.startswith("PASS"))
    fails = sum(1 for l in text.splitlines() if l.startswith("FAIL"))
    # A failing suite raises at the end on purpose ("media failures: N"), so a
    # RUN error is only fatal when it produced no FAIL line at all -- that is
    # the crash-before-asserting case. The FAIL line is the verdict.
    if any(l.startswith("FAIL") and want in l for l in text.splitlines()):
        verdict = "CAUGHT"
    elif passes == 0 and fails == 0:
        verdict = "SUITE-DID-NOT-RUN"
    elif fails == 0:
        verdict = "SURVIVED"
    else:
        verdict = "SURVIVED (failed elsewhere)"
    print(f"{verdict} ({passes} PASS / {fails} FAIL) -- {breaks}")
    if verdict != "CAUGHT":
        for line in text.splitlines():
            if line.startswith("FAIL") or "RUN error" in line:
                print("    " + line)
    return verdict == "CAUGHT"


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base = run_suite(SRC)
    base_out = mutguard.guard_out(base)
    base_p = sum(1 for l in base_out.splitlines() if l.startswith("PASS"))
    base_f = sum(1 for l in base_out.splitlines() if l.startswith("FAIL"))
    print(f"baseline: {base_p} PASS / {base_f} FAIL")
    if base_f or base_p == 0:
        print(base_out)
        print("BASELINE FAILED -- every mutant verdict below would be meaningless")
        return 1

    caught = 0
    total = 0
    survived = 0
    invalid = 0

    for n, (name, edits, want, breaks) in enumerate(MUTANTS, 1):
        total += 1
        dest = os.path.join(MUTROOT, f"media-{n}")
        if os.path.isdir(dest):
            shutil.rmtree(dest)
        shutil.copytree(SRC, dest)
        bad = None
        for rel, old, new in edits:
            path = os.path.join(dest, rel)
            if old is None:                      # the delete-a-file mutant
                if not os.path.isfile(path):
                    bad = f"{rel} is not there to delete"
                    break
                os.remove(path)
                continue
            with open(path, encoding="utf-8") as fh:
                code = fh.read()
            if code.count(old) != 1:
                bad = f"pattern not found exactly once in {rel}"
                break
            with open(path, "w", encoding="utf-8", newline="") as fh:
                fh.write(code.replace(old, new))
        if bad:
            print(f"{name}: INVALID -- {bad}")
            invalid += 1
            continue
        print(f"{name}: ", end="")
        if check_mediasuite(dest, want, breaks):
            caught += 1
        else:
            survived += 1
        if not keep:
            shutil.rmtree(dest, ignore_errors=True)

    # M2 is judged by toccheck, not by a suite: a texture line in the toc.
    # The mutant keeps the folder name Facteur -- toccheck derives the toc's
    # name (and the identity it checks) from the folder, exactly as the client
    # does, so any other name fails for the wrong reason.
    total += 1
    dest = os.path.join(MUTROOT, "media-toc", "Facteur")
    if os.path.isdir(dest):
        shutil.rmtree(dest)
    shutil.copytree(SRC, dest)
    tocpath = os.path.join(dest, TOC)
    with open(tocpath, "rb") as fh:
        toc = fh.read()
    # The anchor is the LAST load line in the toc, not a CRLF-specific spelling:
    # the toc is LF now and a hardcoded b"...\\r\\n" made this mutant INVALID for
    # a reason that had nothing to do with the rule (QM-086).
    marker = b"UI\\Tooltip.lua"
    pos = toc.find(marker)
    if pos < 0 or toc.find(marker, pos + 1) >= 0:
        print("M2 a Media line in the toc: INVALID -- anchor not found in the toc")
        invalid += 1
    else:
        eol = pos + len(marker)
        if toc[eol:eol + 2] == b"\r\n":
            eol += 2
        elif toc[eol:eol + 1] == b"\n":
            eol += 1
        else:
            eol = -1
        if eol < 0:
            # the toc's last line carries no terminator: append one, then the line
            mutant = toc + b"\r\nMedia\\FacteurIcon32.tga\r\n"
        else:
            mutant = toc[:eol] + b"Media\\FacteurIcon32.tga\r\n" + toc[eol:]
        with open(tocpath, "wb") as fh:
            fh.write(mutant)
        res = run_toccheck(dest)
        out = (res.stdout or "") + (res.stderr or "")   # toccheck, not a suite: no end line to wait for
        rejected = res.returncode != 0 and "cannot load" in out and "FacteurIcon32.tga" in out
        print(f"M2 a Media line in the toc: {'CAUGHT' if rejected else 'SURVIVED'} "
              f"(toccheck exit={res.returncode}) -- a texture line in the toc stops the addon loading")
        if rejected:
            caught += 1
        else:
            survived += 1
            for line in out.splitlines():
                if line.strip():
                    print("    " + line)
    if not keep:
        shutil.rmtree(dest, ignore_errors=True)

    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
