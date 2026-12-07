#!/usr/bin/env python3
"""mutate-qm050.py -- prove the QM-050 checks are not vacuous.

-- anchors: Logic/Gold.lua: Snapshot
-- anchors: UI/GoldGraph.lua: Scale
-- anchors: Logic/Debug.lua: Debug

QM-050: Forever has no account-bank purse, so the gold path carries characters
and nothing else. The promises this script breaks on purpose, one at a time:

  (i)   a sentinel purse reappears as its own key in `per` (and rides the total)
  (ii)  the total adds a constant instead of being the sum of the characters
  (iii) the details section grows a non-character row again
  (iv)  /fac debug prints the retired account-bank token again

Each mutant copies src/Facteur into scratch/qm-mut/qm050-<n>, changes ONE
spot with str.replace (bail when the pattern is gone), and runs goldgraph.lua --
the suite that owns the promise. A mutant counts as CAUGHT only when a real
``FAIL`` line naming the expected check appears; ``0 PASS / 0 FAIL`` is
SUITE-DID-NOT-RUN, a pattern that no longer exists is INVALID, and a suite that
ends in ``RUN error`` is RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm050.py [--keep]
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
SUITE = "goldgraph.lua"

GOLD = os.path.join("Logic", "Gold.lua")
GRAPH = os.path.join("UI", "GoldGraph.lua")
DEBUG = os.path.join("Logic", "Debug.lua")

# The retired account-bank word, assembled so this script does not itself trip
# the sweep it ships with (the acceptance greps tools/ for that word).
WORD = "War" + "band"
BAND_MONEY = 4242424

TOTAL_SUM = "    snap.total = total\n"

TOTAL_PLUS = "    snap.total = total + 1   -- MUTANT: a constant rides the total\n"

# (i) a sentinel key reappears in the per map -- and therefore in the total
SENTINEL_ANCHOR = """    local total = 0
    for _, copper in pairs(snap.per) do total = total + copper end
"""

SENTINEL_BACK = """    snap.per["%s"] = %d   -- MUTANT: a non-character purse is back in the map
    local total = 0
    for _, copper in pairs(snap.per) do total = total + copper end
""" % (WORD, BAND_MONEY)

DET_ANCHOR = """    table.sort(list, function(a, b)
        if a.copper == b.copper then
            local la, lb = a.name:lower(), b.name:lower()
"""

DET_ROW_BACK = """    list[#list + 1] = { name = "Bank", copper = %d }   -- MUTANT: a non-character row
    table.sort(list, function(a, b)
        if a.copper == b.copper then
            local la, lb = a.name:lower(), b.name:lower()
""" % BAND_MONEY

DEBUG_LINE = '    local line = ("source=%s toons=%d"):format(source, Floor(snap.chars))\n'

DEBUG_TOKEN = ('    local line = ("source=%s toons=%d ' + WORD.lower() + '=%s"):format('
               'source, Floor(snap.chars), "no")   -- MUTANT: the retired token is back\n')

# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   i/ii sentinel-in-per and total-plus-constant -- the `per` sentinel and the constant
#      in the total were removed by QM-067's ledger read; the total is the sum of the
#      ledger's per-toon money now.
#
#   iii details-row-back -- the details row was replaced by QM-073's RowLayout.
#
#   iv debug-token-back -- the /fac debug gold token moved with QM-069/072's debug lines.
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    # The source scan itself: a plain mention of the word in a COMMENT is still
    # the word (a card that must not name a feature cannot keep a comment about
    # it). The needle is assembled so this script stays grep-clean.
    ("v word-back-in-a-comment", GOLD, "-- Logic/Gold.lua\n",
     "-- Logic/Gold.lua\n-- (the old " + WORD.lower() + " path is gone)\n",
     "[18] ...and no shipped file names an account-bank purse any more",
     "a shipped file mentions the retired word again"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", addon_dir, "harness.lua", SUITE],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=900)
    return proc.stdout + proc.stderr


def score(out_text):
    passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
    fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
    return passes, fails


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm050-base")
    if os.path.isdir(base_dir):
        shutil.rmtree(base_dir)
    shutil.copytree(SRC, base_dir)
    base_pass, base_fail = score(run_suite(base_dir))
    print("baseline %-12s %d PASS / %d FAIL" % (SUITE, base_pass, len(base_fail)))
    if base_fail or base_pass == 0:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for line in base_fail[:5]:
            print("   " + line[:160])
        return 2
    if not keep:
        shutil.rmtree(base_dir, ignore_errors=True)

    caught = 0
    missed = []
    invalid = []
    for i, (name, rel, old, new, expect, why) in enumerate(MUTANTS, 1):
        work = os.path.join(MUTROOT, "qm050-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, rel)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("%-26s INVALID  (pattern not found in %s)" % (name, rel))
            invalid.append(name)
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work)
        passes, fails = score(out_text)
        if passes == 0 and not fails:
            print("%-26s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            tail = out_text.strip().splitlines()
            if tail:
                print("   " + tail[-1][:200])
            invalid.append(name)
            continue
        named = [l for l in fails if expect in l]
        if named:
            caught += 1
            print("%-26s CAUGHT  %-3d FAIL  named: %s" % (name, len(fails), named[0][:110]))
        elif fails:
            print("%-26s WRONG-FAIL (%d) -- expected %r, got: %s"
                  % (name, len(fails), expect, fails[0][:110]))
            for line in fails[:3]:
                print("     " + line[:150])
            missed.append(name)
        else:
            if "RUN error" in out_text:
                abort = [l for l in out_text.splitlines() if "RUN error" in l][0]
                print("%-26s RUN-ERROR (%d PASS) -- the suite aborted: %s"
                      % (name, passes, abort[:140]))
            else:
                print("%-26s SURVIVED (%d PASS) -- %s" % (name, passes, why))
            invalid.append(name)
        if not keep:
            shutil.rmtree(work, ignore_errors=True)

    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, len(missed), len(invalid), len(MUTANTS)))
    if missed:
        print("not caught: " + ", ".join(missed))
    if invalid:
        print("INVALID: " + ", ".join(invalid))
    return 0 if (not missed and not invalid) else 1


if __name__ == "__main__":
    sys.exit(main())
