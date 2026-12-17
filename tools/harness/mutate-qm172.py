#!/usr/bin/env python3
"""mutate-qm172.py -- prove the Midas price adapter (QM-172) is tested.

QM-172 demotes Auctionator to a FALLBACK and makes Midas the price source: the
Judge's verdict prices from `MidasAPI.GetFairPrice`, the post plan from the same
fair price, a shortfall BUY's ceiling from `GetCurrentPrice`, and the vendor-line
sanity check from `GetQuickSellPrice`. Every getter is nil-able (Midas/API.lua:
"every getter returns nil when Midas has no data"), so a nil has to FALL THROUGH
to Auctionator, never crash the pass.

Each mutant is a literal replacement in a copy of src; its suite must print a
real `FAIL  <check name>` line naming the check below. THE BASELINE RUNS FIRST:
a red baseline refuses to score, because from there a survivor and a broken
check are the same reading.

  MA  the verdict prices from Auctionator even when Midas has the answer
      -> "[9] the AH verdict prices from Midas's FAIR price"          (prices.lua)
  MB  a nil fair price is turned into a quote with no unit -- the comparison
      divides on it and throws instead of falling back
      -> "[11] Compare answers no_quote for an item neither source prices (no throw)"
                                                                     (prices.lua)
  MC  the post plan ignores the fair price and keeps the recorder's median
      -> "[12] (a) the plan prices at Midas's FAIR price, not the median"
                                                                    (posting.lua)
  MD  the BUY's market line never asks the source's current price
      -> "[9] (a) no recorder line -> Midas's CURRENT price answers"   (buy.lua)
  ME  /fac debug stops counting which Midas getter answered (always 0)
      -> "[13] the source line names the getter that answered"        (prices.lua)
  MF  the vendor-line sanity check ignores the quick-sell value
      -> "[14] under 50s, the quick-sell is still the yardstick: vendor, and it says so"
                                                                     (prices.lua)

Run:  python3 tools/harness/mutate-qm172.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or a pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: Data/Prices.lua: MidasQuote, Prices.Quote, Prices:Compare
-- anchors: Logic/Posting.lua: FairLine, PostPlan
-- anchors: Logic/Buy.lua: SourceLine, MarketLine
-- anchors: Logic/Debug.lua: midasFair
-- suite:   prices.lua, posting.lua, buy.lua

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm172"), "qm172")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES",
                           os.path.expanduser("~/.local/facteur-tooling/node_modules"))

PRICES = "Data/Prices.lua"
POSTING = "Logic/Posting.lua"
BUY = "Logic/Buy.lua"
DEBUG = "Logic/Debug.lua"

# MA: the Midas branch of Quote is skipped, so every kind falls to Auctionator.
MIDAS_OK = (
    "    local midas = MidasQuote(kind, id, link)\n"
    "    if midas then\n"
)
MIDAS_BAD = (
    "    local midas = nil\n"
    "    if midas then\n"
)

# MB: a nil getter answer becomes a QUOTE record with no unit, so Compare does
# arithmetic on nil (the crash the fallback exists to prevent).
NIL_OK = (
    "    local unit = MidasUnit(api, kind, itemID, link)\n"
    "    if not unit then return nil end\n"
)
NIL_BAD = (
    "    local unit = MidasUnit(api, kind, itemID, link)\n"
    "    if not unit then return { unit = unit, source = \"Midas\", kind = kind } end\n"
)

# MC: the post plan never asks for the fair price.
FAIR_OK = "        local fair = FairLine(id)"
FAIR_BAD = "        local fair = nil"

# MD: the market line never asks the source's current price.
# QM-251 moved the live call above the stored-series walk and gave the sentence a
# local (`noLine`), so the old two-line needle no longer exists. The mutation is
# the same fact either way: SourceLine is never consulted.
SOURCE_OK = "    local live = SourceLine(id, noLine)"
SOURCE_BAD = "    local live = nil -- mutant MD: never ask the source"

# ME: the debug source line stops counting the getter that answered.
DBG_OK = (
    "            tonumber(status.midasFair) or 0, tonumber(status.midasCurrent) or 0,\n"
)
DBG_BAD = (
    "            0, tonumber(status.midasCurrent) or 0,\n"
)

# MF: the quick-sell value is dropped from the vendor-line sanity gate.
QUICK_OK = "    if Worth(quote.quick) and quote.quick > liquid then"
QUICK_BAD = "    if false and Worth(quote.quick) and quote.quick > liquid then"

MUTANTS = [
    ("MA", "the verdict prices from Auctionator even when Midas has the answer",
     PRICES, [(MIDAS_OK, MIDAS_BAD)], "prices.lua",
     "the AH verdict prices from Midas's FAIR price"),
    ("MB", "a nil fair price becomes an unusable quote and throws in Compare",
     PRICES, [(NIL_OK, NIL_BAD)], "prices.lua",
     "Compare answers no_quote for an item neither source prices (no throw)"),
    ("MC", "the post plan ignores the fair price (median only)",
     POSTING, [(FAIR_OK, FAIR_BAD)], "posting.lua",
     "the plan prices at Midas's FAIR price, not the median"),
    ("MD", "the BUY's market line never asks the source's current price",
     BUY, [(SOURCE_OK, SOURCE_BAD)], "buy.lua",
     "no recorder line -> Midas's CURRENT price answers"),
    ("ME", "/fac debug stops counting which Midas getter answered",
     DEBUG, [(DBG_OK, DBG_BAD)], "prices.lua",
     "the source line names the getter that answered"),
    ("MF", "the vendor-line sanity check ignores the quick-sell value",
     PRICES, [(QUICK_OK, QUICK_BAD)], "prices.lua",
     "under 50s, the quick-sell is still the yardstick: vendor, and it says so"),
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
    passes, fails, errors = counts(run_node(root, "prices.lua"))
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
