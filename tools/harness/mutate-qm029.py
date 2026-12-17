#!/usr/bin/env python3

"""
-- anchors: Logic/Judge.lua: Judge
-- anchors: UI/Main.lua: Main

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
"""mutate-qm029.py -- prove tools/harness/qm029.lua is not vacuous.

Each mutant copies src/Facteur into scratch/qm-mut/qm029-<n>, changes
ONE line, and runs the qm029 suite against that copy. A mutant counts as CAUGHT
only when the suite prints a real ``FAIL`` line for it; ``0 PASS / 0 FAIL`` is
reported as SUITE-DID-NOT-RUN, never as caught (the suite must have run).

    python3 tools/harness/mutate-qm029.py [--keep]
"""
import os
import shutil
import subprocess
import sys

import mutguard   # QM-253: a mutant run must reach its suite's end line to count

# QM-155: resolve off this file, not one operator's home. A Windows default here
# made the copies land at C:\c\Users\... on the gateway, and the relocation kept a
# literal backslash inside the filename (`Logic\Judge.lua`), so the script died on
# the first mutant before printing a summary. QM_SRC / QM_HARNESS / QM_MUT /
# QM_NODE / QM_NODE_MODULES still win -- the sweep hands a frozen export in.
IS_WIN = (os.name == "nt")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO_DEFAULT = ("C:/Users/black/wow-addons/quartermaster" if IS_WIN
                else os.path.dirname(os.path.dirname(HERE)))
REPO = os.environ.get("QM_REPO") or REPO_DEFAULT
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
MODULES = (os.environ.get("QM_NODE_MODULES")
           or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
               else "/home/pyrho/.local/facteur-tooling/node_modules"))
MUTROOT = os.environ.get("QM_MUT") or os.path.join(REPO, "scratch", "qm-mut")

# (name, file, original, replacement, what it breaks)
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("A auction-always-local",
     "Logic/Judge.lua",
     '    return "auction", reason .. " -> bank alt", bank, hint',
     '    return "auction", reason, nil, hint',
     "the AH category never leaves the bags (no destination, no reason suffix)"),
    ("B routes-on-the-bank-alt",
     "Logic/Judge.lua",
     "    if IsMe(bank) then return nil end",
     "    if false then return nil end",
     "the bank alt mails its own AH stock to itself"),
    ("C mailtargets-ignores-auction",
     "UI/Main.lua",
     "        local to = Judge.DeliveryTo(r)",
     '        local to = (VerdictOf(r) == "mail") and Judge.DeliveryTo(r) or nil',
     "MailTargets / Fill forget the routed AH rows (no name, no delivery)"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    node_dir = os.path.dirname(NODE)
    env["PATH"] = ((node_dir + os.pathsep + env.get("PATH", "")) if node_dir
                   else env.get("PATH", ""))
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        [NODE, "run.js", addon_dir, "harness.lua", "qm029.lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm029-base")
    if os.path.isdir(base_dir):
        shutil.rmtree(base_dir)
    shutil.copytree(SRC, base_dir)
    base_out = run_suite(base_dir)
    base_pass = sum(1 for l in base_out.splitlines() if l.startswith("PASS"))
    base_fail = sum(1 for l in base_out.splitlines() if l.startswith("FAIL"))
    print("baseline: %d PASS / %d FAIL" % (base_pass, base_fail))
    if base_fail or base_pass == 0:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        print(base_out[-3000:])
        return 2

    caught = 0
    survived = 0
    invalid = 0
    for i, (name, rel, old, new, why) in enumerate(MUTANTS, 1):
        work = os.path.join(MUTROOT, "qm029-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, rel)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("%-30s INVALID  (pattern not found in %s)" % (name, rel))
            invalid += 1
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work)
        passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
        fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
        if passes == 0 and not fails:
            print("%-30s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            invalid += 1
            tail = out_text.strip().splitlines()
            if tail:
                print("   " + tail[-1][:200])
            continue
        if fails:
            caught += 1
            print("%-30s CAUGHT  %-4d FAIL  first: %s" % (name, len(fails), fails[0][:110]))
            for line in fails[:3]:
                print("     " + line[:150])
        else:
            survived += 1
            print("%-30s SURVIVED (%d PASS) -- %s" % (name, passes, why))
        if not keep:
            shutil.rmtree(work, ignore_errors=True)

    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
