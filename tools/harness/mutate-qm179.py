#!/usr/bin/env python3
"""mutate-qm179.py -- prove the BUY press keeps its promise when the cache is gone.

QM-179: the bank alt's shortfall row re-quotes on the press. When the client's
cached listings have died between the draw and the press, Buy.Quote answers
"no live listings: ask the auction house for it first" -- and that sentence is a
PROMISE: the press must issue that ONE search (B.AskUnqueried -> B.Ask, never a
purchase), KEEP the row, and say the gate with the item and the shortfall in
chat. The regression this card fixes was a press that only refused: asks stayed
0 and the row's removal was the only visible event.

Each mutant is ONE literal replacement in a copy of src; the named suite must
print a real `FAIL  <check name>` line naming the check below. Each suite's
baseline is run FIRST: a red baseline refuses to score, because from there a
survivor and a broken check are the same reading.

  MA  the ask send is deleted (AskUnqueried always answers false) -- the exact
      regression, and the BUY suite must catch it (asks stays 0)
  MB  the press never calls the ask at all (UI) -- ahpanel must catch it: the
      row survives, nothing is asked, the query never goes out
  MC  the promise predicate stops matching its own sentence -- buy suite

Run:  python3 tools/harness/mutate-qm179.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Buy.lua: B.Unqueried, B.AskUnqueried
-- anchors: UI/Auction.lua: Panel:BuyRow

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm179"), "qm179")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

BUY = "Logic/Buy.lua"
PANEL = "UI/Auction.lua"

# The send itself: B.Ask is the only query the helper makes.
ASK_SEND = (
    "function B.AskUnqueried(itemID, why)\n"
    "    if not B.Unqueried(why) then return false end\n"
    "    return B.Ask(itemID) == true\n"
    "end"
)
# The press's call into it (UI): one call, its answer decides the ask.
PRESS_CALLS = (
    "        local asked = type(B.AskUnqueried) == \"function\" and B.AskUnqueried(itemID, said) == true"
)
# The predicate over the sentence Quote composed.
PREDICATE = "    return type(why) == \"string\" and why == NO_LISTINGS"

# (tag, what, file, old, new, suite, the check that must FAIL)
MUTANTS = [
    ("MA", "the ask send is deleted (asks stays 0 -- the exact regression)",
     BUY, ASK_SEND,
     ("function B.AskUnqueried(itemID, why)\n"
      "    if not B.Unqueried(why) then return false end\n"
      "    return false\n"
      "end"),
     "buy.lua", "[10] (b) the press's ask issues ONE query and moves the counter"),
    ("MB", "the press never calls the ask (the row survives, the query never goes out)",
     PANEL, PRESS_CALLS, "        local asked = false",
     "ahpanel.lua", "[13] (a4) ...but it SENDS the search the refusal promised"),
    ("MC", "the promise predicate stops matching its own sentence",
     BUY, PREDICATE, "    return false",
     "buy.lua", "[10] (a) an unasked item quotes the promise sentence"),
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

    # ---- each suite's baseline: unmutated trees must be green, or nothing scores
    for suite in sorted(set(m[5] for m in MUTANTS if m[0] in only or not only)):
        root = fresh("baseline-" + suite.rsplit(".", 1)[0])
        out = run_node(root, suite)
        passes, fails, errors = counts(out)
        print("baseline %-11s: %d PASS / %d FAIL" % (suite, len(passes), len(fails)))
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
