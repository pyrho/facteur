#!/usr/bin/env python3
"""mutate-qm153.py -- prove the median post PLAN (QM-153) is guarded.

QM-153 adds P.PostPlan: one auction priced at the RECORDER'S MEDIAN, the money
floors, and the eight pre-flight gates -- as data, and NOT one posting call.
Each mutant is ONE literal replacement in a copy of src; tools/harness/posting.lua
must print a real `FAIL  <check name>` line naming the check below. The suite's
baseline is run FIRST: a red baseline refuses to score, because from there a
survivor and a broken check are the same reading.

  MA  the plan prices from the row's undercut QUOTE, not the recorder's median
  MB  an item no scan has seen prices at 1 copper instead of refusing
  MC  the vendor floor is skipped entirely
  MD  the plan's deposit is 0 instead of the client's own quote
  ME  a stale record is REFUSED instead of planned with `stale N h`

Run:  python3 tools/harness/mutate-qm153.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Posting.lua: P.PostPlan, MedianLine, FloorCheck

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
HARNESS = os.environ.get("QM_HARNESS", os.path.join(REPO, "tools", "harness"))
SRC = os.environ.get("QM_SRC", os.path.join(REPO, "src", "Facteur"))
MUT = os.path.join(os.environ.get("QM_MUT", os.path.join(REPO, "scratch", "qm-mut-qm153")), "qm153")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES",
                           os.path.join(os.path.expanduser("~"), ".local", "facteur-tooling",
                                        "node_modules"))

POSTING = "Logic/Posting.lua"
SUITE = "posting.lua"

# MA: the price comes from P.Quote (the row's own price minus the undercut).
MEDIAN_CALL = ('            unit, t, why = MedianLine(id, label)\n'
               '            if not unit then out.why = why; return out end')
# MB: no record answers 1 copper instead of its own gate sentence.
NO_RECORD = ('    if type(series) ~= "table" or #series == 0 then\n'
             '        return nil, nil, ("median: no scan has seen %s"):format(label)\n'
             '    end')
# MC: the vendor floor's condition.
VENDOR_GATE = "    if minVendor ~= false and vendorValue > 0 and unit < vendorValue then"
# MD: the deposit the plan carries.
PLAN_DEPOSIT = "    plan.deposit, plan.cut = price.deposit, price.cut"
# ME: the stale branch's condition (a stale record then prices as if it were new).
STALE_BRANCH = "        if age and age > STALE_SECS then"

MUTANTS = [
    ("MA", "the plan prices from the row's undercut quote, not the median",
     MEDIAN_CALL,
     '            local q = P.Quote(row, s, shift)\n'
     '            unit = q.unit\n'
     '            if not unit then out.why = q.reason or "no price"; return out end',
     "[10] the plan prices at the recorder's NEWEST median, PER UNIT"),
    ("MB", "a no-record item prices at 1 copper instead of refusing",
     NO_RECORD,
     '    if type(series) ~= "table" or #series == 0 then\n'
     '        return 1, 0, nil\n'
     '    end',
     "[10] an item no scan has seen refuses and NAMES the item"),
    ("MC", "the vendor floor is skipped",
     VENDOR_GATE,
     "    if false and minVendor ~= false and vendorValue > 0 and unit < vendorValue then",
     "[10] a median under the vendor value refuses in the existing sentence"),
    ("MD", "the plan's deposit is 0 instead of the client's quote",
     PLAN_DEPOSIT,
     "    plan.deposit, plan.cut = 0, price.cut",
     "[10] the plan's deposit is Posting.Deposit's answer for the same row"),
    ("ME", "a stale record prices as if it were fresh",
     STALE_BRANCH,
     "        if false and age and age > STALE_SECS then",
     "[10] a 30 h-old record still plans, and the plan SAYS `stale 30 h`"),
]


def fresh(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    root = os.path.join(dst, "src")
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
        [NODE, os.path.join(HARNESS, "run.js"), addon_dir,
         os.path.join(HARNESS, "harness.lua"), os.path.join(HARNESS, SUITE)],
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
        target = os.path.join(root, POSTING)
        if not apply(target, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], POSTING))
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
