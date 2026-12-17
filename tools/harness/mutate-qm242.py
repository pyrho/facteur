#!/usr/bin/env python3
"""mutate-qm242.py -- prove the POSTING PLAN's two load-bearing decisions cannot
be quietly reverted.

QM-242 ranks surplus by the GOLD ONE BAG SLOT of it is worth (not by the total,
and not by bag order), and its `est.` sums the POST rows only. Two mutants break
exactly one promise each and postingplan.lua must print a real
`FAIL  <check name>` naming it:

  MA  the sort key goes back to the TOTAL (`a.value` instead of `a.perSlot`) --
      CAUGHT by [4], whose fixture is built so the totals invert the slot order
      (1197c over 3 slots must rank BELOW 1007c in 1 slot)
  MB  the estimate includes the vendor tier's copper as well (a `else est = est +
      r.value`) -- CAUGHT by [1]'s pinned header, which says `est. 22s 4c` and
      whose vendor row is worth 4g 20s to the vendor

The unmutated tree is scored FIRST: a red baseline refuses to score, because
from a red baseline a survivor and a broken check read the same.

Run:  python3 tools/harness/mutate-qm242.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or the pattern is not in the file EXACTLY ONCE.
           An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Posting.lua: P.Plan, PlanRow, PlanNow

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm242"), "qm242")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

PLAN = "Logic/Posting.lua"
SUITE = "postingplan.lua"

# The sort: tier, then gold per BAG SLOT, then bag order.
RANK = """        if a.tier ~= b.tier then return a.tier < b.tier end
        if a.perSlot ~= b.perSlot then return a.perSlot > b.perSlot end"""
# ...by the group's TOTAL instead: the QM-242 card's own regression (a plan that
# ranks an item by what the pile is worth rather than by what a slot of it is).
RANK_BY_TOTAL = """        if a.tier ~= b.tier then return a.tier < b.tier end
        if a.value ~= b.value then return a.value > b.value end"""

# The estimate: the POST rows only, and the header says so.
ESTIMATE = """        if r.verb == "post" then
            out.post = out.post + 1
            est = est + (r.net or 0)
        end"""
# ...with the vendor tier's copper folded in: the number then claims a pile the
# player will never see on the AH.
ESTIMATE_ALL = """        if r.verb == "post" then
            out.post = out.post + 1
            est = est + (r.net or 0)
        else
            est = est + (r.value or 0)
        end"""

MUTANTS = [
    ("MA", "sort by the group's TOTAL instead of gold per bag slot",
     PLAN, RANK, RANK_BY_TOTAL,
     SUITE, "[4] the smaller TOTAL with the better gold/slot ranks FIRST"),
    ("MB", "the estimate folds the vendor tier's copper in",
     PLAN, ESTIMATE, ESTIMATE_ALL,
     SUITE, "[1] the four kinds print the whole plan, header and rows, in order"),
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
    root = fresh("baseline-qm242")
    out = run_node(root, SUITE)
    passes, fails, errors = counts(out)
    print("baseline %-15s: %d PASS / %d FAIL" % (SUITE, len(passes), len(fails)))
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
