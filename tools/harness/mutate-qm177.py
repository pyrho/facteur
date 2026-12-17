#!/usr/bin/env python3
"""mutate-qm177.py -- prove the STOCK page (QM-177) is tested.

QM-177 adds UI/Stock.lua: a page of the /fac window that answers, per toon,
"what is his floor, what does he hold, how short is he, and is NOW a good time
to buy?" The page WRITES and READS the existing per-character rule
(`stock[toon][item].hold` via Logic/Orders.lua's O.SetHold) -- since t_3735d27d
it reads nothing else, so an everyone-floor is not a row here; the timing chip
is Midas's opinion from one GetMarketInfo call (no Auctionator fallback -- a
different source's price wearing Midas's badge would be a different claim).

Each mutant is a literal replacement in a copy of src; its suite must print a
real `FAIL  <check name>` line naming the check below. THE BASELINE RUNS FIRST:
a red baseline refuses to score, because from there a survivor and a broken
check are the same reading.

  MA  the toon selector keeps the bank alt (the sink is offered as a stocked
      toon) -> "[2] the selector excludes the bank alt"                (stockux.lua)
  MB  the chip claims `stock up` when the price is ABOVE fair (the discount
      test reads `>` instead of `<`) -> "[5] the chip reads Midas's two numbers:
      all four states"                                                 (stockux.lua)
  MC  a floor edit writes a NEW model instead of the existing per-character
      rule -> "[3] a per-toon edit writes the EXISTING per-character rule"
                                                                       (stockux.lua)
  MD  RETIRED (t_3735d27d): the page no longer reads the everyone-floor at all,
      so "the fallback is dropped" is not a defect any more -- the inverse (a
      fallback REINTRODUCED) is mutate-stock.py's `fallback` mutant.
  ME  the BUY band stops reading the query's unit price, so its cost is its own
      arithmetic instead of B.List's answer -> "[7] the bottom cost line is the
      shortfall query's own answer"                                    (stockux.lua)

Run:  python3 tools/harness/mutate-qm177.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or a pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Stock.lua: Toons, Timing, Floor, SetFloor
-- suite:   stockux.lua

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

REPO = os.environ.get("QM_REPO",
                      os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm177"), "qm177")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES",
                           os.path.expanduser("~/.local/facteur-tooling/node_modules"))

STOCK = "UI/Stock.lua"

# MA: BOTH bank-alt guards are skipped (the roster's t.bank flag and the SameToon
# check), so the sink is offered as a stocked toon.
BANK_OK_A = "                    and not (type(t) == \"table\" and t.bank)\n"
BANK_OK_B = "                    and not (bank and ns.SameToon(name, bank))\n"
BANK_BAD = "                    and true\n"

# MB: the discount test flips: an over-fair price reads as a bargain.
UP_OK = (
    "    if c < f * UI.DISCOUNT then return { key = \"up\", label = \"stock up\" } end\n"
)
UP_BAD = (
    "    if c > f * UI.DISCOUNT then return { key = \"up\", label = \"stock up\" } end\n"
)

# MC: the edit lands in a model of its own instead of the existing rule store.
SET_OK = "    local ok, res, why = pcall(o.SetHold, toon, itemID, n)\n"
SET_BAD = (
    "    local ok, res, why = pcall(function()\n"
    "        ns.db = type(ns.db) == \"table\" and ns.db or {}\n"
    "        ns.db.stockEdits = ns.db.stockEdits or {}\n"
    "        ns.db.stockEdits[tostring(toon)] = n\n"
    "        return true\n"
    "    end)\n"
)

# MD: RETIRED by t_3735d27d -- the page no longer reads the everyone-floor at
# all (STOCKS is per-character only), so there is no fallback to drop. The
# inverse defect (a fallback reintroduced) is guarded by mutate-stock.py.

# ME: the BUY band stops reading the query's unit price, so its cost is its own
# arithmetic (zero) instead of B.List's answer.
COST_OK = "            local unit = type(r.line) == \"table\" and Num(r.line.unit) or nil\n"
COST_BAD = "            local unit = nil\n"

MUTANTS = [
    ("MA", "the selector keeps the bank alt as a stocked toon",
     STOCK, [(BANK_OK_A, BANK_BAD), (BANK_OK_B, BANK_BAD)], "stockux.lua",
     "the selector excludes the bank alt"),
    ("MB", "the chip claims `stock up` at a price ABOVE fair",
     STOCK, [(UP_OK, UP_BAD)], "stockux.lua",
     "the chip reads Midas's two numbers"),
    ("MC", "a floor edit writes a NEW model instead of the existing rule",
     STOCK, [(SET_OK, SET_BAD)], "stockux.lua",
     "a per-toon edit writes the EXISTING per-character rule"),
    ("ME", "the BUY band ignores the shortfall query's unit price",
     STOCK, [(COST_OK, COST_BAD)], "stockux.lua",
     "the bottom cost line is the shortfall query's own answer"),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, pairs):
    """Replace every (old, new) ONCE; False when a pattern is not there exactly once."""
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    for old, new in pairs:
        if text.count(old) != 1:
            print("         pattern %r appears %d times" % (old[:60], text.count(old)))
            return False
        text = text.replace(old, new, 1)
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text)
    return True


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=2400,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def counts(out):
    lines = out.splitlines()
    passes = [l for l in lines if l.startswith("PASS")]
    fails = [l for l in lines if l.startswith("FAIL")]
    errors = [l for l in lines if l.startswith("RUN error") or "LOAD error" in l
              or l.startswith("SYNTAX")]
    return passes, fails, errors


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)

    # ---- the baseline: an unmutated tree must be green, or nothing is scored.
    root = fresh_copy("baseline")
    passes, fails, errors = counts(run_node(root, "stockux.lua"))
    print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
    if not passes or fails or errors:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for l in (fails + errors)[:3]:
            print("         " + l[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, rel, pairs, suite, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, pairs):
            print("INVALID  %-3s APPLY FAILED: %s (not in %s exactly once)" % (tag, what, rel))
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
                  % (tag, what, len(passes), len(fails), named[0][:150]))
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
