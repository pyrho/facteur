#!/usr/bin/env python3
"""mutate-goldaxis.py -- prove tools/harness/goldaxis.lua is not vacuous.

-- anchors: UI/GoldGraph.lua: GoldGraph.AxisMarks, GoldGraph.AxisSpan, DrawAxis

QM-074 (the gold page's graded y-axis). The card names six mutants; three more
guard the rules this card had to decide on its own:

  A  equal divisions of the span instead of round 10g (step = span / 8)
       -> must FAIL: the labels stop being gold values and 0..30g draws 7.
  B  a mark drawn at the ceiling (AxisSpan stops being strictly inside)
       -> must FAIL: 0..90g draws a 9th label, on top of the 90g axis label.
  C  2-px hairlines (SetSize height 2 instead of one device px)
       -> must FAIL: the hairline is not 1 device px at any scale.
  D  gridlines drawn in ARTWORK (over the bars' class, not under them)
       -> must FAIL: the layer/sublevel assertion in [5].
  E  a new texture per redraw (the pool is bypassed)
       -> must FAIL: [6] sees the page's texture count grow on a range change.
  F  10g kept on a 900g span (the <= 8 cap and the step-up both removed)
       -> must FAIL: 89 marks, 1 px apart, and [1]/[4] say so.
  G  the mark label sized body (8) instead of meta (7 physical px)
       -> must FAIL: acceptance 4's "every label is 7 physical px".
  H  the tiny-span step-DOWN removed (10g kept)
       -> must FAIL: a 0.87g span chooses 10g and labels nothing.
  I  the ends' own text not protected (a mark repeats the ceiling's label)
       -> must FAIL: the 21g44s..22g21s MIN span prints "22g" twice.
  J  (QM-113) the label anchored to the plot's LEFT (vertical MIDDLE) instead
     of BOTTOMLEFT, while its y stays a distance from the plot's BOTTOM
       -> must FAIL: the RESOLVED row check. The old check compared pt[5] to
          mp[5] -- the same number in both -- and would have SURVIVED this.

Run:  python tools/harness/mutate-goldaxis.py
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
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-axis")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

U = "UI/GoldGraph.lua"

MUTANTS = [
    ("A-equal-divisions", "goldaxis.lua", [
        (U, "    else\n        step, count = GOLD_STEP, baseCount\n    end",
            "    else\n        step, count = span / 8, 8\n    end"),
    ]),
    ("B-mark-at-the-ceiling", "goldaxis.lua", [
        (U, "    local k1 = math.ceil(ceiling / step) - 1",
            "    local k1 = math.floor(ceiling / step + 1e-9)"),
        (U, "    while k1 * step >= ceiling do k1 = k1 - 1 end",
            "    while k1 * step > ceiling do k1 = k1 - 1 end"),
    ]),
    ("C-two-px-hairlines", "goldaxis.lua", [
        (U, "        tex:SetSize(L.plotDev * L.devUi, L.devUi)",
            "        tex:SetSize(L.plotDev * L.devUi, 2)"),
    ]),
    ("D-grid-over-the-bars", "goldaxis.lua", [
        (U, '        local tex = Solid(S.plot, "BACKGROUND", 0, C.text, nil, "FacteurGoldAxisMark" .. i)',
            '        local tex = Solid(S.plot, "ARTWORK", 1, C.text, nil, "FacteurGoldAxisMark" .. i)'),
    ]),
    ("E-new-texture-per-redraw", "goldaxis.lua", [
        (U, "        local tex = pool[shown]\n        tex:ClearAllPoints()",
            "        local tex = Solid(S.plot, \"BACKGROUND\", 0, C.text)\n        tex:ClearAllPoints()"),
    ]),
    ("F-ten-g-on-a-900g-span", "goldaxis.lua", [
        (U, "    if baseCount > AXIS_MAX_MARKS then", "    if false then"),
        (U, "        if count <= AXIS_MAX_MARKS and not tight then break end",
            "        if not tight then break end"),
    ]),
    ("G-label-sized-body", "goldaxis.lua", [
        (U, '        local fs = FS(f, "GameFontNormalSmall", "meta", "FacteurGoldAxisLabel" .. i)',
            '        local fs = FS(f, "GameFontNormalSmall", "body", "FacteurGoldAxisLabel" .. i)'),
    ]),
    ("H-no-step-down", "goldaxis.lua", [
        (U, "    elseif span < 3 * GOLD_STEP then", "    elseif false then"),
    ]),
    ("I-prints-the-ends-text", "goldaxis.lua", [
        (U, "        if text ~= endFloor and text ~= endCeil and #keep < #pool and #keep < #labels then",
            "        if shown < #pool and shown < #labels then"),
    ]),
    # QM-113: the exact shape 0.28.2 shipped -- the label's y is a distance from
    # the plot's BOTTOM but the relative point is the plot's LEFT (its vertical
    # MIDDLE), so the client resolves the number PLOT_H / 2 above its gridline.
    # An offsets-only check (pt[5] vs mp[5]) passes this; the resolver must fail it.
    ("J-label-on-the-plot-middle", "goldaxis.lua", [
        (U, '        fs:SetPoint("RIGHT", S.plot, "BOTTOMLEFT", -AXIS_GUTTER, y)',
            '        fs:SetPoint("RIGHT", S.plot, "LEFT", -AXIS_GUTTER, y)'),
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
