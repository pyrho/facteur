#!/usr/bin/env python3
"""mutate-qm087.py -- prove the reagent route is DOUBLE-GUARDED.

-- anchors: Logic/Judge.lua: Judge
-- anchors: Data/Prices.lua: TriedText

QM-087: Logic/Judge.lua's reagent branch is the player's rule ("always send
reagents to AH", 2026-12-01) and QM-023's "a material with no price is left
alone and never parked on the bank alt" is superseded for reagents. Two suites
must hold it, so a regression cannot slip through on one of them:

  M1  an unquoted reagent is parked in `look` again (QM-023's policy restored)
      -> must FAIL goldfoot.lua  ([7] no-quote reagent -> auction ...)
      -> must FAIL pricesgate.lua ([1] Mageweave Cloth 1x, no quote -> auction)
  M2  Prices.TriedText is deleted (the QM-041 source list becomes unreachable)
      -> must FAIL goldfoot.lua  ([7] QM-041: Prices.TriedText is reachable ...)

Run:  python tools/harness/mutate-qm087.py
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern was gone.
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm087")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

JUDGE = "Logic/Judge.lua"
PRICES = "Data/Prices.lua"

# (tag, [(file, old, new), ...], [(suite, needle-that-must-appear-in-a-FAIL), ...])
MUTANTS = [
    ("M1-unpriced-reagent-back-to-look", [
        (JUDGE,
         '        if ns.Prices and ns.Prices.AuctionatorReady and not ns.Prices.AuctionatorReady() then\n'
         '            return AuctionVerdict("reagent -> AH (Auctionator not loaded)", hint)\n'
         '        end\n'
         '        return AuctionVerdict("reagent -> AH (no Auctionator price yet)", hint)\n',
         '        return "look", "No AH price yet", nil, hint   -- MUTANT M1: the pile is back\n'),
    ], [
        ("goldfoot.lua", "[7] no-quote reagent -> auction"),
        ("pricesgate.lua", "no quote -> auction"),
    ]),
    ("M2-tried-text-unreachable", [
        (PRICES,
         'function Prices.TriedText(itemID, link)',
         'local function TriedTextGone(itemID)   -- MUTANT M2: the source list is gone'),
    ], [
        ("goldfoot.lua", "[7] QM-124: Prices.TriedText is reachable"),
    ]),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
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
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, edits, guards in MUTANTS:
        root = fresh_copy(tag)
        applied = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("INVALID  %-38s pattern gone from %s" % (tag, rel))
                applied = False
                break
        if not applied:
            invalid += 1
            continue
        m_invalid = m_survived = False
        for suite, needle in guards:
            out = run_node(root, suite)
            lines = out.splitlines()
            passes = [l for l in lines if l.startswith("PASS")]
            fails = [l for l in lines if l.startswith("FAIL")]
            run_error = [l for l in lines
                         if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
            named = [l for l in fails if needle in l]
            if not passes and not fails:
                print("INVALID  %-38s %-14s suite did not run" % (tag, suite))
                for l in run_error[:1]:
                    print("         " + l[:170])
                m_invalid = True
            elif named:
                print("CAUGHT   %-38s %-14s %d PASS / %d FAIL -- %s"
                      % (tag, suite, len(passes), len(fails), named[0][:110]))
            else:
                print("SURVIVED %-38s %-14s %d PASS / %d FAIL (no FAIL naming %r)"
                      % (tag, suite, len(passes), len(fails), needle))
                if fails:
                    print("         " + fails[0][:170])
                m_survived = True
        if m_invalid:
            invalid += 1
        elif m_survived:
            survived += 1
        else:
            caught += 1
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
