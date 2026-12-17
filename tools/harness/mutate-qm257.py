#!/usr/bin/env python3
"""mutate-qm257.py -- the HOLDER side of the account's demand.

The player's sentence (2026-12-17): "toons mail to the bank alt: whatever is a
stock surplus they have, things to sell on the AH, things other toons need but
they don't." Only the first two legs existed: QM-194 mails a toon's surplus above
its OWN floor and QM-255 has the bank alt send a short toon's gap back out, but
nothing on a normal toon's side read ANOTHER toon's floor.

`Judge:HolderDemand` now turns the part of this toon's stock above its own floor
-- at most the account's remaining gap -- into `mail` rows for the bank alt.

Five defects put the report back -- each MUST be a named FAIL, never a load error:

  noholderleg   the pass is not called from Judge:Verdicts at all, so nothing on a
                normal toon's side reads the demand (the shipped state)
                -> "[64] (a) Brinwen holds 200, floor 0, Nocturne's gap 20 ->
                   ONE mail row of 20"
  gapignored    the amount ignores the gap and sends the whole surplus above the
                floor (200, not the 20 he asked for) -- postage for stock nobody
                wants
                -> the same line
  ownfloormissed the holder's OWN floor is not subtracted, so a floored toon
                double-sends on top of QM-194's row (200 instead of 150)
                -> "[64] (b) 200 held, floor 50, gap 300 -> 150 rides (the
                   surplus, once)"
  hardgates     the pass stops asking HardGate, so a bound / quest / equipment-set
                / conjured stack is mailed
                -> "[64] (c) bound / quest / equipment-set / conjured are never
                   supply"
  bounceback    the QM-100 ledger is dropped, so an item the bank alt SENT here is
                bounced straight back because somebody else is short of it
                -> "[64] (h) a stack the bank alt sent here stays here (QM-100)"

Run:  python3 tools/harness/mutate-qm257.py
CAUGHT   = a real `FAIL  <check name>` line naming the check above.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = a pattern is not in the file EXACTLY ONCE, or the suite did not run.
           An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Judge.lua: HolderDemand, HolderWord, Verdicts, HardGate
-- suite:   mailmoney.lua
"""
import os, shutil, subprocess, tempfile
import mutguard   # QM-253: a mutant run must reach its suite's end line to count

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

JUDGE = "/Logic/Judge.lua"

A_CHECK = "[64] (a) Brinwen holds 200, floor 0, Nocturne's gap 20 -> ONE mail row of 20"

# the pass wired into the scan
CALL_OLD = "    self:HolderDemand(rows, heldCache)"
CALL_NEW = "    -- self:HolderDemand(rows, heldCache)"

# the amount: at most the account's remaining gap
GAP_OLD = "local send = math.min(surplus, gap[id]) - (routedById[id] or 0)"
GAP_NEW = "local send = surplus - (routedById[id] or 0)"

# the holder's own floor is subtracted from what it can give
FLOOR_OLD = "local surplus = (heldById[id] or 0) - floorDo"
FLOOR_NEW = "local surplus = (heldById[id] or 0)"

# the mailbox's physical gates
GATES_OLD = "if id and gap[id] and HardGate(row) == nil then"
GATES_NEW = "if id and gap[id] then"

# QM-100: an item the bank alt sent here is never bounced back
BOUNCE_OLD = "local bounce = floorDo == 0 and SentByBank(id, bank) ~= nil"
BOUNCE_NEW = "local bounce = false"

MUTANTS = [
    ("noholderleg", JUDGE, CALL_OLD, CALL_NEW, A_CHECK),
    ("gapignored", JUDGE, GAP_OLD, GAP_NEW, A_CHECK),
    ("ownfloormissed", JUDGE, FLOOR_OLD, FLOOR_NEW,
     "[64] (b2) a floored stack the player called vendor mails 150, not 200"),
    ("hardgates", JUDGE, GATES_OLD, GATES_NEW,
     "[64] (c) bound / quest / equipment-set / conjured are never supply"),
    ("bounceback", JUDGE, BOUNCE_OLD, BOUNCE_NEW,
     "[64] (h) a stack the bank alt sent here stays here (QM-100)"),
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
    tmp = tempfile.mkdtemp(prefix="mut-qm257-")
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
