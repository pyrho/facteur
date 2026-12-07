#!/usr/bin/env python3
"""mutate-goldcredit.py -- prove tools/harness/goldcredit.lua is not vacuous.

-- anchors: Logic/Credits.lua: C.Total, MAX_AGE
-- anchors: UI/GoldGraph.lua: GoldGraph.TipText

QM-066 (mailing yourself is a credit, not a dip). Six mutants, one broken tree
each, one `goldcredit.lua` run:

  A  the account total ignores the credit (the purse-only total of the QM-060
     comment thread) -> must FAIL: the 14g 50s send is a 14g 50s cliff again.
  B  the chart adds the credit a second time (model total = snapshot total +
     credit) -> must FAIL: the header/first bar disagree with the account.
  C  the 30-day expiry never fires -> must FAIL: a dead mail credits the account
     forever, and the one chat line is never said.
  D  the accumulator is cleared against the SENDER's purse instead of the
     destination's -> must FAIL: Brinwen being flush (a sale) withdraws Amelia's
     credit -- the QM-060 sender-side bug in its new clothes.
  E  an untracked recipient is credited -> must FAIL: a gift to a stranger
     inflates the account.
  F  a LIVE purse does not supersede the guess -> must FAIL: logging the bank
     alt in leaves the optimistic number standing on top of her real one.

Run:  python tools/harness/mutate-goldcredit.py
CAUGHT   = the run printed a real `FAIL  ` line.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), e.g. a load error -- not a catch.
"""
import os
import shutil
import subprocess
import sys

REPO = "C:/Users/black/wow-addons/quartermaster"
HARNESS = REPO + "/tools/harness"
SRC = REPO + "/src/Facteur"
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

G = "Logic/Gold.lua"
C = "Logic/Credits.lua"
U = "UI/GoldGraph.lua"

# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("A-total-ignores-the-credit", [
        (G, "    snap.total = known + credit",
            "    snap.total = known"),
    ]),
    ("B-chart-adds-the-credit-twice", [
        (U, "        total = tonumber(snap.total) or 0,",
            "        total = (tonumber(snap.total) or 0) + (tonumber(snap.credit) or 0),"),
    ]),
    ("C-expiry-never-fires", [
        # QM-084: re-anchored. QM-066 put a `Valid(entry)` guard in front of the
        # age test, so the old pattern was gone. The rule is unchanged: a credit
        # that outlives MAX_AGE must stop counting.
        (C, "        elseif Valid(entry) and (now - (tonumber(entry.at) or 0)) > C.MAX_AGE then",
            "        elseif false then"),
    ]),
    ("D-cleared-on-the-senders-purse", [
        (C, "                read, value = ReadOf(per, entry.to)",
            "                read, value = ReadOf(per, \"Brinwen\")"),
    ]),
    ("E-stranger-credited", [
        (C, "    if not C.Tracked(to) then",
            "    if false then"),
    ]),
    ("F-live-read-does-not-supersede", [
        (C, "            if read and (liveRead or entry.base == nil or value ~= tonumber(entry.base)) then",
            "            if read and (entry.base == nil or value ~= tonumber(entry.base)) then"),
    ]),
]


def run_node(addon_dir):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/goldcredit.lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace",
    )
    return proc.stdout + proc.stderr


def fresh_copy(tag):
    dst = MUT + "/qm066credit-" + tag
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, old, new):
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    if text.count(old) != 1:
        return False
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text.replace(old, new, 1))
    return True


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, edits in MUTANTS:
        root = fresh_copy(tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("APPLY FAILED %-42s (pattern gone from %s)" % (tag, rel))
                ok = False
                break
        if not ok:
            invalid += 1
            continue
        out = run_node(root)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines if l.startswith("RUN error") or "LOAD FAILED" in l
                     or l.startswith("SYNTAX") or "load error" in l]
        if not passes and not fails:
            print("INVALID  %-42s suite did not run (%d output lines)" % (tag, len(lines)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        if fails:
            caught += 1
            print("CAUGHT   %-42s %d PASS / %d FAIL" % (tag, len(passes), len(fails)))
            for l in fails[:4]:
                print("         " + l[:170])
        else:
            survived += 1
            print("SURVIVED %-42s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
