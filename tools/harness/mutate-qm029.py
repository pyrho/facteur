#!/usr/bin/env python3

"""
-- anchors: Logic/Judge.lua: Judge
-- anchors: UI/Main.lua: Main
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

REPO = r"C:\Users\black\wow-addons\quartermaster"
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
SCRATCH = r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
NODE = r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64"
MODULES = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")
MUTROOT = os.environ.get("QM_MUT", os.path.join(SCRATCH, "qm-mut"))

# (name, file, original, replacement, what it breaks)
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("A auction-always-local",
     r"Logic\Judge.lua",
     '    return "auction", reason .. " -> bank alt", bank, hint',
     '    return "auction", reason, nil, hint',
     "the AH category never leaves the bags (no destination, no reason suffix)"),
    ("B routes-on-the-bank-alt",
     r"Logic\Judge.lua",
     "    if IsMe(bank) then return nil end",
     "    if false then return nil end",
     "the bank alt mails its own AH stock to itself"),
    ("C mailtargets-ignores-auction",
     r"UI\Main.lua",
     "        local to = Judge.DeliveryTo(r)",
     '        local to = (VerdictOf(r) == "mail") and Judge.DeliveryTo(r) or nil',
     "MailTargets / Fill forget the routed AH rows (no name, no delivery)"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", (addon_dir if os.name == "posix" else addon_dir.replace("/", "\\")), "harness.lua", "qm029.lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return proc.stdout + proc.stderr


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
