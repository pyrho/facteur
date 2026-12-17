#!/usr/bin/env python3
"""mutate-qm208.py -- a high-value stack goes to the AH without clearing 2x vendor.

QM-208 (player rule, 2026-12-11): "any gain above 50s should go to AH instead of
vendor". Prices:Compare stops applying VENDOR_RATIO once the stack's AH net is at
or above HIGH_VALUE_NET (5000 = 50s) -- the only remaining test is that listing
it does not LOSE to the VENDOR (`net >= vendor`; quick-sell is a liquidation
estimate, not a banked price). Below 50s the 2x gate is untouched, and no stack
is ever listed below the vendor's copper.

Each mutant undoes exactly one half of that rule and pricesgate block [13] must
FAIL on the pin that owns it -- a named FAIL, never a load error:

  noexempt       the exemption is deleted: the 2x ratio is applied to every
                 non-reagent again, so the 51s-vs-40s row vendors
                 -> [13] QM-208 pin 1
  nolossguard    the `net >= vendor` guard is dropped: a high-value stack that
                 nets LESS than the vendor is listed anyway (a guaranteed loss)
                 -> [13] QM-208 pin 3
  liquidyardstick the guard reads the quick-inclusive `liquid` again: a 52s
                 quick-sell over a 40s vendor sends a 51s net to the vendor
                 -> [13] QM-208 pin 1b
  strictbar      the bar reads `>` instead of `>=`: a stack netting EXACTLY 50s
                 00c drops back onto the 2x arm and vendors
                 -> [13] QM-208 pin 1c
  leequality     the loss guard reads `<=` instead of `<`: a stack netting
                 EXACTLY the vendor price is refused as "under vendor"
                 -> [13] QM-208 pin 1d

Run:  python3 tools/harness/mutate-qm208.py [tag ...]
CAUGHT   = the run printed a real `FAIL  <check name>` line naming the check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the pattern is not in the file EXACTLY ONCE, or the suite did not run.
           An unappliable mutant is a RED, never a skip.
-- anchors: Data/Prices.lua: Prices:Compare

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
import tempfile
import mutguard   # QM-253: a mutant run must reach its suite's end line to count

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

PRICES = "/Data/Prices.lua"
SUITE = "pricesgate.lua"

# 1. the exemption is deleted (the ratio is unconditional again)
EXEMPT_OLD = """    local highValue = net >= HIGH_VALUE_NET
    if not tradeGood and liquid > 0 then
        if highValue then
"""

EXEMPT_NEW = """    local highValue = net >= HIGH_VALUE_NET
    if not tradeGood and liquid > 0 then
        if false then   -- MUTANT noexempt: every stack answers to 2x vendor again
"""

# 2. the "never list at a loss" guard is dropped
LOSS_OLD = """        if highValue then
            if net < vendor then
"""

LOSS_NEW = """        if highValue then
            if false then   -- MUTANT nolossguard: a high-value stack lists at a loss
"""

# 3. the guard reads the quick-inclusive yardstick again (the review defect)
LIQUID_OLD = """            if net < vendor then
"""

LIQUID_NEW = """            if net < liquid then   -- MUTANT liquidyardstick: quick-sell outranks the vendor
"""

# 4. the bar reads `>` instead of `>=` (a stack AT 50s falls back to 2x)
STRICT_OLD = """    local highValue = net >= HIGH_VALUE_NET
"""

STRICT_NEW = """    local highValue = net > HIGH_VALUE_NET   -- MUTANT strictbar: a stack AT 50s drops to 2x
"""

# 5. the loss guard reads `<=` instead of `<` (matching the vendor counts as a loss)
LE_OLD = """            if net < vendor then
"""

LE_NEW = """            if net <= vendor then   -- MUTANT leequality: matching the vendor counts as a loss
"""

# (tag, file, old, new, expected FAIL label)
MUTANTS = [
    ("noexempt", PRICES, EXEMPT_OLD, EXEMPT_NEW,
     "[13] QM-208 pin 1: vendor 40s, net 51s -> auction (the rule change)"),
    ("nolossguard", PRICES, LOSS_OLD, LOSS_NEW,
     "[13] QM-208 pin 3: vendor 90s, net 80s -> vendor (never list at a loss)"),
    ("liquidyardstick", PRICES, LIQUID_OLD, LIQUID_NEW,
     "[13] QM-208 pin 1b: quick-sell 52s above the 40s vendor, net 51s -> auction (vendor is the yardstick)"),
    ("strictbar", PRICES, STRICT_OLD, STRICT_NEW,
     "[13] QM-208 pin 1c: vendor 40s, net exactly 50s 00c -> auction (the bar is >= 50s)"),
    ("leequality", PRICES, LE_OLD, LE_NEW,
     "[13] QM-208 pin 1d: net exactly equals the 60s vendor -> auction (matching is not a loss)"),
]


def run(src, suite):
    env = dict(os.environ, NODE_PATH=NODE_PATH)
    p = subprocess.run([NODE, HARNESS + "/run.js", src, HARNESS + "/harness.lua",
                        HARNESS + "/" + suite],
                       cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    text = mutguard.guard_out(p)
    passes = [x for x in text.splitlines() if x.startswith("PASS")]
    fails = [x for x in text.splitlines() if x.startswith("FAIL")]
    return passes, fails, text


def main():
    wanted = set(sys.argv[1:])
    tmp = tempfile.mkdtemp(prefix="mut-qm208-")
    try:
        base = tmp + "/base"
        shutil.copytree(SRC, base)
        ps, fs, out = run(base, SUITE)
        print("baseline %s: %d PASS / %d FAIL" % (SUITE, len(ps), len(fs)))
        if not ps or fs or "RUN error" in out:
            print("BASELINE IS NOT GREEN -- refusing to score mutants")
            print(out[-2000:])
            return 2
        caught = survived = invalid = scored = 0
        for name, target, old, new, needle in MUTANTS:
            if wanted and name not in wanted:
                continue
            scored += 1
            dst = tmp + "/" + name
            shutil.copytree(SRC, dst)
            path = dst + target
            text = open(path, encoding="utf-8").read()
            if text.count(old) != 1:
                print("INVALID %s: needle count=%d" % (name, text.count(old)))
                invalid += 1
                continue
            open(path, "w", encoding="utf-8").write(text.replace(old, new, 1))
            ps, fs, result = run(dst, SUITE)
            hit = next((line for line in fs if needle in line), None)
            if hit:
                print("CAUGHT %s: %s" % (name, hit))
                caught += 1
            elif not ps:
                print("INVALID %s: the suite did not RUN (%s)" % (name, result.strip()[-160:]))
                invalid += 1
            else:
                print("SURVIVED %s: named failure missing (%d PASS / %d FAIL)"
                      % (name, len(ps), len(fs)))
                survived += 1
        print("caught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, scored))
        return 0 if caught == scored and (survived + invalid) == 0 else 1
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
