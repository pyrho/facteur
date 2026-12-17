#!/usr/bin/env python3
"""mutate-qm230.py -- prove the resize grip's WEDGE and its HOVER cannot be
quietly reverted.

QM-230 replaced QM-197's three dim 1 px hairlines with a solid stepped wedge
(three bars, 2 physical px tall, widths 12 / 8 / 4 rising out of the corner) and
gave it the title band's own hover pair. Two mutants break exactly one promise
each and qm230.lua must print a real `FAIL  <check name>` naming it:

  MA  the glyph goes back to the three 1 px hairlines (widths 14 / 10 / 6,
      stepped 5 px, no pad, one UI unit tall) -- CAUGHT by the geometry pin
  MB  the hover is removed (the old `OnEnter` that only wrote SetAlpha(1),
      which brightens nothing) -- CAUGHT by the alpha pin

The unmutated tree is scored FIRST: a red baseline refuses to score, because
from a red baseline a survivor and a broken check read the same.

Run:  python3 tools/harness/mutate-qm230.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or the pattern is not in the file EXACTLY ONCE.
           An unappliable mutant is a RED, never a skip.
-- anchors: UI/Main.lua: BuildGrip, PhysInt, PaintRows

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

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm230"), "qm230")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

MAIN = "UI/Main.lua"
SUITE = "qm230.lua"

# The wedge's two per-bar derivations (width and lift) plus its placement.
WEDGE = """        local wide = GRIP_PHYS - 2 * GRIP_PAD_PHYS - (i - 1) * GRIP_STEP_PHYS
        local lift = GRIP_PAD_PHYS + (i - 1) * GRIP_STEP_PHYS
        local bar = Solid(grip, "OVERLAY", 1, ink, rest)
        bar:SetPoint("BOTTOMRIGHT", grip, "BOTTOMRIGHT", -PhysInt(GRIP_PAD_PHYS), PhysInt(lift))
        bar:SetSize(PhysInt(wide), PhysInt(GRIP_ROW_PHYS))"""
# QM-197's glyph, verbatim: three 1 UI-unit-tall hairlines, longest at the
# bottom, stepped 5 physical px, flush against the corner.
HAIRLINES = """        local len = Main.PhysPx(GRIP_PHYS - 2 - (i - 1) * 4)
        local bar = Solid(grip, "OVERLAY", 1, ink, rest)
        bar:SetPoint("BOTTOMRIGHT", grip, "BOTTOMRIGHT", 0, Main.PhysPx((i - 1) * 5))
        bar:SetSize(len, px)"""

HOVER = """    grip:SetScript("OnEnter", function(self) PaintRows(self, hot) end)
    grip:SetScript("OnLeave", function(self) PaintRows(self, rest) end)"""
# The old OnEnter: SetAlpha(1) on a button that is already opaque brightens
# nothing, so the handle has no feedback at all.
NO_HOVER = """    grip:SetScript("OnEnter", function(self) self:SetAlpha(1) end)"""

MUTANTS = [
    ("MA", "back to three 1 px hairlines (the QM-197 debris glyph)",
     MAIN, WEDGE, HAIRLINES,
     SUITE, "[2] the wedge is three SOLID bars"),
    ("MB", "the hover is removed (OnEnter only re-states alpha 1)",
     MAIN, HOVER, NO_HOVER,
     SUITE, "[4] OnEnter brightens the whole wedge"),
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


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua",
         HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def counts(out):
    lines = out.splitlines()
    passes = [l for l in lines if l.startswith("PASS")]
    fails = [l for l in lines if l.startswith("FAIL")]
    errors = [l for l in lines
              if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
    return passes, fails, errors


def main():
    only = set(sys.argv[1:] or [])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)

    # ---- baseline: the unmutated tree must be green, or nothing scores
    root = fresh("baseline-qm230")
    out = run_node(root, SUITE)
    passes, fails, errors = counts(out)
    print("baseline %-11s: %d PASS / %d FAIL" % (SUITE, len(passes), len(fails)))
    if not passes or fails or errors:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for l in (fails + errors)[:3]:
            print("         " + l[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, fname, old, new, suite, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        target = os.path.join(root, fname)
        if not apply(target, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], fname))
            invalid += 1
            continue
        out = run_node(root, suite)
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
