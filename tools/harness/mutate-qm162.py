#!/usr/bin/env python3
"""mutate-qm162.py -- prove tools/harness/market.lua pins QM-162's read cost.

-- anchors: Logic/Market.lua: Listen, ScanEnded, NextBudget, Slice, Pump
-- anchors: Logic/Debug.lua: MarketLine

QM-162 (the recorder's read cost). The card's three mutants, plus the one the
PM's design correction added -- the scan-END trigger, which is the PRIMARY fix:

  MA  the budget never adapts (the 4 ms cap wins)
       -> must FAIL: [19] (a) "a slice that spent 3.0 ms halves the budget to
          0.75" (the next budget stays 4).
  MB  two slices run in one frame (the tick guard removed AND Pump reading
      twice in one callback -- the defect shape the card forbids; the guard
      alone would hide it, so the mutant removes both halves)
       -> must FAIL: [19] (c) "no callback ever reads two slices in one frame"
          (the census sees worst=2).
  MC  the debug numbers are hardcoded zeroes
       -> must FAIL: [19] (d) the pinned read-cost line (got ms=0.0 rows=0 ...).
  MD  the scan-end listener is never registered: the read starts 4 s after the
      dump again, on top of Auctionator's tail work (the measured bug)
       -> must FAIL: [18] (a) "the EventBus listener is in ..." and "the only
          pending timer is the 90 s net, never the 4 s window".

Run:  python3 tools/harness/mutate-qm162.py
CAUGHT   = the run printed a real `FAIL  ` line.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), e.g. a load error.
"""
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.environ.get("QM_REPO", os.path.abspath(os.path.join(HERE, "..", "..")))
HARNESS = os.environ.get("QM_HARNESS", os.path.join(REPO, "tools", "harness"))
SRC = os.environ.get("QM_SRC", os.path.join(REPO, "src", "Facteur"))
MUT = os.environ.get("QM_MUT", os.path.join(REPO, "scratch", "qm-mut-qm162"))
NODE = os.environ.get("QM_NODE") or shutil.which("node") or "node"
NODE_PATH = os.environ.get(
    "QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

M = "Logic/Market.lua"
D = "Logic/Debug.lua"

MUTANTS = [
    # (a) the budget never adapts: the old 4 ms constant wins every frame
    ("A-budget-never-adapts", "market.lua", [
        (M, "    run.budget = NextBudget(budget, spent)",
            "    run.budget = K.sliceCap"),
    ]),
    # (b) two slices in one frame: the tick guard removed AND Pump reading a
    #     second slice in the same callback. Either half alone leaves the
    #     behaviour intact, so the mutant removes both.
    ("B-two-slices-in-one-frame", "market.lua", [
        (M, "    if run.tick == state.tick then\n"
            "        -- A caller tried to read twice in one frame. Refuse to stack the cost;\n"
            "        -- the caller that got `true` back schedules the next link.\n"
            "        run.defer = true\n"
            "        return true\n"
            "    end\n"
            "    run.tick = state.tick",
            "    run.tick = state.tick"),
        (M, "    local more = Slice(s, run)\n"
            "    if not more then return end\n"
            "    if Schedule(s, run) then return end",
            "    local more = Slice(s, run)\n"
            "    if more then more = Slice(s, run) end\n"
            "    if not more then return end\n"
            "    if Schedule(s, run) then return end"),
    ]),
    # (c) the cost numbers are decoration: print zeroes
    ("C-debug-numbers-zeroed", "market.lua", [
        (D, "            ms, math.floor(rows), per1k, math.floor(tonumber(cost.slices) or 0),\n"
            "            math.floor(tonumber(cost.wall) or 0), T(cost.wait))",
            "            0, 0, 0, 0, 0, T(cost.wait))"),
    ]),
    # (d) the primary fix removed: no scan-end listener, so the 4 s window is
    #     back and the read runs while Auctionator is still crunching
    ("D-listener-never-registered", "market.lua", [
        (M, "    if Listen() then\n        s.wait = \"complete\"",
            "    if false then\n        s.wait = \"complete\""),
    ]),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, os.path.join(dst, "src"))
    return os.path.join(dst, "src")


def apply(root, rel, old, new):
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8") as fh:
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
        [NODE, os.path.join(HARNESS, "run.js"), addon_dir,
         os.path.join(HARNESS, "harness.lua"), os.path.join(HARNESS, suite)],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return proc.stdout + proc.stderr


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, suite, edits in MUTANTS:
        root = fresh_copy(tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("APPLY FAILED %-32s (pattern gone from %s)" % (tag, rel))
                ok = False
                break
        if not ok:
            invalid += 1
            continue
        out = run_node(root, suite)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines if l.startswith("RUN error") or "LOAD FAILED" in l
                     or l.startswith("SYNTAX") or "load error" in l]
        if not passes and not fails:
            print("INVALID  %-32s suite did not run (%d output lines)" % (tag, len(lines)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        if fails:
            caught += 1
            print("CAUGHT   %-32s %d PASS / %d FAIL" % (tag, len(passes), len(fails)))
            for l in fails[:3]:
                print("         " + l[:170])
        else:
            survived += 1
            print("SURVIVED %-32s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
