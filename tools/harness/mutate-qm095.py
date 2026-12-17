#!/usr/bin/env python3
"""mutate-qm095.py -- prove a highlighted row keeps its own text, once around the loop.

QM-095, UI/Main.lua: the hover wash left the HIGHLIGHT layer (it painted OVER the
name / reason / hint), every string is fitted to the box it draws in (measured,
whole characters, "..." at the end), and the row's height comes from its two text
lines with the shipped 30 as the floor -- so the hint line never hangs out of the
bottom of the selection wash.

  MA  the hover wash is back on HIGHLIGHT          -> it paints over the text again
  MB  the reason is not fitted, only character-capped -> 228 units in a 200 column
  MC  the selection border hangs off the label     -> the 4 edges stop covering the row
  MD  the row height is the literal 30 again       -> at 0.5 the hint leaves the row
  ME  the chip goes back to the row's centre       -> reason and chip leave the name line
  MF  the icon + border go back to the row's centre -> the icon leaves the name line

QM-218 re-aimed MF's BORDER line: the quality ring is ONE DEVICE pixel a side,
so `row.iconBorder` now anchors at `9 - rim` (not the bare 8). The pair still
mutates together; the expected FAIL is unchanged.

Run:  python tools/harness/mutate-qm095.py
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern was gone.
-- anchors: UI/Main.lua: RowAt, row.hover, row.selBorder, row.hint, Fit, ROW_H, row.chip, row.icon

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
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm095")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

MAIN = "UI/Main.lua"

HOVER = '        local hl = row:CreateTexture(nil, "BACKGROUND", nil, -4)\n'

REASON = ('    widget.reason:SetText(Fit(widget.reason, '
          'Truncate(tostring(r.reason or ""), 36), REASON_W))\n')

BORDER = ('        row.selBorder = AddBorder(row, C.accent, Pixel(row))\n'
          '        for _, edge in ipairs(row.selBorder) do edge:Hide() end\n')

HINT_HIDE = '        row.hint:Hide()\n'

HEIGHT = '    local h = (mine > ROW_H) and mine or ROW_H\n'

CHIP = '    row.chip:SetPoint("RIGHT", row, "RIGHT", -10, rowH / 2 - topPad - labelBox / 2)\n'

ICON = '    row.icon:SetPoint("LEFT", row, "LEFT", 9, rowH / 2 - topPad - labelBox / 2)\n'
BORDER_IC = '    row.iconBorder:SetPoint("LEFT", row, "LEFT", 9 - rim, rowH / 2 - topPad - labelBox / 2)\n'

G_WASH ="no texture on HIGHLIGHT covers a row or a chip"
G_REASON = "every reason fits its column or ends in ..."
G_BORDER = "the selection wash and its 4 edges cover exactly the row"
# QM-205: QM-199 (fa39480) rewrote ux1 [17] into "[17] at 0.5 every hint stays
# inside its row and names no retired floor" -- the same measurement under a new
# sentence, because the retired floor hint was the only thing that could push a
# row's hint out of the row. The old string never appears, so an intact guard
# read as SURVIVED. Track the label; never relax the check.
G_HINT = "every hint stays inside its row"
G_LINE = "ride the name line"

# (tag, [(file, old, new), ...], [(suite, needle-that-must-appear-in-a-FAIL), ...])
MUTANTS = [
    ("MA-the-hover-wash-is-back-on-HIGHLIGHT", [
        (MAIN, HOVER, '        local hl = row:CreateTexture(nil, "HIGHLIGHT")   -- MUTANT MA\n'),
    ], [("ux1.lua", G_WASH)]),
    ("MB-the-fit-drops-the-ellipsis", [
        (MAIN, REASON,
         '    widget.reason:SetText(Truncate(tostring(r.reason or ""), 36))   -- MUTANT MB\n'),
    ], [("ux1.lua", G_REASON)]),
    ("MC-the-selection-border-anchors-to-the-label", [
        (MAIN, BORDER, '        -- MUTANT MC: the border is built after the label exists\n'),
        (MAIN, HINT_HIDE,
         '        row.hint:Hide()\n'
         '        row.selBorder = AddBorder(row.label, C.accent, Pixel(row))   -- MUTANT MC\n'
         '        for _, edge in ipairs(row.selBorder) do edge:Hide() end\n'),
    ], [("ux1.lua", G_BORDER)]),
    ("MD-the-row-height-is-a-literal-again", [
        (MAIN, HEIGHT, '    local h = ROW_H   -- MUTANT MD\n'),
    ], [("ux1.lua", G_HINT)]),
    ("ME-the-chip-goes-back-to-the-row-centre", [
        (MAIN, CHIP, '    row.chip:SetPoint("RIGHT", row, "RIGHT", -10, 0)   -- MUTANT ME\n'),
    ], [("ux1.lua", G_LINE)]),
    ("MF-the-icon-goes-back-to-the-row-centre", [
        (MAIN, ICON, '    row.icon:SetPoint("LEFT", row, "LEFT", 9, 0)   -- MUTANT MF\n'),
        (MAIN, BORDER_IC, '    row.iconBorder:SetPoint("LEFT", row, "LEFT", 8, 0)   -- MUTANT MF\n'),
    ], [("ux1.lua", G_LINE)]),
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
                print("INVALID  %-44s pattern gone from %s" % (tag, rel))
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
                print("INVALID  %-44s %-14s suite did not run" % (tag, suite))
                for l in run_error[:1]:
                    print("         " + l[:170])
                invalid += 1
            elif named:
                print("CAUGHT   %-44s %-14s %d PASS / %d FAIL -- %s"
                      % (tag, suite, len(passes), len(fails), named[0][:110]))
                caught += 1
            else:
                print("SURVIVED %-44s %-14s %d PASS / %d FAIL (no FAIL naming %r)"
                      % (tag, suite, len(passes), len(fails), needle))
                if fails:
                    print("         " + fails[0][:170])
                survived += 1
    total = len(MUTANTS)
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (caught == total and survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
