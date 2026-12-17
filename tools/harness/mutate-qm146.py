#!/usr/bin/env python3
"""mutate-qm146.py -- prove the floor-shortfall buy logic (QM-146) is guarded.

QM-146 ships the shortfall number, the live-listing quote and the pre-flight,
and NO purchase call. Each mutant is ONE literal replacement in a copy of src;
tools/harness/buy.lua must print a real `FAIL  <check name>` line naming the
check below. The suite's baseline is run FIRST: a red baseline refuses to score,
because from there a survivor and a broken check are the same reading.

  MA  the shortfall ignores the stock a toon already holds (wants the whole floor)
  MB  the quote takes the FIRST listing instead of the cheapest
  MC  the guardrail multiple is off by the market line's units (x100)
  MD  the combat gate is dropped
  ME  the closed-house gate is dropped

Run:  python3 tools/harness/mutate-qm146.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Buy.lua: Quotient, SortRows, Cap, B.PreFlight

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm146"), "qm146")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

BUY = "Logic/Buy.lua"
SUITE = "buy.lua"

BANK_SHARE = "            want = want + math.max(0, f - h)"
SORT_UNIT = "        return a.unit < b.unit"
CAP_RETURN = '    return line.unit * mult, nil, line, text .. "x"'
COMBAT_GATE = ('        elseif InCombat() then\n'
               '            why = "in combat"')
CLOSED_GATE = ('            elseif open == false then\n'
               '                why = "the auction house is not open"')

# (tag, what, old, new, screen that must be caught)
MUTANTS = [
    ("MA", "the shortfall ignores the stock a toon already holds", BANK_SHARE,
     "            want = want + f",
     "[2] Cedric short 3 + Demetrius short 4: 7 to buy"),
    ("MB", "the quote takes the first listing, not the cheapest", SORT_UNIT,
     "        return a.unit > b.unit",
     "[3] the quote takes the CHEAPEST listing, not the first row"),
    ("MC", "the multiple is off by the market line's units", CAP_RETURN,
     '    return line.unit * mult * 100, nil, line, text .. "x"',
     "[4] a unit above 3x the market line is refused, naming the numbers"),
    ("MD", "the combat gate dropped", COMBAT_GATE,
     '        elseif false then\n            why = "in combat"',
     "[4] combat alone refuses: in combat"),
    ("ME", "the closed-house gate dropped", CLOSED_GATE,
     '            elseif false then\n                why = "the auction house is not open"',
     "[4] a closed house refuses: the auction house is not open"),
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
    for tag, what, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        target = os.path.join(root, BUY)
        if not apply(target, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], BUY))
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
