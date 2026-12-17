#!/usr/bin/env python3
"""mutate-qm127.py -- prove the vendor panel's content-derived rows, once around the loop.

QM-127, UI/Vendor.lua: the panel's rows take Main.RowBox's content height
(QM-095) instead of the literal 30 (QM-120's shape, applied to the vendor
panel), the icon/quality-border ride the NAME line, the stack's value rides the
NAME line right-aligned with the label bounded at the value's box, and the
"N items" count sits in the header band. The guards are vendorpad.lua's block
[11] geometry checks, read as RESOLVED panel-local rects from the anchors AS
WRITTEN, at four scales.

  MA  rowH-ignores-RowBox   -> the shim drops ns.Main, the 30 floor always wins
  MB  hint-without-the-drop -> the hint is pinned to the row's top at
                               -(labelBox + lineGap): topPad unaccounted, the
                               second line rides the first
  MC  icon-off-the-name-line-> icon and border back to the row's middle (y=0)
  MD  count-back-mid-panel  -> subFS anchors RIGHT (the frame's vertical middle)
  ME  viewport-uses-30      -> blocks/panelH keep the literal while rows grow
  MF  wheel-undefined-name  -> the wheel closure calls a name that does not
                               exist (the Lua 5.1 local-below-caller trap)

Run:  python tools/harness/mutate-qm127.py
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern was gone.
Exit 0 only when every mutant is CAUGHT (caught == 6, survived == 0, invalid == 0).

-- anchors: UI/Vendor.lua: RowBox, LayoutRow, subFS, blocks, OnMouseWheel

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
MUT = winpath(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm127"))
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

VENDOR = "UI/Vendor.lua"
SUITE = "vendorpad.lua"

# The exact lines each mutant replaces. apply() refuses unless the old text occurs
# exactly once, so a rewrite that moves the code reads INVALID, never a silent pass.
SHIM_HEAD = "local function RowBox()\n    local Main = ns.Main\n"

HINT_ANCHOR = '    row.hint:SetPoint("TOPLEFT", row.label, "BOTTOMLEFT", 0, -lineGap)\n'

ICON_BORDER = '    row.iconBorder:SetPoint("LEFT", row, "LEFT", PAD - 2, nameY)\n'
ICON = '    row.icon:SetPoint("LEFT", row, "LEFT", PAD - 1, nameY)\n'

SUBFS = '    subFS:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, -10)\n'

BLOCKS = ('        blocks = shownCount * rowH + (shownCount - 1) * ROW_GAP'
          '   -- QM-127: content height\n')

WHEEL = ('        local rowH = RowBox()      -- QM-127: the step is the content'
         ' height, read at scroll time\n')

G_HEIGHT = "[11] row height == RowBox"
G_BLOCK = "[11] block hangs from the row top"
G_NAME = "[11] name line at"
G_COUNT = "[11] count label in the header"
G_VIEW = "[11] pitch/viewport"
G_WHEEL = "[11] the wheel handler runs without error"

# (tag, [(file, old, new), ...], [(suite, needle-that-must-appear-in-a-FAIL), ...])
MUTANTS = [
    ("MA-rowH-ignores-RowBox", [
        (VENDOR, SHIM_HEAD,
         "local function RowBox()\n"
         "    local Main = nil   -- MUTANT MA: the shim ignores Main, 30 always wins\n"),
    ], [(SUITE, G_HEIGHT)]),
    ("MB-hint-without-the-drop", [
        (VENDOR, HINT_ANCHOR,
         '    row.hint:SetPoint("TOPLEFT", row, "TOPLEFT", 33, -(labelBox + lineGap))'
         '   -- MUTANT MB: topPad dropped, the second line rides the first\n'),
    ], [(SUITE, G_BLOCK)]),
    ("MC-icon-off-the-name-line", [
        (VENDOR, ICON_BORDER,
         '    row.iconBorder:SetPoint("LEFT", row, "LEFT", PAD - 2, 0)'
         '   -- MUTANT MC: the row\'s middle, not the name line\n'),
        (VENDOR, ICON,
         '    row.icon:SetPoint("LEFT", row, "LEFT", PAD - 1, 0)'
         '   -- MUTANT MC: the row\'s middle, not the name line\n'),
    ], [(SUITE, G_NAME)]),
    ("MD-count-back-mid-panel", [
        (VENDOR, SUBFS,
         '    subFS:SetPoint("RIGHT", frame, "RIGHT", -PAD, -10)   -- MUTANT MD\n'),
    ], [(SUITE, G_COUNT)]),
    ("ME-viewport-uses-30", [
        (VENDOR, BLOCKS,
         "        blocks = shownCount * ROW_H + (shownCount - 1) * ROW_GAP   -- MUTANT ME\n"),
    ], [(SUITE, G_VIEW)]),
    ("MF-wheel-undefined-name", [
        (VENDOR, WHEEL,
         "        local rowH = RowBoxx()     -- MUTANT MF: an undefined name in"
         " the wheel closure\n"),
    ], [(SUITE, G_WHEEL)]),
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
                print("INVALID  %-34s %-14s suite did not run" % (tag, suite))
                for l in run_error[:1]:
                    print("         " + l[:170])
                invalid += 1
            elif named:
                print("CAUGHT   %-34s %-14s %d PASS / %d FAIL -- %s"
                      % (tag, suite, len(passes), len(fails), named[0][:110]))
                caught += 1
            else:
                print("SURVIVED %-34s %-14s %d PASS / %d FAIL (no FAIL naming %r)"
                      % (tag, suite, len(passes), len(fails), needle))
                if fails:
                    print("         " + fails[0][:170])
                survived += 1
    total = len(MUTANTS)
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (caught == total and survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
