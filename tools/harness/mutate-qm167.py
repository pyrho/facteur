#!/usr/bin/env python3
"""mutate-qm167.py -- the two QM-167 guards that still pin code the card left in
place: the volume bar's WHITE ink and the lone scan's DOT.

QM-171 replaced QM-167's polyline rasteriser with a Catmull-Rom spline, so the
four mutants that aimed at the polyline's columns/segments (a skipped vertex, a
segment across a hole, the single-pair draw, the flat rule) no longer match any
line: the behaviour they pinned is gone, and QM-171's own script
(mutate-qm171.py: MA the curve misses a vertex, MB the curve crosses a hole, plus
MC/MD/ME on the walk) guards the behaviour that replaced it. What is left here is
the ink and the dot, which this card did not touch.

  ME  the volume bars wear the line's accent instead of the white ramp step
  MF  a lone scan's dot is hidden (one scan draws the bar but no point)

Run:  python3 tools/harness/mutate-qm167.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Auction.lua: LayoutRow, BAR_ALPHA
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm167"), "qm167")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

PANEL = "UI/Auction.lua"
SUITE = "ahpanel.lua"

# The VOLUME bar's ink: the white ramp step, never the accent.
BAR_INK = "                    ns.PaintTex(bar, C.text, BAR_ALPHA)"
# The lone scan's point.
DOT = ("                    ns.PaintTex(dot, C.accent, 1)\n"
       "                    dot:Show()")

# (tag, what, old, new, the check the suite must FAIL on)
MUTANTS = [
    ("ME", "the volume bars wear the line's accent, not the white ramp step",
     BAR_INK, "                    ns.PaintTex(bar, C.accent, BAR_ALPHA)",
     "[10] (b) ...the bars are white at .55 and the line is the accent token"),
    ("MF", "a lone scan's dot is hidden (the bar draws, the point does not)",
     DOT,
     ("                    ns.PaintTex(dot, C.accent, 1)\n"
      "                    dot:Hide()"),
     "[10] (e) a one-scan window draws its BAR and its DOT"),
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
