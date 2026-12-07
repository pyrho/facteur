#!/usr/bin/env python3
"""mutate-goldgraphgeom.py -- prove tools/harness/goldgraphgeom.lua is not vacuous.

-- anchors: UI/GoldGraph.lua: GoldGraph.RowLayout, GoldGraph.UIScale

QM-073 (the bar row is laid out in DEVICE pixels). Seven mutants, one broken tree
each, one suite run. The card names five; two more guard the contracts QM-072
left behind:

  A  the row is planned in UI units again (RowLayout is fed scale 1)
       -> must FAIL: at 0.64 the drawn bars stop being whole device pixels and
          the gaps alternate 1 / 2 -- the player's original screenshot.
  B  the row's slack is added to the LAST bar instead of the group
       -> must FAIL: one bar is a pixel wider than its neighbours.
  C  GAP_DEV = 0 (bars touch)
       -> must FAIL: every gap reads 0, not 1.
  C2 GAP_DEV = 2
       -> must FAIL: every gap reads 2, not 1.
  D  the row is flush-left instead of centred (startDev = 0)
       -> must FAIL: the centring assertion.
  E  the bar keeps the whole pitch (the gap is not subtracted)
       -> must FAIL: gap 0 and width = pitch.
  F  (goldprojection.lua) the projection's start is re-derived from the pitch
     instead of read from the layout -- QM-072's contract
       -> must FAIL: x0 drifts off the newest measured bar's centre.
  G  hit.__slot carries the BAR's width instead of the pitch
       -> must FAIL: a hover outline would frame a bar + no gap, and the
          projection would be drawn on a pitch the bars were not drawn on.

Run:  python tools/harness/mutate-goldgraphgeom.py
CAUGHT   = the run printed a real `FAIL  ` line.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), e.g. a load error -- not a catch,
           whatever the exit code says.
"""
import os
import shutil
import subprocess
import sys

# Paths default to the repo but every one can be pointed elsewhere
# (QM_SRC / QM_HARNESS / QM_MUT) so the sweep runs against a FROZEN copy of the
# tree -- a sibling worker writing src/ mid-sweep turns a real catch into noise.
REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-geom")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

U = "UI/GoldGraph.lua"

# tag, suite, [(file, exact old text, new text)]
MUTANTS = [
    ("A-ui-unit-floor", "goldgraphgeom.lua", [
        # QM-089 gave RowLayout a bucket count (the PROJ domain) instead of the
        # raw bar count; the UI-unit argument is still the one this mutant breaks.
        (U, "    local L = GoldGraph.RowLayout((model.domain and model.domain.buckets) or n, GoldGraph.UIScale())",
            "    local L = GoldGraph.RowLayout((model.domain and model.domain.buckets) or n, 1)"),
    ]),
    ("B-slack-on-the-last-bar-only", "goldgraphgeom.lua", [
        (U, "        hit:SetSize(L.barW, PLOT_H)",
            "        hit:SetSize(L.barW + (i == n and (L.plotDev - L.extentDev) * L.devUi or 0), PLOT_H)"),
    ]),
    ("C-gap-zero", "goldgraphgeom.lua", [
        (U, "local SLOT_MIN, SLOT_MAX, GAP_DEV = 3, 16, 1",
            "local SLOT_MIN, SLOT_MAX, GAP_DEV = 3, 16, 0"),
    ]),
    ("C2-gap-two", "goldgraphgeom.lua", [
        (U, "local SLOT_MIN, SLOT_MAX, GAP_DEV = 3, 16, 1",
            "local SLOT_MIN, SLOT_MAX, GAP_DEV = 3, 16, 2"),
    ]),
    ("D-flush-left", "goldgraphgeom.lua", [
        (U, "        usedDev = n * slotDev, extentDev = extent, startDev = math.floor(slack / 2),",
            "        usedDev = n * slotDev, extentDev = extent, startDev = 0,"),
    ]),
    ("E-bar-keeps-the-whole-pitch", "goldgraphgeom.lua", [
        (U, "    local barDev = slotDev - gapDev\n",
            "    local barDev = slotDev\n"),
    ]),
    ("F-projection-start-re-derived", "goldprojection.lua", [
        (U, "    local x0 = (startDev + (index - 1) * slotDev) * devUi + (barDev * devUi) / 2",
            "    local x0 = (index - 1) * pitch + (pitch - 1) / 2"),
    ]),
    ("G-__slot-carries-the-bar", "goldgraphgeom.lua", [
        (U, "        hit.__slot = L.pitch\n        hit.__barW = L.barW",
            "        hit.__slot = L.barW\n        hit.__barW = L.barW"),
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
            for l in fails[:4]:
                print("         " + l[:170])
        else:
            survived += 1
            print("SURVIVED %-42s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
