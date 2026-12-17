#!/usr/bin/env python3
"""mutate-qm156.py -- prove the buy query's truthfulness (QM-156) is guarded.

QM-156 ships the one list both buy surfaces read (B.List): every item the floors
are short of, whether or not the market can price it, with the gate sentence that
would refuse the purchase on the row. Each mutant is ONE literal replacement in a
copy of src; tools/harness/buy.lua must print a real `FAIL  <check name>` line
naming the check below. The suite's baseline runs FIRST: a red baseline refuses to
score, because from there a survivor and a broken check are the same reading.

  MA  a no-market-line item is dropped from the list      (the listing gate)
  MB  a house-key mismatch hides the stored line          (the recorder lookup)
  MC  the debug's `short items=` counts only priced rows  (listed != counted)

Run:  python3 tools/harness/mutate-qm156.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Buy.lua: B.List, NewestSeries
-- anchors: Logic/Debug.lua: BuyLine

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm156"), "qm156")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

BUY = "Logic/Buy.lua"
DEBUG = "Logic/Debug.lua"
SUITE = "buy.lua"

LIST_GATE = ('        if q and q.want > 0 then\n'
             '            local line, lineWhy = B.MarketLine(q.id)')
HOUSE_FALLBACK = ('    local houses = StoredHouses()\n'
                  '    if not houses then return nil end')
DEBUG_COUNT = ('    lines[1] = ("short items=%s  price cap=%sx the market line  line max age=%sd%s"):format(\n'
               '        T(#rows), T(st.mult),')

# (tag, what, file, old, new, the check the suite must FAIL on)
MUTANTS = [
    ("MA", "a no-market-line item is dropped from the list", BUY, LIST_GATE,
     ('        if q and q.want > 0 and B.MarketLine(q.id) then\n'
      '            local line, lineWhy = B.MarketLine(q.id)'),
     "[8] (a) a shortfall the recorder has never priced is LISTED, not dropped"),
    ("MB", "a house-key mismatch hides the stored line", BUY, HOUSE_FALLBACK,
     ('    local houses = nil\n'
      '    if not houses then return nil end'),
     "[8] (b) a line stored under ANOTHER house key is still found"),
    ("MC", "the debug's `short items=` counts only the priced rows", DEBUG, DEBUG_COUNT,
     ('    local priced = 0\n'
      '    for i = 1, #rows do if type(rows[i].line) == "table" then priced = priced + 1 end end\n'
      '    lines[1] = ("short items=%s  price cap=%sx the market line  line max age=%sd%s"):format(\n'
      '        T(priced), T(st.mult),'),
     "[8] (d) the debug's `short items=` is the LIST's count"),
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
    for tag, what, target_file, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        target = os.path.join(root, target_file)
        if not apply(target, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], target_file))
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
