#!/usr/bin/env python3
"""mutate-orders-auctionator.py -- prove the QM-081 Auctionator suite is not vacuous.

-- anchors: Logic/Auctionator.lua: Sync, Wanted, Installed, SelectTab

Ten mutants, one broken tree each, one suite run -- `orders-auctionator`, the
suite that owns the shared list (Logic/Auctionator.lua + its UI/Orders.lua face).
QM-216 added H, so eight mutants; QM-228 added I and J.

  A  the record is found by POSITION (index 1) instead of by our name, so the
     sync rewrites a list the player owns -- mutant (a).
        -> must FAIL: [1] the player's other lists are byte-identical
  B  a sync always INSERTS a new record instead of updating ours, so duplicates
     pile up -- mutant (b).
        -> must FAIL: [2] a second sync changes nothing (same records, same order)
  C  an item whose name the client cannot answer is written as `item:<id>`, a
     name Auctionator's search will never match -- mutant (c).
        -> must FAIL: [7] the unresolved item is NOT written into the list
  D  the quantity is expressed by REPEATING the name, so Auctionator shows five
     identical rows to buy five stacks of -- mutant (d).
        -> must FAIL: [1] two DISTINCT items, one entry each (three orders)
  E  the "is Auctionator here?" guard removed, so the sync writes (and creates)
     a saved table for an addon that is not installed -- mutant (e).
        -> must FAIL: [5] the sync wrote nothing
  F  QM-212: the removal-when-the-feature-is-OFF branch skipped, so a stale
     `Facteur orders` record outlives Orders -- mutant (f).
        -> must FAIL: [13] with Orders OFF the sync REMOVES our record
  G  QM-212: the `names pending` guard removed, so a sync with nothing nameable
     goes on to the write path and DELETES the record already there -- mutant (g).
        -> must FAIL: [16] a pending name writes NOTHING (no partial write)
  H  QM-216: the Deficits read goes back to `state = "all"`, so a keep floor
     (`hold` with no `order`, requested == 0) leaks into the Auctionator list --
     mutant (h).
        -> must FAIL: [19] a floor-only row is NOT written into the list
  I  QM-228: the term carries the raw ORDER instead of the row's BUY number, so
     the player is sent to buy 20 when the bank alt already holds 5 -- mutant (i).
        -> must FAIL: [26] the term carries 12
  J  QM-228: the press writes the list but never selects the Shopping tab -- the
     half-trip the card exists to kill -- mutant (j).
        -> must FAIL: [25] ...the Shopping tab was selected through LibAHTab

Run:  python tools/harness/mutate-orders-auctionator.py
CAUGHT   = the run printed the ASSERTION the mutant was aimed at.
CAUGHT?  = it printed some other FAIL -- a broken tree, not proof of this rule.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), e.g. a load error or a pattern
           that moved (the sweep in mutations.sh treats that as a red gate).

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

REPO = "C:/Users/black/wow-addons/quartermaster"
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

A = "Logic/Auctionator.lua"
SUITE = "orders-auctionator"

FIND = ("    local at\n"
        "    for i = 1, #lists do\n"
        "        if lists[i].name == A.NAME then at = i break end\n"
        "    end")

INSERT = "    elseif not rec then"

PENDING = ('            elseif not name then\n'
           '                pending[#pending + 1] = id')

NAME_ADD = "                names[#names + 1] = name"

GUARD = ("    if not A.Installed() then\n"
         "        -- nothing is written and no table is created:")

# QM-212: the off branch's removal, and the guard that keeps a pending-only
# sync out of the write path (which would delete the record already there).
REMOVE_OFF = "        local removed = RemoveOurs()"

PENDING_GUARD = "    if distinct > 0 and #names == 0 then"

# QM-216: the Deficits read. `state = "open"` is the page's own rule; `"all"`
# brings every saved keep floor back in.
WANTED_CALL = '        local ok, got = pcall(orders.Deficits, nil, { state = "open" })'

# QM-228: the quantity a term carries, and the tab switch the press performs.
QUANTITY = "                qty[name] = math.max(0, math.floor(tonumber(row.buy) or 0))"

SELECT_TAB = "    local selected, tabWhy = A.SelectTab()"

MUTANTS = [
    ("A-other-list-rewritten", [
        (A, FIND,
         "    local at = 1\n"
         "    for i = 1, #lists do\n"
         "        if false then at = i break end\n"
         "    end"),
    ], "the player's other lists are byte-identical"),
    ("B-duplicates-per-sync", [
        (A, INSERT, "    elseif true then"),
    ], "exactly one record named 'Facteur orders'"),
    ("C-unresolved-name-written", [
        (A, PENDING,
         '            elseif not name then\n'
         '                names[#names + 1] = "item:" .. tostring(id)'),
    ], "[7] the unresolved item is NOT written into the list"),
    ("D-quantity-by-repetition", [
        (A, NAME_ADD,
         NAME_ADD + "\n"
         "                -- mutant: the count expressed by repeating the name\n"
         "                for _ = 2, math.max(1, tonumber(row.requested) or 1) do\n"
         "                    names[#names + 1] = name\n"
         "                end"),
    ], "[1] two DISTINCT items, one entry each (three orders)"),
    ("E-writes-without-auctionator", [
        (A, GUARD, "    if false then\n        -- nothing is written and no table is created:"),
    ], "[5] the sync wrote nothing"),
    ("F-stale-list-survives-off", [
        (A, REMOVE_OFF, "        local removed = false and RemoveOurs()"),
    ], "[13] with Orders OFF the sync REMOVES our record"),
    ("G-writes-while-names-pending", [
        (A, PENDING_GUARD, "    if false and distinct > 0 and #names == 0 then"),
    ], "[16] a pending name writes NOTHING (no partial write)"),
    ("H-floor-leaks-into-list", [
        (A, WANTED_CALL,
         '        local ok, got = pcall(orders.Deficits, nil, { state = "all" })'),
    ], "[19] a floor-only row is NOT written into the list"),
    ("I-order-instead-of-buy", [
        (A, QUANTITY,
         "                qty[name] = math.max(0, math.floor(tonumber(row.requested) or 0))"),
    ], "[26] the term carries 12"),
    ("J-no-tab-switch", [
        (A, SELECT_TAB, '    local selected, tabWhy = false, "the mutant skipped it"'),
    ], "[25] ...the Shopping tab was selected through LibAHTab"),
]


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua",
         HARNESS + "/" + suite + ".lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace",
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def fresh_copy(tag):
    dst = MUT + "/qm081-" + tag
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
    for tag, edits, must in MUTANTS:
        root = fresh_copy(tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("APPLY FAILED %-28s (pattern gone from %s)" % (tag, rel))
                ok = False
                break
        if not ok:
            invalid += 1
            continue
        out = run_node(root, SUITE)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines if l.startswith("RUN error") or "LOAD FAILED" in l
                     or l.startswith("SYNTAX") or "load error" in l]
        if not passes and not fails:
            print("INVALID  %-28s suite did not run (%d output lines)" % (tag, len(lines)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        named = [l for l in fails if must in l]
        if fails:
            caught += 1
            state = "CAUGHT  " if named else "CAUGHT? "
            print("%s %-28s %d PASS / %d FAIL  (%s)"
                  % (state, tag, len(passes), len(fails),
                     "named assertion" if named else "NOT the named assertion: " + must))
            for l in (named or fails)[:3]:
                print("         " + l[:170])
        else:
            survived += 1
            print("SURVIVED %-28s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0 and caught == len(MUTANTS)) else 1


if __name__ == "__main__":
    sys.exit(main())
