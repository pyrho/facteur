#!/usr/bin/env python3
"""mutate-goldcarry.py -- prove tools/harness/goldcarry.lua is not vacuous.

-- anchors: Logic/Gold.lua: Gold.SeriesInfo, SlopePerHour
-- anchors: UI/GoldGraph.lua: GoldGraph.Scale
-- anchors: Logic/Debug.lua: goldgraph

QM-065 (carry the last known gold across a logged-off gap). Six mutants, one
broken tree each, one `goldcarry.lua` run:

  A  the fit eats the CARRIED hours (the series, not the readings, feeds the
     least squares)
        -> must FAIL: the 26-hour fixture answers the carried-flattened slope
           instead of the readings' own least squares.
  B  the chart ignores the carry and draws the SAMPLED ROWS again
        -> must FAIL: 11 hourly slots become 2, and the debug count goes to 0.
           This is the card's mutants (b) and (d) in one: the card's ghost style
           was withdrawn by the worker comment, so "carried drawn as a normal
           stack" is now the CORRECT behaviour and the defect is drawing the
           logged-off hours as nothing at all.
  C  the carry is seeded from a reading OLDER than the window
        -> must FAIL: an eight-day-old value paints the 7d page's first hours.
  D  the carried flag is never set (every bucket claims to be a reading)
        -> must FAIL: carried counts go to 0 and the pre-sample rule breaks.
  E  the /fac debug line loses its carried count
        -> must FAIL: the goldgraph line no longer answers "carried=N of M".
  F  the tooltip stops saying the hour was carried
        -> must FAIL: a carried bar reads exactly like a measured one.

Run:  python tools/harness/mutate-goldcarry.py
CAUGHT   = the run printed a real `FAIL  ` line.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), e.g. a load error -- not a catch.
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

G = "Logic/Gold.lua"
U = "UI/GoldGraph.lua"
D = "Logic/Debug.lua"

DEBUG_FMT = ('    local line = ("samples=%d/%d oldest=%s ago newest=%s ago total=%s | taken=%d '
             'rolled=%d rate=%d combat=%d empty=%d last=%s | window built=%s shown=%s range=%s '
             'bars=%d carried=%d of %d draws=%d | total=sum(per) toons=%d per=%s")')
DEBUG_FMT_OLD = DEBUG_FMT.replace(" bars=%d carried=%d of %d draws=%d ", " bars=%d draws=%d ")
DEBUG_ARGS_NEW = ("            Floor(win.bars), Floor(win.carried), Floor(win.points), Floor(win.draws),")
DEBUG_ARGS_OLD = ("            Floor(win.bars), Floor(win.draws),")

# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("A-fit-eats-the-carried-hours", [
        (G, "    local carried, points = Gold.SeriesInfo(range, now)",
            "    local carried, points, allPoints = Gold.SeriesInfo(range, now)"),
        (G, "    local slope = SlopePerHour(rows)          -- copper per hour",
            "    local slope = SlopePerHour(allPoints or rows)  -- copper per hour"),
    ]),
    ("B-chart-draws-the-sampled-rows-again", [
        (U, "        if okS and type(got) == \"table\" then series = got end",
            "        if okS and type(got) == \"table\" then series = {} end"),
    ]),
    ("C-carry-seeded-from-before-the-window", [
        (G, "    while rows[ri] and HourOf(rows[ri].t) < startT do ri = ri + 1 end",
            "    while rows[ri] and HourOf(rows[ri].t) < startT do carry = rows[ri]; ri = ri + 1 end"),
    ]),
    ("D-carried-flag-never-set", [
        (G, "        t = t, total = tonumber(row.total), carried = carried and true or false,",
            "        t = t, total = tonumber(row.total), carried = false,"),
        (G, "        source = carried and \"carried\" or \"sample\",",
            "        source = \"sample\","),
    ]),
    ("E-debug-line-without-the-carried-count", [
        (D, DEBUG_FMT, DEBUG_FMT_OLD),
        (D, DEBUG_ARGS_NEW, DEBUG_ARGS_OLD),
    ]),
    ("F-tooltip-silent-about-the-carry", [
        (U, "    if bar.carried then\n        more = (\"no sample this hour - carried from %s\")",
            "    if false then\n        more = (\"no sample this hour - carried from %s\")"),
    ]),
]


def run_node(addon_dir):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/goldcarry.lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace",
    )
    return proc.stdout + proc.stderr


def fresh_copy(tag):
    dst = MUT + "/qm065carry-" + tag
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
    for tag, edits in MUTANTS:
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
        out = run_node(root)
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
