#!/usr/bin/env python3
"""mutate-qm129.py -- prove the LOW STOCK notice counts what can be ROUTED.

QM-129: Judge.StockPass compares the short toons' demand with the stock that can
actually REACH them (every holder's surplus above its own floor, plus mail), not
with what the whole account happens to hold. The player's report: 16 in
Nocturne's bags + 10 on the bank alt said "none low" while Brinwen was 20 short.
Each mutant is ONE literal replacement in a copy of src; ux4 must print a real
`FAIL  <check name>` line naming the check below.

  MA  the pass counts the WHOLE account as routable (the player's bug)
  MB  the floor subtraction is dropped: every held unit looks spare
  MC  the bank alt's units under ITS floor are counted as routable
  MD  `low` uses `<=`: exactly enough reads short
  ME  `missing` no longer clamps at 0: a surplus reads as a negative hole
  MF  the unknown path returns an item at 0 instead of `unknown`

Run:  python tools/harness/mutate-qm129.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (the sweep fails on
           invalid > 0), never a skip.
-- anchors: Logic/Judge.lua: Judge
-- anchors: Logic/Judge.lua: Judge.StockPass
-- anchors: Logic/Judge.lua: Judge.RoutableShare
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm129"), "qm129")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

JUDGE = "Logic/Judge.lua"

# The literals. Each must occur exactly once in its file.
ROUTABLE = ("                    demand = demand, missing = math.max(0, demand - routable),\n"
            "                    low = routable < demand,")
SHARE = "    if not f or f <= 0 then return n end\n    return math.max(0, n - f)\n"
PER_HOLDER = "routable = routable + Judge.RoutableShare(held, floor)"
LOW_TEST = "low = routable < demand,"
CLAMP = "missing = math.max(0, demand - routable)"
UNKNOWN = "        if item == nil then\n            pass.unknown = pass.unknown + 1"

# (tag, what, file, old, new, needle that must appear in a FAIL line of ux4)
MUTANTS = [
    ("MA", "the pass still measures the WHOLE account (the player's bug)", JUDGE, ROUTABLE,
     "                    demand = demand, missing = math.max(0, demand - (tonumber(stock.onHand) or 0)),\n"
     "                    low = (tonumber(stock.onHand) or 0) < demand,",
     "[19] 1: the player's case is LOW"),
    ("MB", "the floor subtraction is dropped: every held unit looks spare", JUDGE, SHARE,
     "    return n\n",
     "[19] 1: ...but 0 routable"),
    ("MC", "the bank alt's units under ITS floor are counted as routable", JUDGE, PER_HOLDER,
     "routable = routable + Judge.RoutableShare(held, ns.SameToon(name, bank) and 0 or floor)",
     "[19] 3: the bank alt short of its own floor"),
    ("MD", "`low` uses `<=`: exactly enough reads short", JUDGE, LOW_TEST,
     "low = routable <= demand,",
     "[19] 4: routable exactly equal to the demand is NOT low"),
    ("ME", "`missing` no longer clamps at 0: a surplus reads negative", JUDGE, CLAMP,
     "missing = demand - routable",
     "[19] 4: ...and a surplus never makes"),
    ("MF", "the unknown path returns an item at 0 instead of `unknown`", JUDGE, UNKNOWN,
     "        if item == nil then\n"
     "            item = { id = id, floor = floor, onHand = 0, routable = 0,\n"
     "                demand = 0, missing = 0, low = false }",
     "[19] 7: an unanswerable floor is unknown"),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, old, new):
    """Replace `old` by `new` ONCE; False when `old` is not there exactly once."""
    path = os.path.join(root, rel)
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
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return proc.stdout + proc.stderr


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, rel, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once" % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root, "ux4.lua")
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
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
