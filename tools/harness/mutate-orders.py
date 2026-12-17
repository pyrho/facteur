#!/usr/bin/env python3
"""mutate-orders.py -- prove the QM-080 Orders suite is not vacuous.

-- anchors: Logic/Orders.lua: Row_, Fill, Migrate
-- anchors: UI/Tabs.lua: TabKeys

Seven mutants, one broken tree each, one suite run -- `orders`, the suite that
owns the tab (Logic/Orders.lua + UI/Orders.lua).

  A  `have` counted twice: the bank alt's bags are added to the credit AND to
     the sum (the card's mutant (a)).
        -> must FAIL: [6] buy is 300, never 380
  B  a GUESSED price enters the cost total when no source answered (mutant (b)).
        -> must FAIL: [5] no price -> cost nil, price column '-'
  C  an over-cap order is still counted as buyable -- its cost goes into the
     total (mutant (c)).
        -> must FAIL: [7] the total EXCLUDES the over-cap order
  D  a SECOND in-transit ledger: the order row grows its own `sent` count next
     to ns.Credits (mutant (d)).
        -> must FAIL: [8] the order row keeps no `sent` field (no second tracker)
  E  a transaction call in the source (mutant (e), the §8 guardrail).
        -> must FAIL: [12] no SendMail() call anywhere
  F  the migration REWRITES `hold`, including a hold the player edited
     (mutant (f)).
        -> must FAIL: [3] an existing account row survives a re-run untouched
  G  the flag read but not honoured: the ORDERS tab is built anyway (the
     comment's mutant).
        -> must FAIL: [1] the window has three tabs

Run:  python tools/harness/mutate-orders.py
CAUGHT   = the run printed the ASSERTION the mutant was aimed at.
CAUGHT?  = it printed some other FAIL -- a broken tree, not proof of this rule.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), e.g. a load error.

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

L = "Logic/Orders.lua"
T = "UI/Tabs.lua"
SUITE = "orders"

HAVE = "    local have = (held or 0) + intransit"

NO_PRICE = ('    if not fits then\n'
            '        fit = "none"\n'
            '        priceText = "-"\n'
            '        capNote = "no price"')

OVER_CAP = ('        fit = "over"\n'
            '        priceText = ("%s ea > %s cap"):format(Short(fits.unit), Short(row.maxUnit))\n'
            '        capNote = "over cap"')

TOTAL_OVER = ('        elseif r.fit == "over" then t.overCap = t.overCap + 1\n'
              '        else')

SENT_FIELD = "                sent[#sent + 1] = { row = row, qty = qty }"

HOLD_SEED = '    db.stockVersion = 1'

FLAG = '        if ok and on then table.insert(keys, 2, "orders") end'

MUTANTS = [
    ("A-have-counted-twice", [
        (L, HAVE, "    local have = (held or 0) + intransit + (held or 0)"),
    ], "[6] buy is 300, never 380"),
    ("B-guessed-price-in-total", [
        (L, NO_PRICE,
         '    if not fits then\n'
         '        fit = "none"\n'
         '        priceText = "-"\n'
         '        cost = buy * 999\n'
         '        capNote = "no price"'),
    ], "[5] no price -> cost nil, price column '-'"),
    ("C-over-cap-still-buyable", [
        (L, TOTAL_OVER,
         '        elseif r.fit == "over" then t.overCap = t.overCap + 1\n'
         '            t.priced = t.priced + 1\n'
         '            t.cost = t.cost + (r.buy or 0) * (r.price or 0)\n'
         '        else'),
    ], "[7] the total EXCLUDES the over-cap order"),
    ("D-second-in-transit-ledger", [
        (L, "    local intransit = O.Mailed(toon, itemID)",
            "    local intransit = O.Mailed(toon, itemID) + (tonumber(row.sent) or 0)"),
        (L, SENT_FIELD,
         '                if type(ns.db.stock) == "table" and ns.db.stock[row.toonKey]\n'
         '                    and ns.db.stock[row.toonKey][row.itemKey] then\n'
         '                    local saved = ns.db.stock[row.toonKey][row.itemKey]\n'
         '                    saved.sent = (tonumber(saved.sent) or 0) + qty\n'
         '                end\n'
         + SENT_FIELD),
    ], "no second tracker"),
    ("E-transaction-call", [
        (L, "ns.Orders = O",
            'ns.Orders = O\n\n'
            '-- mutant: a transaction call in the tree (the §8 guardrail must fail)\n'
            'function O.__forbidden() SendMail("a", "b", "c") end'),
    ], "no SendMail() call anywhere"),
    ("F-migration-rewrites-hold", [
        (L, HOLD_SEED,
         '    db.stockVersion = 1\n'
         '    -- MUTANT F: the migration rewrites every stored hold, the player-edited one included\n'
         '    if type(db.stock) == "table" and type(db.stock["*"]) == "table" then\n'
         '        for _, row in pairs(db.stock["*"]) do\n'
         '            if type(row) == "table" then row.hold = 1 end\n'
         '        end\n'
         '    end'),
    ], "[3] an existing account row survives a re-run untouched"),
    ("G-flag-not-honoured", [
        (T, FLAG, '        table.insert(keys, 2, "orders")'),
    ], "[1] the window has three tabs"),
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
    dst = MUT + "/qm080-" + tag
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
                print("APPLY FAILED %-34s (pattern gone from %s)" % (tag, rel))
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
            print("INVALID  %-34s suite did not run (%d output lines)" % (tag, len(lines)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        named = [l for l in fails if must in l]
        if fails:
            caught += 1
            state = "CAUGHT  " if named else "CAUGHT? "
            print("%s %-34s %d PASS / %d FAIL  (%s)"
                  % (state, tag, len(passes), len(fails),
                     "named assertion" if named else "NOT the named assertion: " + must))
            for l in (named or fails)[:3]:
                print("         " + l[:170])
        else:
            survived += 1
            print("SURVIVED %-34s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0 and caught == len(MUTANTS)) else 1


if __name__ == "__main__":
    sys.exit(main())
