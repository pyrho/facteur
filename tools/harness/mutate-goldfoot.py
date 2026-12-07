#!/usr/bin/env python3
"""mutate-goldfoot.py -- prove tools/harness/goldfoot.lua is not vacuous.

-- anchors: UI/GoldGraph.lua: GoldGraph.FootPlan, GoldGraph.FootInk,
--                            GoldGraph.Relayout, FootBox, FootString

QM-076 (the gold page's foot band). The card names six mutants; each one breaks a
different acceptance:

  A  FOOT_H back to a literal 24 (the constant the card deletes)
       -> must FAIL: [1] compares FOOT_H with the sum of the measured rows.
  B  the band back to 7 physical px (the size the player could not read)
       -> must FAIL: [2] wants 8 physical px stated and >= 8+2 device px boxed.
  C  a muted ink that answers < 4.5:1 on the page ground
       -> must FAIL: [3] computes the ratio from the two colours.
  D  the projection sharing the stats' row even when the widths collide
       -> must FAIL: [4]'s stacked fixture (and [1]'s non-overlap rule).
  E  the stats' row sitting ON the frame's bottom edge (the reported clipping)
       -> must FAIL: [1]'s ">= 1 device px of clearance at the bottom".
  H  (QM-114) the dash legend printed with no dash on the plot
       -> must FAIL: [1]'s "no dash, no legend" and [8]'s legend-absent check.
  I  (QM-114) a name string 200+ UI wide in a 180-unit column
       -> must FAIL: [8]'s "every row's four columns fit their widths".
  (A/D/E were re-aimed by QM-114: the footnote row is gone, the band is one line.)
  F  UI_SCALE_CHANGED not re-planning the band (the band stays at the old scale)
       -> must FAIL: [5] fires the real event and wants a new height.

Run:  python tools/harness/mutate-goldfoot.py
CAUGHT   = the run printed a real `FAIL  ` line.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), e.g. a load error.
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-foot")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

U = "UI/GoldGraph.lua"

MUTANTS = [
    # (a) the literal the card deletes
    ("A-foot-h-literal-24", "goldfoot.lua", [
        (U, "    local footH = FOOT_PAD + rowA + FOOT_PAD",
            "    local footH = 24"),
    ]),
    # (b) the size the player could not read
    ("B-band-back-to-7px", "goldfoot.lua", [
        (U, "local FOOT_PX = 8                     -- body: the foot is read at 8, not meta-7",
            "local FOOT_PX = 7                     -- body: the foot is read at 8, not meta-7"),
    ]),
    # (c) a muted step that fails 4.5:1 chosen by EYE instead of by the number:
    #     the band wears a dim grey the rule itself would have rejected
    ("C-ink-below-4.5", "goldfoot.lua", [
        (U, "    local ink, ratio, step = GoldGraph.FootInk(C.bg)",
            '    local ink, ratio, step = { 0.33, 0.34, 0.36, 1.00 }, 2.6, "textMuted"'),
    ]),
    # (d) sharing the row when the widths collide
    ("D-row-shared-anyway", "goldfoot.lua", [
        (U, "    local stacked = projSet > 0 and need > budget",
            "    local stacked = false"),
    ]),
    # (e) the stats' row sitting ON the frame's bottom edge (the reported bug:
    #     QM-114 re-aimed this from the deleted note row)
    ("E-stats-on-the-edge", "goldfoot.lua", [
        (U, "    local statsY, projY = FOOT_PAD, FOOT_PAD",
            "    local statsY, projY = 0, FOOT_PAD"),
    ]),
    # (h) QM-114: the legend is decided by the data -- take GAP_NOTE out of its
    #     condition and it prints on a plot with no dash on it
    ("H-legend-without-a-dash", "goldfoot.lua", [
        (U, "    if dashes > 0 then\n        S.legend:SetText(GoldGraph.GAP_NOTE)",
            "    if true then\n        S.legend:SetText(GoldGraph.GAP_NOTE)"),
    ]),
    # (i) QM-114: a name that outgrows its 180-unit column (a 200-UI string)
    ("I-name-overflows-its-column", "goldfoot.lua", [
        (U, "            r.name:SetText(row.name)\n",
            "            r.name:SetText(row.name .. (\"Q\"):rep(30))\n"),
    ]),
    # (f) a scale change that does not re-plan the band: the plan runs at build
    #     only, so FOOT_H keeps the old scale's rows for ever
    ("F-no-replan-on-scale", "goldfoot.lua", [
        (U, "        GoldGraph.Relayout(true)\n"
            "        if S.frame and S.frame:IsShown() then pcall(GoldGraph.Draw) end",
            "        if S.frame and S.frame:IsShown() then pcall(GoldGraph.Draw) end"),
        (U, "    GoldGraph.Relayout(false)",
            "    -- QM-076 mutant: the band is never re-planned after a sentence changes"),
    ]),
    # (g) the ink order reversed: textMuted tried before textDim, so the band
    #     wears the dimmer of two steps that both pass -- the rule's own point
    ("G-ink-order-reversed", "goldfoot.lua", [
        (U, '    local steps = { { C.textDim, "textDim" }, { C.textMuted, "textMuted" } }',
            '    local steps = { { C.textMuted, "textMuted" }, { C.textDim, "textDim" } }'),
    ]),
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
    return proc.stdout + proc.stderr


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, suite, edits in MUTANTS:
        root = fresh_copy(tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("APPLY FAILED %-42s (pattern gone from %s)" % (tag, rel))
                ok = False
                break
        if not ok:
            invalid += 1
            continue
        out = run_node(root, suite)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines if l.startswith("RUN error") or "LOAD FAILED" in l
                     or l.startswith("SYNTAX") or "load error" in l]
        if not passes and not fails:
            print("INVALID  %-42s suite did not run (%d output lines)" % (tag, len(lines)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        if fails:
            caught += 1
            print("CAUGHT   %-42s %d PASS / %d FAIL" % (tag, len(passes), len(fails)))
            for l in fails[:3]:
                print("         " + l[:170])
        else:
            survived += 1
            print("SURVIVED %-42s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
