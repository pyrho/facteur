#!/usr/bin/env python3
"""mutate-qm101.py -- prove the blocked-floor rule, once around the loop.

QM-101: a floor every one of whose bag rows the pass skips (the player's keep /
vendor call, a soulbound item, a quest item) can never act. Recorded once in
Judge's pass and exposed by Judge.FloorStatus, it feeds the row hint, the
Settings shortfall column and /fac debug -- and a blocked floor is never
reported as a shortfall. The suite that owns the behaviour (ux4) must print a
real `FAIL  <check name>` line that NAMES the check below.

  MA  the pass never records the blocker            -> the lie returns everywhere
  MB  block on ANY skipped row, not on ALL of them  -> a mixed item (one bound
                                                       stack + one free stack)
                                                       loses the floor it still has
  MC  the row hint prints the short roster anyway   -> names toons Fill cannot serve

Run:  python tools/harness/mutate-qm101.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (the sweep fails on
           invalid > 0), never a skip.
-- anchors: Logic/Judge.lua: Judge.FloorStatus, floorBlocked
-- anchors: UI/Main.lua: Main.FloorHint
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm101"), "qm101")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

JUDGE = "Logic/Judge.lua"
MAIN = "UI/Main.lua"

# The literal each mutant replaces (must occur exactly once in its file).
RECORD = "        if n > 0 and floorSkipped[id] == n then floorBlocked[id] = floorWhy[id] end"
HINT = "    if type(status) == \"table\" and status.blocked then"

# (tag, what, file, old, new, needle that must appear in a FAIL line of ux4)
MUTANTS = [
    ("MA", "the pass never records the blocker (the lie returns)", JUDGE, RECORD,
     "        if n > 0 and floorSkipped[id] == n then floorBlocked[id] = nil end",
     "[16] the floor knows its every row is held"),
    ("MB", "blocked when ANY row is skipped, not when ALL are", JUDGE, RECORD,
     "        if n > 0 and (floorSkipped[id] or 0) > 0 then floorBlocked[id] = floorWhy[id] end",
     "[16] a mixed item is NOT blocked"),
    ("MC", "the row hint prints the short roster where the blocker belongs", MAIN, HINT,
     "    if false and status.blocked then",
     "[16] the row hint says the keep holds it"),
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
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], rel))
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
