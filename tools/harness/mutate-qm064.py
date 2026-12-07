#!/usr/bin/env python3
"""mutate-qm064.py -- prove the QM-064 suites are not vacuous.

-- anchors: UI/GoldGraph.lua: GoldGraph.TipText, GoldGraph.Scale
-- anchors: UI/Main.lua: MARK_PHYS

QM-064 (readable ramp, a hover that keeps its hue, a visible header badge).
Five mutants, one broken tree each, one suite run. They are the five the card
names, in the card's own words:

  A  hover back to WHITE (the band repainted C.text, QM-058's behaviour)
        -> must FAIL: goldcontrast [2] sees a (1,1,1) band / a hue that left.
  B  the tooltip fed the HOVER colour instead of the base one
        -> must FAIL: goldcontrast [3] -- the chip no longer equals its band.
  C  the ramp back to {0, .20, .38, .54, .68} (QM-058's white-mixed ladder)
        -> must FAIL: goldcontrast [1] -- wrong ladder AND < 22% apart.
  D  separators only at the ramp RESTART (QM-058's single hairline)
        -> must FAIL: goldcontrast [4] -- 3 bands, 0 separators.
  E  a 16-UI-UNIT mark (10 device px at uiScale 0.64)
        -> must FAIL: media [7] -- physical size < 16 at 0.64.

Run:  python tools/harness/mutate-qm064.py
CAUGHT   = the run printed a real `FAIL  ` line.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), e.g. a load error -- not a catch,
           whatever the exit code says.
"""
import os
import shutil
import subprocess
import sys

REPO = "C:/Users/black/wow-addons/quartermaster"
HARNESS = REPO + "/tools/harness"
SRC = REPO + "/src/Facteur"
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

U = "UI/GoldGraph.lua"
M = "UI/Main.lua"

# tag, suite, [(file, exact old text, new text)]
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("A-hover-back-to-white", "goldcontrast", [
        (U, "if seg.shown then ns.PaintTex(seg.tex, GoldGraph.HoverCol(seg.col), seg.alpha) end",
            "if seg.shown then ns.PaintTex(seg.tex, C.text, seg.alpha) end"),
    ]),
    ("B-tooltip-fed-the-hover-colour", "goldcontrast", [
        (U, "        row.col, row.alpha = GoldGraph.SegColor(i, at[row.name], model.now, model.span)",
            "        local baseCol, baseAlpha = GoldGraph.SegColor(i, at[row.name], model.now, model.span)\n"
            "        row.col, row.alpha = GoldGraph.HoverCol(baseCol), baseAlpha"),
    ]),
    ("C-ramp-back-to-white-mixed-steps", "goldcontrast", [
        (U, "GoldGraph.RAMP_TINT = { 0.00, 0.22, 0.44, 0.64, 0.82 }",
            "GoldGraph.RAMP_TINT = { 0.00, 0.20, 0.38, 0.54, 0.68 }"),
    ]),
    ("D-separators-only-at-the-restart", "goldcontrast", [
        (U, "                if bands > 1 then",
            "                if bands > GoldGraph.RAMP_STEPS then"),
    ]),
    ("E-a-16-ui-unit-mark", "media", [
        (M, "    local markPx = math.ceil(Main.PhysPx(MARK_PHYS) - 1e-9)",
            "    local markPx = 16"),
    ]),
]


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite + ".lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace",
    )
    return proc.stdout + proc.stderr


def fresh_copy(tag):
    dst = MUT + "/qm064-" + tag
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
    for tag, suite, edits in MUTANTS:
        root = fresh_copy(tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("APPLY FAILED %-40s (pattern gone from %s)" % (tag, rel))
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
            print("INVALID  %-40s suite did not run (%d output lines)" % (tag, len(lines)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        if fails:
            caught += 1
            print("CAUGHT   %-40s %d PASS / %d FAIL" % (tag, len(passes), len(fails)))
            for l in fails[:4]:
                print("         " + l[:170])
        else:
            survived += 1
            print("SURVIVED %-40s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
