#!/usr/bin/env python3
"""mutate-qm110.py -- prove the y-axis gutter rule is a rule, not a coincidence.

QM-110: the gold chart's y-axis labels live LEFT of the plot, so nothing but their
own box keeps them on the page. DrawAxis now measures every label it is about to
show (the marks and both end labels) on a hidden probe, feeds the INK widths to
`GoldGraph.AxisBoxWidth` (widest, clamped to PLOT_L - AXIS_GUTTER = 64) and gives
that ONE width to every shown label, right-anchored at the plot's left minus
AXIS_GUTTER. goldprojection.lua block [31] reads the rects back and must print a
real `FAIL  <check name>` line that names the check below.

  M1  box back to a fixed 60
      -> the marks stop wearing the measured width (kills "ONE measured width")
  M2  a mark anchored LEFT of the plot (LEFT/LEFT instead of RIGHT/LEFT)
      -> the box leaves its gutter and runs into the plot (kills the edge rule)
  M3  width measured at one scale only: the first draw's width is cached on S
      -> the UI_SCALE_CHANGED repaint at 0.7 keeps the 1.0 width and clips
  M4  max/min labels left outside the rule: no explicit width (auto box) while
      the marks keep the measured one
      -> the bottom end ("9g") is narrower than the shared box (kills the wide fixture)

Run:  python tools/harness/mutate-qm110.py [tag ...]
CAUGHT   = the run printed real `FAIL  ` lines naming EVERY expected check.
SURVIVED = PASS lines and no FAIL naming one of them.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (the sweep fails on
           invalid > 0), never a skip.
Env: QM_SRC (the addon dir to copy), QM_MUT (scratch root), QM_REPO, QM_HARNESS.
-- anchors: UI/GoldGraph.lua: DrawAxis, AxisBoxWidth, AXIS_GUTTER
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm110"), "qm110")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

GG = "UI/GoldGraph.lua"

# The literals each mutant replaces (each must occur exactly once in its file).
MARK_WIDTH = ("        fs:SetWidth(boxW)\n"
              "        fs:ClearAllPoints()")
MARK_ANCHOR = 'fs:SetPoint("RIGHT", S.plot, "BOTTOMLEFT", -AXIS_GUTTER, y)'
BOX_W = "    local boxW = GoldGraph.AxisBoxWidth(widths)"
END_WIDTH = ("    S.maxFS:SetWidth(boxW)\n"
             "    S.minFS:SetWidth(boxW)")

# The check names block [31] prints (a substring of the FAIL line is enough).
EDGE = "[31] @1.0 ext=off: every gutter label ends at plotLeft - AXIS_GUTTER and starts on the page"
WIDTH = "[31] @1.0 ext=off: every gutter label wears the ONE measured width"
WIDE = "[31] @1.0 wide: every gutter label wears the ONE measured width"
REPAINT = "[31] 1.0 -> 0.7 repaint: every gutter label wears the ONE measured width"

# (tag, what, file, old, new, needles that must appear in FAIL lines)
MUTANTS = [
    ("M1", "the marks' box is a fixed 60 again (no measured width)", GG, MARK_WIDTH,
     "        fs:SetWidth(60)\n"
     "        fs:ClearAllPoints()", (WIDTH,)),
    ("M2", "a mark is anchored LEFT of the plot (LEFT/LEFT), outside its gutter", GG, MARK_ANCHOR,
     'fs:SetPoint("LEFT", S.plot, "LEFT", -AXIS_GUTTER, y)', (EDGE,)),
    ("M3", "the width is measured once (first draw wins) and reused at every scale", GG, BOX_W,
     "    S.cachedBoxW = S.cachedBoxW or GoldGraph.AxisBoxWidth(widths)\n"
     "    local boxW = S.cachedBoxW", (REPAINT,)),
    ("M4", "max/min labels get no explicit width while the marks keep the measured one", GG, END_WIDTH,
     "    -- (mutant: the end labels keep their auto box)", (WIDE,)),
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
    return proc.stdout + proc.stderr


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, rel, old, new, needles in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root, "goldprojection.lua")
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = {needle: [l for l in fails if needle in l] for needle in needles}
        missing = [needle for needle in needles if not named[needle]]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif not missing:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails),
                     " | ".join(named[n][0][:110] for n in needles)))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %s)"
                  % (tag, what, len(passes), len(fails), repr(missing)))
            for l in fails[:2]:
                print("         " + l[:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
