#!/usr/bin/env python3
"""mutate-qm255.py -- a short toon's floor claims the bank alt's stack whatever
category the item sits in.

The player's rule (2026-12-17), verbatim: "A character being short on an item the
bank alt holds should ALWAYS override any other category this item belongs to."
`Judge:BankDemand` step 3 used to skip every row whose verdict was
mail/auction/disenchant AND every row the player had called keep/vendor/auction/
bank/look, so a priced trade good -- which Judge always routes `auction` -- could
never fill anybody's floor. The claimed test is now a NAMED recipient
(`Judge.DeliveryTo`), a floor's `parts`, or the quantity the player set on the
sink itself (`row.sinkKeep`); the physical gates are `HardGate` (equipment set,
conjured, bound, quest).

Four defects put the report back -- each MUST be a named FAIL, never a load error:

  auctionclaims  the old verdict disjunction comes back, so an `auction` stack
                 (every priced reagent) is "claimed" again and never rides
                 -> "[63] (a) a priced stack becomes the demand row"
  hardgates      the demand gate drops HardGate, so a bound / quest /
                 equipment-set / conjured stack is mailed anyway
                 -> "[63] (e) bound / quest / equipment-set / conjured are never
                    claimed"
  categoryveto   SkipReason's category half is used as the demand gate again, so
                 the player's own `keep` / `vendor` / `auction` call vetoes the
                 floor -- the other half of the same defect
                 -> "[63] (b) a `keep` call on the bank alt does not veto the
                    demand"
  sinkclaims     the `sinkKeep` mark is dropped, so the bank alt's own
                 "Keep 20 here (bank alt)" row (a QUANTITY the player set on the
                 sink) is handed to a short toon
                 -> "[63] (f) the bank alt's own `Keep 20 here (bank alt)` row
                    keeps its claim"

Run:  python3 tools/harness/mutate-qm255.py
CAUGHT   = a real `FAIL  <check name>` line naming the check above.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = a pattern is not in the file EXACTLY ONCE, or the suite did not run.
           An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Judge.lua: HardGate, BankDemand, ApplyKeepCounts, SkipReason
-- anchors (card spelling): src/Facteur/Logic/Judge.lua: Judge:BankDemand
-- suite:   mailmoney.lua

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died is INVALID, never SURVIVED and never
CAUGHT -- mutguard.guard_out() enforces it here.
"""
import os, shutil, subprocess, tempfile
import mutguard   # QM-253: a mutant run must reach its suite's end line to count

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

JUDGE = "/Logic/Judge.lua"

# the claimed test: a named recipient, a floor's parts, or the sink's own keep
CLAIMED_OLD = """            local claimed = Judge.DeliveryTo(row) ~= nil
                or row.sinkKeep == true"""

# the defect: an `auction` row is "claimed" because of its category
CLAIMED_AUCTION = """            local claimed = Judge.DeliveryTo(row) ~= nil
                or row.verdict == "auction"
                or row.sinkKeep == true"""

# the physical gates
GATES_OLD = "            if not claimed and HardGate(row) == nil then"
GATES_NEW = "            if not claimed then"

# ...and the category half of SkipReason used as the demand gate instead
GATES_CATEGORY = "            if not claimed and SkipReason(row, false) == nil then"

# the quantity the player set on the sink
SINK_OLD = "                or row.sinkKeep == true\n"
SINK_NEW = ""

MUTANTS = [
    ("auctionclaims", JUDGE, CLAIMED_OLD, CLAIMED_AUCTION,
     "[63] (a) a priced stack becomes the demand row"),
    ("hardgates", JUDGE, GATES_OLD, GATES_NEW,
     "[63] (e) bound / quest / equipment-set / conjured are never claimed"),
    ("categoryveto", JUDGE, GATES_OLD, GATES_CATEGORY,
     "[63] (b) a `keep` call on the bank alt does not veto the demand"),
    ("sinkclaims", JUDGE, SINK_OLD, SINK_NEW,
     "[63] (f) the bank alt's own `Keep 20 here (bank alt)` row keeps its claim"),
]

SUITES = ["mailmoney.lua"]


def run(src):
    env = dict(os.environ, NODE_PATH=NODE_PATH)
    passes, fails, out, cut = [], [], "", []
    for suite in SUITES:
        p = subprocess.run([NODE, HARNESS + "/run.js", src, HARNESS + "/harness.lua",
                            HARNESS + "/" + suite],
                           cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
        # QM-253: a suite that stopped before its own end line has no scoreable
        # evidence; the guard hands back one RUN error line and we name it here.
        text = mutguard.guard_out(p)
        if not mutguard.is_complete(text):
            cut.append(suite)
        out += text
        passes += [x for x in text.splitlines() if x.startswith("PASS")]
        fails += [x for x in text.splitlines() if x.startswith("FAIL")]
    return passes, fails, out, cut


def main():
    tmp = tempfile.mkdtemp(prefix="mut-qm255-")
    try:
        base = tmp + "/base"
        shutil.copytree(SRC, base)
        passes, fails, out, cut = run(base)
        print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
        if not passes or fails or cut or "RUN error" in out:
            print("BASELINE IS NOT GREEN -- refusing to score mutants")
            return 2
        caught = survived = invalid = 0
        for name, target, old, new, needle in MUTANTS:
            dst = tmp + "/" + name
            shutil.copytree(SRC, dst)
            path = dst + target
            text = open(path, encoding="utf-8").read()
            if text.count(old) != 1:
                print("INVALID %s: needle count=%d" % (name, text.count(old)))
                invalid += 1
                continue
            open(path, "w", encoding="utf-8").write(text.replace(old, new, 1))
            ps, fs, result, cuts = run(dst)
            hit = next((line for line in fs if needle in line), None)
            if cuts:
                print("INVALID %s: %s stopped before its end line (nothing scoreable)"
                      % (name, ", ".join(cuts)))
                invalid += 1
            elif hit:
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
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    raise SystemExit(main())
