#!/usr/bin/env python3

"""
-- anchors: UI/Stock.lua: RowWindow, FooterBox, UI.Draw
-- anchors: UI/Main.lua: Main.HeaderButton

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
"""mutate-qm227.py -- prove the QM-227 checks are not vacuous.

Two cosmetic leftovers from the QM-225 renders, now pinned:

  M1  the row window stops reserving the footer's measured box  -> [16] the row
      window's bottom is the footer's top less the 4-unit gap (stockux.lua)
  M2  the MINIMIZE slot draws the "_" glyph again instead of the rule -> [8]
      ...and MINIMIZE draws ONE rule texture, no glyph string (ux2.lua)
  M3  the footer's bottom inset goes back to 16 -> [16] at uiScale 0.64 the
      BUY line's box clears the wrapped footer (stockux.lua)

QM-227 wraps the STOCK footer at the live width and subtracts its measured box
from the row window's height, so a second line cannot sit on the last row; and
it replaces the header's "_" glyph with a 2 device-px rule on the X's optical
centre. A mutant counts as CAUGHT only when a real FAIL line naming the expected
check appears. ``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern that no
longer exists is INVALID.

    python3 tools/harness/mutate-qm227.py
"""
import os
import shutil
import subprocess
import sys
import tempfile
import mutguard   # QM-253: a mutant run must reach its suite's end line to count

REPO = "/home/pyrho/projects/facteur"
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
MODULES = os.environ.get("QM_NODE_MODULES") or os.path.join(
    os.environ.get("FACTEUR_TOOLING", os.path.expanduser("~/.local/facteur-tooling")),
    "node_modules")


def native(p):
    # mutations.sh may export QM_* as MSYS paths (/c/Users/...); on posix keep as is.
    if os.name == "nt" and len(p) > 2 and p[0] == "/" and p[1].isalpha() and p[2] == "/":
        return p[1].upper() + ":" + p[2:]
    return p


SRC, HARNESS = native(SRC), native(HARNESS)
MUTROOT = native(os.environ.get("QM_MUT") or tempfile.mkdtemp(prefix="mut-qm227-"))

STOCK = os.path.join("UI", "Stock.lua")
MAIN = os.path.join("UI", "Main.lua")

MUTANTS = [
    ("M1 the row window stops reserving the footer's box", "stockux.lua", [
        (STOCK, "    local top = pageH - FOOTER_BOTTOM - box\n",
                "    local top = pageH - FOOTER_BOTTOM\n"),
    ], "[16] the row window's bottom is the footer's top less the 4-unit gap"),
    ("M2 the MINIMIZE slot draws the underscore glyph again", "ux2.lua", [
        (MAIN, "    if slot == 1 then\n", "    if slot == 99 then\n"),
    ], "[8] ...and MINIMIZE draws ONE rule texture, no glyph string"),
    # M3: round 2. The 16-unit inset put the wrapped footer's top inside the BUY
    # line's box at 0.64; the pinned arithmetic at both scales is what catches it.
    ("M3 the footer's bottom inset goes back to 16", "stockux.lua", [
        (STOCK, "local FOOTER_BOTTOM = 8 ", "local FOOTER_BOTTOM = 16"),
    ], "[16] at uiScale 0.64 the BUY line's box clears the wrapped footer"),
]


def env():
    e = dict(os.environ)
    e["NODE_PATH"] = MODULES
    return e


def run_suite(addon_src, suite):
    r = subprocess.run(["node", "run.js", addon_src.replace("\\", "/"), "harness.lua", suite],
                       cwd=HARNESS, env=env(), capture_output=True, text=True, timeout=600,
                       encoding="utf-8", errors="replace")
    text = mutguard.guard_out(r)
    lines = text.splitlines()
    return (sum(1 for l in lines if l.startswith("PASS")),
            sum(1 for l in lines if l.startswith("FAIL")), lines)


def main():
    bases = {}
    for suite in ("stockux.lua", "ux2.lua"):
        bp, bf, bl = run_suite(SRC, suite)
        bases[suite] = (bp, bf)
        print("baseline %s: %d PASS / %d FAIL" % (suite, bp, bf))
        if bf or bp == 0:
            print("\n".join(bl[-12:]))
            print("BASELINE IS NOT GREEN -- refusing to score mutants")
            return 2
    caught = survived = invalid = 0
    for n, (name, suite, edits, want) in enumerate(MUTANTS, 1):
        dest = os.path.join(MUTROOT, "qm227-%d" % n)
        if os.path.isdir(dest):
            shutil.rmtree(dest)
        shutil.copytree(SRC, dest)
        bad = None
        for rel, old, new in edits:
            path = os.path.join(dest, rel)
            with open(path, encoding="utf-8", newline="") as fh:
                code = fh.read().replace("\r\n", "\n")
            if code.count(old) != 1:
                bad = "pattern not found exactly once in %s (%d)" % (rel, code.count(old))
                break
            with open(path, "w", encoding="utf-8", newline="") as fh:
                fh.write(code.replace(old, new))
        if bad:
            print("INVALID  %s -- %s" % (name, bad))
            invalid += 1
            continue
        p, f, lines = run_suite(dest, suite)
        if any(l.startswith("FAIL") and want in l for l in lines):
            verdict = "CAUGHT"
            caught += 1
        elif p == 0 and f == 0:
            verdict = "SUITE-DID-NOT-RUN"
            invalid += 1
        else:
            verdict = "SURVIVED" if f == 0 else "SURVIVED (failed elsewhere)"
            survived += 1
        print("%s %s [%s] (%d PASS / %d FAIL) -- wants '%s'" % (verdict, name, suite, p, f, want))
        if verdict != "CAUGHT":
            for l in lines:
                if l.startswith("FAIL") or "RUN error" in l:
                    print("    " + l[:200])
        shutil.rmtree(dest, ignore_errors=True)
    print("qm227: caught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, len(MUTANTS)))
    return 0 if caught == len(MUTANTS) else 1


if __name__ == "__main__":
    sys.exit(main())
