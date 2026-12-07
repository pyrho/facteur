#!/usr/bin/env python3
"""mutate-qm122.py -- prove the item NAME index enforces its own rules.

QM-122 builds `Logic/ItemIndex.lua`: pools of item ids Facteur can already see,
names from the client's item cache, a bounded queue for the names the client
does not answer yet, and a search/resolve that never guesses. Each mutant is ONE
literal replacement in a copy of src; itemindex.lua must print a real
`FAIL  <check name>` line naming the check below.

  MA  the search is case-sensitive (Fold stops lowercasing)
  MB  Resolve picks the first of several matches (the guess)
  MC  a cold name is not filled in when ITEM_DATA_LOAD_RESULT arrives
  MD  the load-request queue is unbounded
  ME  one throwing pool is not isolated (it takes the build down)
  MF  the index writes into the neighbour's price table
  MG  the name cache grows for ids no pool produced

Run:  python tools/harness/mutate-qm122.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (the sweep fails on
           invalid > 0), never a skip.
-- anchors: Logic/ItemIndex.lua: Fold, Resolve, Learn, Queue, Build, Held, WriteName
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm122"), "qm122")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

INDEX = "Logic/ItemIndex.lua"

FOLD_LOWER = '    local s = tostring(text or ""):lower()'
RESOLVE_ONE = "    if #hits == 1 then return hits[1] end"
LEARN_FILL = ("    if S.ids[id] and S.names[id] ~= name then S.names[id] = name end\n"
              "    Notify()")
QUEUE_CAP = "    if #S.queue >= Q.qmax then"
POOL_ISOLATION = "        local ok, set, why = pcall(reader)"
AUC_LOOP = "    local set, bad = {}, 0"
NAME_GUARD = "    if not S.ids[id] then return false end"
SNAPSHOT_FIRST = ("    S.ids, S.order = pool, order\n"
                  "    local names, pending = {}, 0")

# (tag, what, file, old, new, needle that must appear in a FAIL line)
MUTANTS = [
    ("MA", "the search is case-sensitive", INDEX, FOLD_LOWER,
     '    local s = tostring(text or "")',
     "[1] case-insensitive"),
    ("MB", "Resolve picks the first of several matches", INDEX, RESOLVE_ONE,
     "    if #hits >= 1 then return hits[1] end",
     "[2] an ambiguous name answers nil"),
    ("MC", "a cold name never lands on ITEM_DATA_LOAD_RESULT", INDEX, LEARN_FILL,
     "    Notify()",
     "[3] it APPEARS once ITEM_DATA_LOAD_RESULT arrives"),
    ("MD", "the load-request queue is unbounded", INDEX, QUEUE_CAP,
     "    if false then",
     "[9] name requests for 15000 cold keys are bounded by the queue cap"),
    ("ME", "a throwing pool is not isolated", INDEX, POOL_ISOLATION,
     "        local ok, set, why = true, reader()",
     "[5] Syndicator throwing: no throw out of Search"),
    ("MF", "the index writes into the neighbour's price table", INDEX, AUC_LOOP,
     "    book.mutated = true\n" + AUC_LOOP,
     "[6] the Auctionator price table is byte-identical after a build/search"),
    ("MG", "the name cache grows for ids no pool produced", INDEX, NAME_GUARD,
     "    if false then return false end",
     "[3] a name for an id no pool produced is NOT cached"),
    ("MH", "the snapshot is assigned only after the names are resolved",
     INDEX, SNAPSHOT_FIRST, "    local names, pending = {}, 0",
     "[1] the first build writes the names it resolved into ns.db.itemNames"),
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
        out = run_node(root, "itemindex.lua")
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
