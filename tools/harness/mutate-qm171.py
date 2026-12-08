#!/usr/bin/env python3
"""mutate-qm171.py -- prove the AH panel's trend strip draws the median line as a
Catmull-Rom SPLINE through the real scans: interpolating (every vertex inside
1 px), smooth (1 px steps), and broken at a hole.

QM-171, UI/Auction.lua: each adjacent pair of samples is its own spline run
(tension CR_TENSION = 0.5, phantom ends reflected so a 2-sample run is the exact
chord), rasterised by sampling once per physical column and walking the rise one
pixel at a time, clipped to the strip's 1..cap rows. A scan with no sample ends
the run (the QM-043/QM-154 hole rule). The guards are tools/harness/ahpanel.lua's
block [10] (a)/(b)/(c)/(d) checks.

  MA  the spline is a FITTED curve (a uniform B-spline: it approximates instead
      of interpolating), so it never reaches the median vertices
  MB  a hole is bridged: the run continues through the gap (invented median)
  MC  the walk emits one pixel per column (the QM-167 stair is back)
  MD  the walk stops one column short of each right vertex (the curve misses the
      scan it is interpolating)
  ME  the pixel pool is capped at 1, so a segment draws a single pixel

Run:  python3 tools/harness/mutate-qm171.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Auction.lua: CatmullRom, SplineRun, SEG_PX_MAX, LayoutRow
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm171"), "qm171")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

PANEL = "UI/Auction.lua"
SUITE = "ahpanel.lua"

# The spline itself -- the two Hermite halves in one expression pair.
CR = ("    return (2 * t3 - 3 * t2 + 1) * p1 + (t3 - 2 * t2 + t) * m1\n"
      "        + (-2 * t3 + 3 * t2) * p2 + (t3 - t2) * m2")
# The hole guard: a nil sample ENDS the run.
HOLE = ("                if y then\n"
        "                    run[#run + 1] = i\n"
        "                elseif #run > 0 then")
# The per-column walk: `steps` is the column's rise, walked one pixel at a time.
STEPS = "            local steps = (dy < 0) and -dy or dy"
# The column loop: the right vertex (xb) belongs to the next segment.
COLS = "        for x = xa + 1, xb do"
# The pixel pool's cap.
CAP = "local SEG_PX_MAX = 48"

# (tag, what, old, new, the check the suite must FAIL on)
MUTANTS = [
    ("MA", "the spline FITS instead of interpolating (a B-spline misses the medians)",
     CR,
     ("    return ((1 - t) * (1 - t) * (1 - t) * p0 + (3 * t3 - 6 * t2 + 4) * p1\n"
      "        + (-3 * t3 + 3 * t2 + 3 * t + 1) * p2 + t3 * p3) / 6"),
     "[10] (a) QM-171 a peak's spline still touches the median at the top (within 1 px)"),
    ("MB", "a hole is bridged (the run continues through the gap on an invented median)",
     HOLE,
     ("                if y or (#run > 0 and i <= n) then\n"
      "                    ph[i] = y or ph[run[#run]]\n"
      "                    run[#run + 1] = i\n"
      "                elseif #run > 0 then"),
     "[10] (c) a hole breaks the line and it RESUMES past it (pairs 1 and 4 only)"),
    ("MC", "the walk emits one pixel per column (the QM-167 stair is back)",
     STEPS, "            local steps = 1",
     "[10] (b) QM-171 the drawn curve steps 1 px at a time (no stair)"),
    ("MD", "the walk stops one column short, so the curve misses the vertex it interpolates",
     COLS, "        for x = xa + 1, xb - 1 do",
     "[10] (d) QM-171 ...and it starts and ends ON the two medians"),
    ("ME", "the pixel pool is capped at 1 (a segment draws a single pixel)",
     CAP, "local SEG_PX_MAX = 1",
     "[10] (a) QM-171 the spline's pixels follow the curve (literal walk, 1->7->12)"),
]


def fresh(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    root = dst + "/src"
    shutil.copytree(SRC, root)
    return root


def apply(path, old, new):
    """Replace `old` by `new` ONCE; False when `old` is not there exactly once."""
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    if text.count(old) != 1:
        return False
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text.replace(old, new, 1))
    return True


def run_node(addon_dir):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua",
         HARNESS + "/" + SUITE],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return proc.stdout + proc.stderr


def counts(out):
    lines = out.splitlines()
    passes = [l for l in lines if l.startswith("PASS")]
    fails = [l for l in lines if l.startswith("FAIL")]
    errors = [l for l in lines
              if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
    return passes, fails, errors


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)

    # ---- the baseline: an unmutated tree must be green, or nothing is scored.
    root = fresh("baseline")
    out = run_node(root)
    passes, fails, errors = counts(out)
    print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
    if not passes or fails or errors:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for l in (fails + errors)[:3]:
            print("         " + l[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        target = os.path.join(root, PANEL)
        if not apply(target, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], PANEL))
            invalid += 1
            continue
        out = run_node(root)
        passes, fails, errors = counts(out)
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in errors[:1]:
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
