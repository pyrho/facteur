#!/usr/bin/env python3
"""mutate-qm120.py -- prove the AH panel's content-derived rows, once around the loop.

QM-120, UI/Auction.lua: the panel's rows take Main.RowBox's content height
(QM-095) instead of the literal 30, the icon/border/chip ride the NAME line,
the "-> toon" value rides the HINT line, and the "N items" count sits in the
header band. The guards are ahpanel.lua's block [9] geometry checks, read as
RESOLVED panel-local rects from the anchors AS WRITTEN, at four scales.

  MA  rowH-ignores-RowBox   -> the shim drops ns.Main, the 30 floor always wins
  MB  label-off-the-topPad  -> the label hangs off the icon again (old anchor)
  MC  icon-off-the-name-line-> the icon is pinned to the row's bottom edge again
  MD  count-back-mid-panel  -> subFS anchors RIGHT (the frame's vertical middle)
  ME  viewport-uses-30      -> blocks/panelH keep the literal while rows grow

QM-218 re-aimed MC's border line: the quality ring is ONE DEVICE pixel a side,
so `row.iconBorder` anchors at `PAD - 1 - rim` (not the old `PAD - 2`). The
icon line itself is untouched; expected FAIL unchanged.

Run:  python tools/harness/mutate-qm120.py
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern was gone.
Exit 0 only when every mutant is CAUGHT (caught == 5, survived == 0, invalid == 0).

-- anchors: UI/Auction.lua: RowBox, LayoutRow, BuyLayout, subFS, blocks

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

def winpath(p):
    """A native exe cannot open an MSYS /c/... path (the sweep exports QM_MUT
    as one): convert a leading /x/ to X:/ before any node/bash hand-off."""
    p = str(p)
    if len(p) >= 3 and p[0] == "/" and p[2] == "/":
        return p[1].upper() + ":" + p[2:]
    return p

REPO = winpath(os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster"))
HARNESS = winpath(os.environ.get("QM_HARNESS", REPO + "/tools/harness"))
SRC = winpath(os.environ.get("QM_SRC", REPO + "/src/Facteur"))
MUT = winpath(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm120"))
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

AUCTION = "UI/Auction.lua"
SUITE = "ahpanel.lua"

# The exact lines each mutant replaces. apply() refuses unless the old text occurs
# exactly once, so a rewrite that moves the code reads INVALID, never a silent pass.
SHIM_HEAD = 'local function RowBox()\n    local Main = ns.Main\n'

# QM-158: QM-147 added BuyLayout (UI/Auction.lua:1402), a second row-lay block
# for the shortfall rows, so this label line and this icon line each occur TWICE
# (:447 / :1419, :444 / :1410). MB and MC mutate the PILE row's LayoutRow on
# purpose: ahpanel's [9] geometry checks read ahRows(), which collects children
# carrying `__itemID` -- pile rows only, never a `__buyID` shortfall row. The
# anchors below carry the context unique to LayoutRow (the two comments), so
# each still occurs exactly once; BuyLayout's copy is left alone.
LABEL_TOP = ('    -- 33 = the icon\'s column: LEFT 9 (PAD - 1) + 16 wide + 8 of air.\n'
             '    row.label:SetPoint("TOPLEFT", row, "TOPLEFT", 33, -topPad)\n')

# If the icon block is ever re-laid (QM-142's chip came off this line), this
# prefix has to stay RowGeometry's. QM-160 removed BuyLayout's hand-copied block
# (it calls RowGeometry now), so the icon/border pair occurs exactly once and the
# nameY comment is no longer needed for uniqueness.
ICON_HEAD = ('    row.iconBorder:SetPoint("LEFT", row, "LEFT", PAD - 1 - rim, nameY)\n'
             '    row.icon:ClearAllPoints()\n')

ICON_LINE = '    row.icon:SetPoint("LEFT", row, "LEFT", PAD - 1, nameY)\n'

SUBFS = '    subFS:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, -10)\n'

BLOCKS = '    if shownCount > 0 then blocks = blocks - ROW_GAP end   -- the last row needs no gap\n'

G_HEIGHT = "[9] row height == RowBox"
G_BLOCK = "[9] block fits the row"
G_NAME = "[9] name line at"
G_COUNT = "[9] count label in the header"
G_VIEW = "[9] pitch/viewport"

# (tag, [(file, old, new), ...], [(suite, needle-that-must-appear-in-a-FAIL), ...])
MUTANTS = [
    ("MA-rowH-ignores-RowBox", [
        (AUCTION, SHIM_HEAD,
         'local function RowBox()\n'
         '    local Main = nil   -- MUTANT MA: the shim ignores Main, 30 always wins\n'),
    ], [(SUITE, G_HEIGHT)]),
    ("MB-label-off-the-topPad", [
        (AUCTION, LABEL_TOP,
         '    -- 33 = the icon\'s column: LEFT 9 (PAD - 1) + 16 wide + 8 of air.\n'
         '    row.label:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 8, -4)'
         '   -- MUTANT MB: the old icon anchor\n'),
    ], [(SUITE, G_BLOCK)]),
    ("MC-icon-off-the-name-line", [
        (AUCTION, ICON_HEAD + ICON_LINE,
         ICON_HEAD
         + '    row.icon:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", PAD - 1, 0)'
         + '   -- MUTANT MC: the icon left the name line\n'),
    ], [(SUITE, G_NAME)]),
    ("MD-count-back-mid-panel", [
        (AUCTION, SUBFS,
         '    subFS:SetPoint("RIGHT", frame, "RIGHT", -PAD, -10)   -- MUTANT MD\n'),
    ], [(SUITE, G_COUNT)]),
    ("ME-viewport-uses-30", [
        (AUCTION, BLOCKS,
         '    if shownCount > 0 then blocks = shownCount * ROW_H + (shownCount - 1) * ROW_GAP end   -- MUTANT ME\n'),
    ], [(SUITE, G_VIEW)]),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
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


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, edits, guards in MUTANTS:
        root = fresh_copy(tag)
        applied = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("INVALID  %-34s pattern gone from %s" % (tag, rel))
                applied = False
                break
        if not applied:
            invalid += 1
            continue
        for suite, needle in guards:
            out = run_node(root, suite)
            lines = out.splitlines()
            passes = [l for l in lines if l.startswith("PASS")]
            fails = [l for l in lines if l.startswith("FAIL")]
            run_error = [l for l in lines
                         if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
            named = [l for l in fails if needle in l]
            if not passes and not fails:
                print("INVALID  %-34s %-12s suite did not run" % (tag, suite))
                for l in run_error[:1]:
                    print("         " + l[:170])
                invalid += 1
            elif named:
                print("CAUGHT   %-34s %-12s %d PASS / %d FAIL -- %s"
                      % (tag, suite, len(passes), len(fails), named[0][:110]))
                caught += 1
            else:
                print("SURVIVED %-34s %-12s %d PASS / %d FAIL (no FAIL naming %r)"
                      % (tag, suite, len(passes), len(fails), needle))
                if fails:
                    print("         " + fails[0][:170])
                survived += 1
    total = len(MUTANTS)
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (caught == total and survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
