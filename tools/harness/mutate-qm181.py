#!/usr/bin/env python3
"""mutate-qm181.py -- prove the AH row's POST PRICE (QM-181) cannot drift.

QM-181 makes the pile row print the price a sell would occur at, and the card's
rule 1 is that the row and the press share ONE quote answer (Posting.Price):
anything that lets the row compute, invent or keep a second number is a defect.
Each mutant is ONE literal replacement in a copy of src; tools/harness/ahpanel.lua
must print a real `FAIL  <check name>` line naming the check below. The suite's
baseline is run FIRST: a red baseline refuses to score, because from there a
survivor and a broken check are the same reading.

  MA  the row's number is a SECOND calculation (one copper above the plan)
  MB  a stale quote draws no age marker (it reads as today's market)
  MC  a row with no quote INVENTS a copper number instead of `est. only`
  MD  the post switch is ignored: the row shows a price a press would not post
  ME  the money column is not measured into the row's width need

Run:  python3 tools/harness/mutate-qm181.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Auction.lua: PriceOf, PriceText, PostingOn, RowNeed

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
HARNESS = os.environ.get("QM_HARNESS", os.path.join(REPO, "tools", "harness"))
SRC = os.environ.get("QM_SRC", os.path.join(REPO, "src", "Facteur"))
MUT = os.path.join(os.environ.get("QM_MUT", os.path.join(REPO, "scratch", "qm-mut-qm181")), "qm181")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES",
                           os.path.join(os.path.expanduser("~"), ".local", "facteur-tooling",
                                        "node_modules"))

AUCTION = "UI/Auction.lua"
SUITE = "ahpanel.lua"

# MA: the row's price object is nudged -- a second calculation beside the plan's.
PRICE_ANSWER = ('    if not ok or type(price) ~= "table" then return nil end\n'
                '    return price\n'
                'end')
# MB: the age is dropped, so an old median reads as today's market.
STALE_MARK = ('    local h = tonumber(price.staleH)\n'
              '    if h and h > 0 then out = out .. " " .. DOT .. " stale " .. h .. "h" end')
# MC: no quote invents a number instead of labelling the estimate.
NO_QUOTE = ('    if type(price) ~= "table" or price.ok ~= true or type(price.unit) ~= "number" then\n'
            '        return estimate and "est. only" or "no quote"\n'
            '    end')
# MD: the post switch is not read -- the row shows a price no press would post.
SWITCH = "    local priceOn = PostingOn()"
# ME: the width pass forgets the money column.
NEED = "    local hint = 33 + Ink(row.hint) + 6 + Ink(row.value) + PriceRoom(row) + ROW_INSET"

MUTANTS = [
    ("MA", "the row's number is a second calculation (one copper above the plan)", AUCTION,
     PRICE_ANSWER,
     PRICE_ANSWER.replace('    return price',
                          '    if price.ok and type(price.unit) == "number" then\n'
                          '        price.unit = price.unit + 1\n'
                          '    end\n    return price'),
     "[16] (a) ...and it equals the press's plan price TO THE COPPER"),
    ("MB", "a stale quote draws no age marker", AUCTION,
     STALE_MARK,
     '    local h = tonumber(price.staleH)\n'
     '    if false and h then out = out .. " " .. DOT .. " stale " .. h .. "h" end',
     "[16] (c) a 30 h-old record is stained stale on the row"),
    ("MC", "a row with no quote invents a copper number", AUCTION,
     NO_QUOTE,
     '    if type(price) ~= "table" or price.ok ~= true or type(price.unit) ~= "number" then\n'
     '        return Money(tonumber(price and price.unit) or 0) .. " ea"\n'
     '    end',
     "[16] (d) ...its money column says `est. only`, never a copper number"),
    ("MD", "the post switch is ignored (a price a press would not post)", AUCTION,
     SWITCH,
     "    local priceOn = true",
     "[16] (e) with posting OFF the row carries no price answer"),
    ("ME", "the money column is not measured into the width need", AUCTION,
     NEED,
     "    local hint = 33 + Ink(row.hint) + 6 + Ink(row.value) + ROW_INSET",
     "[16] (f) ...and the price is measured into the row's width need"),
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
        errors="replace", timeout=1200,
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
        for line in (fails + errors)[:3]:
            print("         " + line[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, rel, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        target = os.path.join(root, rel)
        if not apply(target, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root)
        passes, fails, errors = counts(out)
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for line in errors[:1]:
                print("         " + line[:170])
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
