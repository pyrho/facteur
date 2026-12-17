#!/usr/bin/env python3
"""mutate-vendorpad.py -- prove the QM-078 padding suite is not vacuous.

-- anchors: UI/Vendor.lua: Build, Rect

QM-078 (the vendor list's padding is a POSITION, not just a width). Five
mutants, one broken tree each, one suite run -- `vendorpad`, the suite that owns
the list's inset.

  A  the SHIPPED shape back: `content` at the scroll's top-left with the padded
     width (PANEL_W - 2 * PAD) -- the left edge on the border, the right edge
     19 units in. This is the card's (a) and its (b) in one tree: the width
     carries the padding and the position carries none.
        -> must FAIL: [1] ...the first row's left and right insets are equal
  B  the pad in the WRONG BOX: the scroll itself is inset by PAD inside the
     panel and `content` sits at the scroll's top-left. The list then looks
     symmetric (there is a pad on both sides) but it is not PAD -- the rows are
     flush inside the scroll, which is the box the player's eye reads.
        -> must FAIL: [2] ...and both are PAD
  C  no vertical pad: the content starts at the scroll's own top
        -> must FAIL: [4] the first row's top is PAD below the scroll's top
  D  the padding applied TWICE: content inset by 2 * PAD inside the scroll
        -> must FAIL: [2] ...and both are PAD (left 20, right 10)
  E  the trailing pad missing: content height is the rows only, so the last row
     meets the content's (and therefore the scroll's) bottom edge
        -> must FAIL: [5] the last row's bottom is PAD above the content's bottom

Run:  python tools/harness/mutate-vendorpad.py
CAUGHT   = the run printed the ASSERTION the mutant was aimed at (`FAIL  ` ...).
CAUGHT?  = it printed some other FAIL -- a broken tree, not proof of this rule.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), e.g. a load error.

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
import os
import shutil
import subprocess
import sys

import mutguard   # QM-253: a mutant run must reach its suite's end line to count

REPO = "C:/Users/black/wow-addons/quartermaster"
HARNESS = REPO + "/tools/harness"
SRC = REPO + "/src/Facteur"
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

V = "UI/Vendor.lua"
SUITE = "vendorpad"

CONTENT = ('    content:SetPoint("TOPLEFT", scroll, "TOPLEFT", PAD, -PAD)\n'
           '    content:SetSize(ListW(), 1)')

# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("A-shipped-asymmetry", [
        (V, CONTENT,
         '    content:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 0)\n'
         '    content:SetSize(PANEL_W - 2 * PAD, 1)'),
    ], "the first row's left and right insets are equal"),
    ("B-pad-in-the-wrong-box", [
        (V, '    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", EDGE, -(HEAD_H + EDGE))',
            '    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -(HEAD_H + PAD))'),
        (V, CONTENT,
         '    content:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 0)\n'
         '    content:SetSize(ListW(), 1)'),
    ], "...and both are PAD"),
    ("C-no-vertical-pad", [
        (V, CONTENT,
         '    content:SetPoint("TOPLEFT", scroll, "TOPLEFT", PAD, 0)\n'
         '    content:SetSize(ListW(), 1)'),
    ], "the first row's top is PAD below the scroll's top"),
    ("D-padding-applied-twice", [
        (V, CONTENT,
         '    content:SetPoint("TOPLEFT", scroll, "TOPLEFT", 2 * PAD, -2 * PAD)\n'
         '    content:SetSize(ListW(), 1)'),
    ], "...and both are PAD"),
    ("E-trailing-pad-missing", [
        (V, '    content:SetHeight(math.max(blocks + PAD, 1))',
            '    content:SetHeight(math.max(blocks, 1))'),
    ], "the last row's bottom is PAD above the content's bottom"),
]


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua",
         HARNESS + "/" + suite + ".lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace",
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def fresh_copy(tag):
    dst = MUT + "/qm078-" + tag
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, old, new):
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    if text.count(old) != 1:
        return False
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text.replace(old, new, 1))
    return True


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, edits, must in MUTANTS:
        root = fresh_copy(tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("APPLY FAILED %-34s (pattern gone from %s)" % (tag, rel))
                ok = False
                break
        if not ok:
            invalid += 1
            continue
        out = run_node(root, SUITE)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines if l.startswith("RUN error") or "LOAD FAILED" in l
                     or l.startswith("SYNTAX") or "load error" in l]
        if not passes and not fails:
            print("INVALID  %-34s suite did not run (%d output lines)" % (tag, len(lines)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        named = [l for l in fails if must in l]
        if fails:
            caught += 1
            state = "CAUGHT  " if named else "CAUGHT? "
            print("%s %-34s %d PASS / %d FAIL  (%s)"
                  % (state, tag, len(passes), len(fails),
                     "named assertion" if named else "NOT the named assertion: " + must))
            for l in (named or fails)[:3]:
                print("         " + l[:170])
        else:
            survived += 1
            print("SURVIVED %-34s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0 and caught == len(MUTANTS)) else 1


if __name__ == "__main__":
    sys.exit(main())
