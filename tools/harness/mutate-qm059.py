#!/usr/bin/env python3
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

REPO = r"C:\Users\black\wow-addons\quartermaster"
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
SCRATCH = r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
NODE = r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64"
HERMES_TOOLS = r"C:\Users\black\AppData\Local\hermes\tools"
MODULES = os.path.join(SCRATCH, "luacheck", "node_modules")
MUTROOT = os.path.join(SCRATCH, "qm-mut")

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
MUTANTS = [
    ("M1 the mark is never created", [
        (MAIN, MARK_BLOCK, ""),
    ], "[6] the header carries a named mark texture", "the title band starts with bare text again"),
    ("M2 a hardcoded #4F8BBD instead of the accent token", [
        (MAIN, PAINT, PAINT_BLUE),
    ], "[6] its vertex colour IS the live accent token", "the mark stops following EllesmereUI's theme"),
    ("M3 the token's values copied, not the repaint binding", [
        (MAIN, PAINT, PAINT_LOOSE),
    ], "[6] a live accent change repaints the mark", "right colour at build, stale after a theme change"),
    ("M4 the title is not shifted off the mark", [
        (MAIN, TITLE_SHIFTED, TITLE_OLD),
    ], "[6] the title starts to the RIGHT of the mark", "mark drawn under the word Facteur"),
]


def resolve_bash():
    """Pin the git-bash the harness scripts were written against (a bare
    "bash" from Windows Python finds WSL, which cannot see C:/ paths)."""
    for cand in glob.glob(os.path.join(HERMES_TOOLS, "git-*", "usr", "bin", "bash.exe")):
        if os.path.isfile(cand):
            return cand
    return shutil.which("bash") or "bash"


def env():
    e = dict(os.environ)
    e["PATH"] = NODE + os.pathsep + e.get("PATH", "")
    e["NODE_PATH"] = MODULES
    return e


def run_suite(addon_src):
    return subprocess.run(
        ["node", "run.js", addon_src.replace("\\", "/"), "harness.lua", "media.lua"],
        cwd=HARNESS, env=env(), capture_output=True, text=True, timeout=600,
    )


def run_toccheck(addon_src):
    return subprocess.run(
        [resolve_bash(), os.path.join(HARNESS, "toccheck.sh").replace("\\", "/"),
         addon_src.replace("\\", "/")],
        cwd=REPO, env=env(), capture_output=True, text=True, timeout=120,
    )


def check_mediasuite(addon_src, want, breaks):
    res = run_suite(addon_src)
    text = res.stdout + res.stderr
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
    base_out = base.stdout + base.stderr
    base_p = sum(1 for l in base_out.splitlines() if l.startswith("PASS"))
    base_f = sum(1 for l in base_out.splitlines() if l.startswith("FAIL"))
    print(f"baseline: {base_p} PASS / {base_f} FAIL")
    if base_f or base_p == 0:
        print(base_out)
        print("BASELINE FAILED -- every mutant verdict below would be meaningless")
        return 1

    caught = 0
    total = 0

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
            continue
        print(f"{name}: ", end="")
        if check_mediasuite(dest, want, breaks):
            caught += 1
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
    else:
        nl = marker[-2:]
        mutant = toc.replace(marker, marker + b"Media\\FacteurMark16-white.tga" + nl)
        with open(tocpath, "wb") as fh:
            fh.write(mutant)
        res = run_toccheck(dest)
        out = res.stdout + res.stderr
        rejected = res.returncode != 0 and "cannot load" in out and "FacteurMark16-white" in out
        print(f"M5 a Media line in the toc: {'CAUGHT' if rejected else 'SURVIVED'} "
              f"(toccheck exit={res.returncode}) -- a texture line stops the addon loading")
        if rejected:
            caught += 1
        else:
            for line in out.splitlines():
                if line.strip():
                    print("    " + line)
    if not keep:
        shutil.rmtree(dest, ignore_errors=True)

    print(f"\ncaught {caught} of {total}")
    return 0 if caught == total else 1


if __name__ == "__main__":
    sys.exit(main())
