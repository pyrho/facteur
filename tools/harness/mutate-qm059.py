#!/usr/bin/env python3

"""
-- anchors: UI/Main.lua: Main

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
"""mutate-qm059.py -- prove the QM-059 header-mark checks are not vacuous.

QM-059 puts the addon's own 16 px mark in the window's title band, tinted with
the live accent token. media.lua [6] owns the promises; one mutant each:

  M1  the mark is never created (the whole block removed): [6] must FAIL on the
      named texture, not crash.
  M2  a hardcoded blue (#4F8BBD, the pre-tinted asset's colour) instead of the
      accent token: [6] must FAIL on the vertex colour.
  M3  the token's VALUES are copied into SetVertexColor instead of ns.PaintTex:
      the colour looks right at build time but is not bound, so a live accent
      change leaves it behind -- [6] must FAIL on the repaint.
  M4  the title is not shifted right (16, the old anchor): the mark and the
      title overlap -- [6] must FAIL on the no-overlap check.
  M5  the .toc gets a `Media\\FacteurMark16-white.tga` LOAD line: toccheck.sh
      must REJECT it (textures load by path; a Media line breaks the load).
      Judged by the script's exit code, not by a suite PASS count.

A mutant counts as CAUGHT only when a real FAIL line naming the expected check
appears (or, for M5, toccheck exits non-zero naming the line). ``0 PASS / 0
FAIL`` is SUITE-DID-NOT-RUN, a pattern that no longer exists is INVALID, and a
suite that ends in ``RUN error`` is RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm059.py [--keep]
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

MAIN = os.path.join("UI", "Main.lua")
TOC = "Facteur.toc"

MARK_BLOCK = (
    '    local mark = frame:CreateTexture("FacteurHeaderMark", "ARTWORK")\n'
    '    mark:SetTexture(MARK16)\n'
    '    mark:SetSize(16, 16)\n'
    '    mark:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -(HEAD_H / 2) - 8)\n'
    '    mark.__name = "FacteurHeaderMark"\n'
    '    ns.PaintTex(mark, C.accent)\n'
    '    Main.headerMark = mark\n'
    '\n'
)

PAINT = '    ns.PaintTex(mark, C.accent)\n'
PAINT_BLUE = '    mark:SetVertexColor(0.310, 0.545, 0.741, 0.90)\n'
PAINT_LOOSE = '    mark:SetVertexColor(C.accent[1], C.accent[2], C.accent[3], C.accent[4])\n'

TITLE_SHIFTED = '    titleFS:SetPoint("LEFT", frame, "TOPLEFT", 16 + 16 + 6, -HEAD_H / 2)\n'
TITLE_OLD = '    titleFS:SetPoint("LEFT", frame, "TOPLEFT", 16, -HEAD_H / 2)\n'

# (name, [(file, original, replacement)], expected FAIL text, what it breaks)
# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   M1-M4 -- the header mark moved onto its own frame host in QM-075 (own frame level,
#       OVERLAY, no mouse; notes/thinking/QM-075.md) and QM-069 fixed its anchor. The
#       four UI/Main.lua patterns they patched are gone. media.lua still asserts the
#       mark, and mutate-qm056.py owns that rule; M5 below still proves the toc texture
#       rule this script was written for.
MUTANTS = [
]


def resolve_bash():
    """Pin the git-bash the harness scripts were written against (a bare
    "bash" from Windows Python finds WSL, which cannot see C:/ paths)."""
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
    # The suite raises at the end on purpose ("media failures: N"): a RUN error
    # with a FAIL line beside it is still a kill; 0/0 or no FAIL is not.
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
        dest = os.path.join(MUTROOT, f"qm059-{n}")
        if os.path.isdir(dest):
            shutil.rmtree(dest)
        shutil.copytree(SRC, dest)
        bad = None
        for rel, old, new in edits:
            path = os.path.join(dest, rel)
            with open(path, encoding="utf-8", newline="") as fh:
                code = fh.read()
            if code.count(old) != 1:
                bad = f"pattern not found exactly once in {rel} ({code.count(old)} hits)"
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

    # M5 is judged by toccheck, not by a suite: a texture line in the toc.
    total += 1
    dest = os.path.join(MUTROOT, "qm059-toc", "Facteur")
    if os.path.isdir(dest):
        shutil.rmtree(dest)
    shutil.copytree(SRC, dest)
    tocpath = os.path.join(dest, TOC)
    with open(tocpath, "rb") as fh:
        toc = fh.read()
    marker = b"UI\\Tooltip.lua\r\n"
    if toc.count(marker) != 1:
        marker = b"UI\\Tooltip.lua\n"
    if toc.count(marker) != 1:
        print("M5 a Media line in the toc: INVALID -- anchor not found in the toc")
        invalid += 1
    else:
        nl = marker[-2:]
        mutant = toc.replace(marker, marker + b"Media\\FacteurMark16-white.tga" + nl)
        with open(tocpath, "wb") as fh:
            fh.write(mutant)
        res = run_toccheck(dest)
        out = (res.stdout or "") + (res.stderr or "")   # toccheck, not a suite: no end line to wait for
        rejected = res.returncode != 0 and "cannot load" in out and "FacteurMark16-white" in out
        print(f"M5 a Media line in the toc: {'CAUGHT' if rejected else 'SURVIVED'} "
              f"(toccheck exit={res.returncode}) -- a texture line stops the addon loading")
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
