#!/usr/bin/env python3
"""mutate-qm142.py -- prove the AH panel's rows LOST the verdict chip, for real.

QM-142 removed the "AH" chip from every AH-panel row (it repeated what the panel
is) and gave the width it ate back to the name line and the market strip. Every
mutant is ONE literal replacement in a copy of src; tools/harness/ahpanel.lua
must print a real `FAIL  <check name>` line naming the check below.

  MA  the chip frame DRAWN AGAIN on the row (a Button with an "AH" label)
  MB  a left-click on the row writes a verdict again (the chip's old click)
  MC  the width need still counts the chip's 40 units
  MD  (RETIRED, QM-174: the strip it anchored no longer exists)

Run:  python tools/harness/mutate-qm142.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.
-- anchors: UI/Auction.lua: RowAt, RowNeed, LayoutRow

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

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm142"), "qm142")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

UI = "UI/Auction.lua"

# The chip, drawn again exactly as QM-142 deleted it (a Button on the row whose
# label carries the verdict tag), inserted where it used to live.
ROW_ICON = ('    row.icon = row:CreateTexture(nil, "ARTWORK")\n'
            '    row.icon:SetSize(16, 16)                        -- anchored by LayoutRow (QM-120)\n'
            '    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)')
CHIP_BLOCK = ROW_ICON + ('\n'
            '    local chip = CreateFrame("Button", nil, row)\n'
            '    chip:SetSize(40, 16)\n'
            '    chip.label = FS(chip, "GameFontNormalSmall", "meta")\n'
            '    chip.label:SetPoint("CENTER", chip, "CENTER", 0, 0)\n'
            '    chip.label:SetText("|cff6bd999AH|r")\n'
            '    row.chip = chip')

# The row's own click, with the chip's left-click action restored: any click that
# is not the right button recategorizes the row.
ROW_CLICK = ('    row:SetScript("OnClick", function(self, button)\n'
             '        if button == "RightButton" then\n'
             '            return Panel:KeepRow(self)\n'
             '        end\n'
             "        -- QM-164: the left release is this row's ONE sell press.\n"
             '        if button == "LeftButton" then\n'
             '            return Panel:SellRow(self)\n'
             '        end\n'
             '    end)')
ROW_CLICK_MUT = ('    row:SetScript("OnClick", function(self, button)\n'
                 '        if button == "RightButton" then\n'
                 '            return Panel:KeepRow(self)\n'
                 '        end\n'
                 "        -- QM-164: the left release is this row's ONE sell press.\n"
                 '        if button == "LeftButton" then\n'
                 '            return Panel:KeepRow(self)   -- MUTANT MB: the chip\'s old click\n'
                 '        end\n'
                 '    end)')

NEED = '    local label = 33 + Ink(row.label) + ROW_INSET'
NEED_MUT = '    local label = 33 + Ink(row.label) + ROW_INSET + 40'

STRIP = '        row.strip:SetPoint("RIGHT", row, "RIGHT", -ROW_INSET, 0)'
STRIP_MUT = '        row.strip:SetPoint("RIGHT", row, "RIGHT", -(ROW_INSET + STRIP_GAP), 0)'

MUTANTS = [
    ("MA", "the chip frame drawn again on the row (a Button reading AH)", UI, ROW_ICON,
     CHIP_BLOCK, "no row carries a verdict chip"),
    ("MB", "a left-click on the row writes a verdict again (the chip's old click)", UI, ROW_CLICK,
     ROW_CLICK_MUT, "a left-click on the row writes no verdict"),
    ("MC", "the width need still counts the chip's 40 units", UI, NEED,
     NEED_MUT, "the width need shrank by exactly the chip's old share"),
    # QM-174: MD (the strip anchored where the chip left it) RETIRED -- the strip
    # it anchored is gone with the market view, so there is nothing to mutate.
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, old, new):
    """Replace `old` by `new` ONCE; False when `old` is not there exactly once."""
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8", newline="") as fh:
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
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, rel, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once" % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root, "ahpanel.lua")
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif named:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails), named[0][:140]))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %r)"
                  % (tag, what, len(passes), len(fails), needle))
            if fails:
                print("         " + fails[0][:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
