#!/usr/bin/env python3
"""mutate-qm122.py -- prove the item NAME index enforces its own rules.

QM-122 builds `Logic/ItemIndex.lua`: pools of item ids Facteur can already see,
names from the client's item cache, a bounded queue for the names the client
does not answer yet, and a search/resolve that never guesses. Each mutant is ONE
literal replacement in a copy of src; itemindex.lua must print a real
`FAIL  <check name>` line naming the check below.

  MA  the search is case-sensitive (Fold stops lowercasing)
  MB  Resolve picks the first of several matches (the guess)
  MC  a cold name is not filled in when ITEM_DATA_LOAD_RESULT arrives (Learn forgets it)
  MD  the per-tick ask budget is unbounded (the client is asked for the whole pool at once)
  ME  one throwing pool is not isolated (it takes the build down)
  MF  the index writes into the neighbour's price table
  MG  the name cache grows for ids no pool produced
  MH  the snapshot is empty while the names are resolved (so nothing is persisted)

QM-239 RE-AIMED four of these after QM-231 replaced the bounded `S.queue` with the
cursor drip (`Step`/`Schedule`, Q.perTick asks per tick, Q.tries per id, one
scheduled callback guarded by `S.scheduled`). The rules all still ship; only the
code that wears them moved:
  MC  Learn no longer rewrites S.names itself: it asks `Remember` and only
      notifies on a real change (`local learned = S.ids[id] and Remember(...)`).
      The mutant makes that answer false -- the name arrives and is dropped.
  MD  the queue cap (`#S.queue >= Q.qmax`) is gone with the queue. The live bound
      is the tick's own ask budget (`asked < Q.perTick`); unbounded means one
      tick asks the whole pool, which is the frame the player reported.
  MG  WriteName's guard reads the record (`local rec = S.ids[id]`), not the id
      directly; the mutant hands it a fresh record so an id no pool produced is
      written into the cache.
  MH  the snapshot ordering rule (S.ids assigned BEFORE the names resolve, so
      WriteName can persist them) survives; the old two-line pattern moved. The
      mutant assigns an EMPTY snapshot at the same point, which is what an
      "assigned after the resolution" build observes: nothing is written.

Run:  python tools/harness/mutate-qm122.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.
-- anchors: Logic/ItemIndex.lua: Fold, Resolve, Learn, Build, Held, WriteName, Schedule, Step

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

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm122"), "qm122")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

INDEX = "Logic/ItemIndex.lua"

FOLD_LOWER = '    local s = tostring(text or ""):lower()'
RESOLVE_ONE = "    if #hits == 1 then return hits[1] end"
# QM-239: QM-231 moved the fill from an inline S.names write into Remember().
LEARN_LINE = "    local learned = S.ids[id] and Remember(id, name) or false"
# QM-239: the bounded S.queue is gone; the live bound is the tick's ask budget.
ASK_BUDGET = "asked < Q.perTick and visits < Q.perTick * 32"
POOL_ISOLATION = "        local ok, set, why = pcall(reader)"
AUC_LOOP = "    local set, bad = {}, 0"
# QM-239: the guard now reads the pool record, not the id.
WRITE_GUARD = ("local function WriteName(id, name)\n"
               "    local rec = S.ids[id]\n"
               "    if not rec then return false end")
SNAP_ASSIGN = "    S.ids, S.order = pool, order"

# (tag, what, file, old, new, needle that must appear in a FAIL line)
MUTANTS = [
    ("MA", "the search is case-sensitive", INDEX, FOLD_LOWER,
     '    local s = tostring(text or "")',
     "[1] case-insensitive"),
    ("MB", "Resolve picks the first of several matches", INDEX, RESOLVE_ONE,
     "    if #hits >= 1 then return hits[1] end",
     "[2] an ambiguous name answers nil"),
    ("MC", "a cold name never lands on ITEM_DATA_LOAD_RESULT", INDEX, LEARN_LINE,
     "    local learned = false",
     "[3] it APPEARS once ITEM_DATA_LOAD_RESULT arrives"),
    ("MD", "the per-tick ask budget is unbounded", INDEX, ASK_BUDGET,
     "asked < 100000 and visits < Q.perTick * 32",
     "[4] the first tick made exactly 8 requests"),
    ("ME", "a throwing pool is not isolated", INDEX, POOL_ISOLATION,
     "        local ok, set, why = true, reader()",
     "[5] Syndicator throwing: no throw out of Search"),
    ("MF", "the index writes into the neighbour's price table", INDEX, AUC_LOOP,
     "    book.mutated = true\n" + AUC_LOOP,
     "[6] the Auctionator price table is byte-identical after a build/search"),
    ("MG", "the name cache grows for ids no pool produced", INDEX, WRITE_GUARD,
     "local function WriteName(id, name)\n    local rec = S.ids[id] or {}",
     "[3] a name for an id no pool produced is NOT cached"),
    ("MH", "the snapshot is empty while the names are resolved",
     INDEX, SNAP_ASSIGN, "    S.ids, S.order = {}, order",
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
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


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
