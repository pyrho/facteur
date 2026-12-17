#!/usr/bin/env python3
"""mutate-qm194.py -- a toon's SURPLUS above its own STOCK floor mails back.

Field case: Brinwen holds 47 Nightfin Soup against her own per-character floor
of 20 (`ns.db.stock.brinwen["13931"].hold`), so her client keeps 20 and mails
the other 27 to the bank alt. Six defects would put the old answer back, and
each has a named check below (all in tools/harness/mailmoney.lua):

  minpert   the cap is read from `ns.db.keepCounts` (a global cap) instead of
            the toon's own per-character `hold`, so a floor set on the STOCK
            page caps nothing
            -> "[30] 47 held against a floor of 20: exactly 27 goes back ..."
  sentwins  QM-100's "sent here by" ledger keeps the whole lot again, so the
            surplus never comes back
            -> "[30] 47 held against a floor of 20: exactly 27 goes back ..."
  floormail the floor units themselves are mailed (the cap is applied as ">="),
            so the toon under-sends below its own floor
            -> "[30] ...the floor's own 20 stay in the bags"
  second    a second stock table is written beside `ns.db.stock`
            -> "[30] ...no second stock book is written (one model, one table)"
  skipguard bound / quest / equipment-set / override rows stop being skipped
            -> "[34] bound / quest / equipment-set / route-override rows keep ..."
  autofill  the pass attaches a mail itself instead of staging rows
            -> "[30] ...the scan itself mails nothing (one click, one fill)"

Run:  python3 tools/harness/mutate-qm194.py
CAUGHT   = a real `FAIL  <check name>` line naming the check above.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = a pattern is not in the file EXACTLY ONCE, or the suite did not run.
           An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Judge.lua: ApplyKeepCounts, ownFloor, capOwn, sentBy, ownPass, OwnFloorPass
-- suite:   mailmoney.lua

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
import os, shutil, subprocess, tempfile
import mutguard   # QM-253: a mutant run must reach its suite's end line to count

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

JUDGE = "/Logic/Judge.lua"

MINPERT_OLD = "                        local n = tonumber(saved.hold)"
MINPERT_NEW = "                        local n = tonumber((ns.db.keepCounts or {})[id])"

SENTWINS_OLD = "            elseif sentBy and not capOwn then"
SENTWINS_NEW = "            elseif sentBy then"

FLOORMAIL_OLD = "                elseif already + count > cap then"
FLOORMAIL_NEW = "                elseif already + count >= cap then"

SECOND_OLD = "                                own[id] = math.floor(n)"
SECOND_NEW = ("                                own[id] = math.floor(n)\n"
              "                                ns.db.ownFloors = ns.db.ownFloors or {}\n"
              "                                ns.db.ownFloors[id] = own[id]")

SKIPGUARD_OLD = "        local ownFloor = (not blocked and not onBankAlt and id) and own[id] or nil"
SKIPGUARD_NEW = "        local ownFloor = (not onBankAlt and id) and own[id] or nil"

AUTOFILL_OLD = """                seen[id] = already + count
                -- QM-194: the dump's record"""
AUTOFILL_NEW = """                seen[id] = already + count
                if ns.Mail and type(ns.Mail.Fill) == "function" then
                    pcall(ns.Mail.Fill, ns.Mail, { to = bank, items = {} })
                end
                -- QM-194: the dump's record"""

REQUIRED_OLD = "                        local okRow, saved = pcall(rowFor, preMe, id)"
REQUIRED_NEW = "                        local okRow, saved = true, rowFor(preMe, id)"

MUTANTS = [
    ("minpert", MINPERT_OLD, MINPERT_NEW,
     "[30] 47 held against a floor of 20: exactly 27 goes back to the bank alt"),
    ("sentwins", SENTWINS_OLD, SENTWINS_NEW,
     "[30] 47 held against a floor of 20: exactly 27 goes back to the bank alt"),
    ("floormail", FLOORMAIL_OLD, FLOORMAIL_NEW,
     "[30] ...the floor's own 20 stay in the bags"),
    ("second", SECOND_OLD, SECOND_NEW,
     "[30] ...no second stock book is written (one model, one table)"),
    ("skipguard", SKIPGUARD_OLD, SKIPGUARD_NEW,
     # QM-205: QM-200 reworded this label ("override rows" -> "route-override
     # rows") when the keep call stopped being a blanket veto. The guard is
     # intact and still fails here; only the expected string was stale, which
     # reads as SURVIVED. Never relax the check -- track the label.
     "[34] bound / quest / equipment-set / route-override rows keep their verdict"),
    ("autofill", AUTOFILL_OLD, AUTOFILL_NEW,
     "[30] ...the scan itself mails nothing (one click, one fill)"),
    ("required", REQUIRED_OLD, REQUIRED_NEW,
     "[36] Orders throwing: the scan still runs and caps nothing"),
]


def run(src):
    env = dict(os.environ, NODE_PATH=NODE_PATH)
    p = subprocess.run([NODE, HARNESS + "/run.js", src, HARNESS + "/harness.lua",
                        HARNESS + "/mailmoney.lua"],
                       cwd=HARNESS, env=env, capture_output=True, text=True, timeout=300)
    out = mutguard.guard_out(p)
    return ([x for x in out.splitlines() if x.startswith("PASS")],
            [x for x in out.splitlines() if x.startswith("FAIL")], out)


def main():
    tmp = tempfile.mkdtemp(prefix="mut-qm194-")
    try:
        base = tmp + "/base"
        shutil.copytree(SRC, base)
        passes, fails, out = run(base)
        print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
        if not passes or fails or "RUN error" in out:
            print("BASELINE IS NOT GREEN -- refusing to score mutants")
            return 2
        caught = survived = invalid = 0
        for name, old, new, needle in MUTANTS:
            dst = tmp + "/" + name
            shutil.copytree(SRC, dst)
            path = dst + JUDGE
            text = open(path, encoding="utf-8").read()
            if text.count(old) != 1:
                print("INVALID %s: needle count=%d" % (name, text.count(old)))
                invalid += 1
                continue
            open(path, "w", encoding="utf-8").write(text.replace(old, new, 1))
            ps, fs, result = run(dst)
            hit = next((line for line in fs if needle in line), None)
            if hit:
                print("CAUGHT %s: %s" % (name, hit))
                caught += 1
            elif not ps:
                print("INVALID %s: the suite did not RUN (%s)" % (name, result.strip()[-160:]))
                invalid += 1
            else:
                print("SURVIVED %s: named failure missing (%d PASS / %d FAIL)"
                      % (name, len(ps), len(fs)))
                survived += 1
        print("caught=%d survived=%d invalid=%d of %d"
              % (caught, survived, invalid, len(MUTANTS)))
        return 0 if caught == len(MUTANTS) and (survived + invalid) == 0 else 1
    finally:
        shutil.rmtree(tmp)


if __name__ == "__main__":
    raise SystemExit(main())
