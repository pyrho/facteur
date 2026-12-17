#!/usr/bin/env python3
"""mutate-qm196.py -- a per-toon STOCK floor is DEMAND from the bank alt.

Field report (live 71346, addon 0.29.32): Brinwen's STOCK row said floor 20 of
16971 (Clamlette Surprise) and she held none; the bank alt Amelia held two 20x
stacks judged `vendor` and FILL MAIL sent nothing, because a per-toon `hold` was
display only. `Judge:BankDemand` turns the gap into `mail` rows. Eight defects
would put the report back -- each MUST be a named FAIL, never a load error:

  floorfrommin  the floor comes from ns.db.minPerToon (the everyone-floor) instead
                of the destination's OWN per-toon row
                -> "[45] bank alt, floor 20, held 0: ONE mail row of 20 to Brinwen"
  floorfromstar the migration's "*" account row is read as the per-toon floor
                -> "[45] the account row's hold never becomes the per-toon floor"
  heldunknown0  an unanswerable `held` is read as 0, fabricating a full-gap mail
                -> "[49] Syndicator throws: no mail row, no fabricated shortfall"
                QM-236 added the row's own `reason` inside the else branch, so the
                re-aim keeps the block's tail and replaces only the unknown branch.
  secondbook    the pass writes a second ledger beside ns.db.stock
                -> "[45] ...no second stock book and no order row"
  mailgates     the demand gate is dropped, so a bound / quest / equipment-set
                stack is mailed anyway (QM-255 re-aim: the gate is HardGate now,
                and a player CATEGORY is deliberately not one)
                -> "[50] bound / quest / equipment-set stacks are never demanded"
  autofill      the scan mails by itself instead of staging one row per click
                -> "[45] ...the scan itself mails nothing (one click, one fill)"
  perstack      the gap is spent per STACK, so two 20-stacks send 40 for a
                20-unit gap (the cap then hides it in sendCount, not in the reason)
                -> "[45] ...and the other stack keeps its verdict (20 units vendor)"
  selfmail      the toon playing (the bank alt) is its own demand
                -> "[45] the bank alt's own floor never mails to itself"

Run:  python3 tools/harness/mutate-qm196.py
CAUGHT   = a real `FAIL  <check name>` line naming the check above.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = a pattern is not in the file EXACTLY ONCE, or the suite did not run.
           An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Judge.lua: BankDemand, BankDemandPass, CapWord, SkipReason
-- anchors (card spelling): src/Facteur/Logic/Judge.lua: Judge:BankDemand
-- suite:   mailmoney.lua

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.

The per-suite cut list below uses `mutguard.is_complete`: a runner that grows a
second suite keeps `if not passes` from firing on the healthy suite's PASS
lines, and the named suite is what makes the run INVALID instead.
"""
import os, shutil, subprocess, tempfile
import mutguard   # QM-253: a mutant run must reach its suite's end line to count

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

JUDGE = "/Logic/Judge.lua"

# the floor read: the destination's OWN per-toon row, never the everyone-floor
HOLD_OLD = '        local hold = type(savedRow) == "table" and tonumber(savedRow.hold) or nil'

FLOORMIN_NEW = '        local hold = (floors and id and tonumber(floors[id])) or nil'

FLOORSTAR_NEW = ('        local hold = (type(ns.db.stock) == "table" and type(ns.db.stock["*"]) == "table"\n'
                 '            and type(ns.db.stock["*"][tostring(id)]) == "table"\n'
                 '            and tonumber(ns.db.stock["*"][tostring(id)].hold)) or nil')

# held: false (cannot answer) is NOT a zero
# QM-205: QM-199 (fa39480) lifted Judge:BankDemand's step 1+2 into
# `Judge.Demand`, so the unknown list is now a field of the returned table
# (`out.unknown`) instead of a local. Same rule, same sentence -- only the
# scope changed.
HELD_OLD = """            if h == false then
                out.unknown[#out.unknown + 1] = CapWord(ShortName(d.toon), d.floor, nil, 0)
            else
                d.held = h
                d.gap = math.max(0, d.floor - h)"""

HELD_NEW = """            if h == false then
                d.held, d.gap = 0, d.floor
                d.reason = CapWord(ShortName(d.toon), d.floor, 0, d.floor)
            else
                d.held = h
                d.gap = math.max(0, d.floor - h)"""

# the mailbox's own gates
# QM-255 re-aim: the demand gate now asks HardGate (the physical kinds) instead of
# SkipReason's category half -- a `keep` / `vendor` / `auction` call no longer
# vetoes a short toon's floor. The mutant is the same defect (no gate at all).
GATES_OLD = "            if not claimed and HardGate(row) == nil then"
GATES_NEW = "            if not claimed then"

# a second ledger beside ns.db.stock
BOOK_OLD = "                        bankPass.rows = bankPass.rows + 1"
BOOK_NEW = ('                        ns.db.demand = ns.db.demand or {}\n'
            '                        ns.db.demand[id] = want\n'
            '                        bankPass.rows = bankPass.rows + 1')

# the one-click rule: the scan stages a row, it never sends
FILL_OLD = "                        bankPass.rows = bankPass.rows + 1"
# QM-255: `Mail:Fill` is a METHOD (Mail:Fill(delivery)). The old mutant called it
# with the dot, so `delivery` was nil and the suite died at Mail.lua:409 AFTER
# [45] had already failed -- under QM-253's end-line guard that run is INVALID,
# not CAUGHT. The mutant now drives the real call shape.
FILL_NEW = ('                        if ns.Mail and ns.Mail.Fill then\n'
            '                            ns.Mail:Fill({ to = d.toon, items = pieces })\n'
            '                        end\n'
            '                        bankPass.rows = bankPass.rows + 1')

# the gap is per (toon, item), never per stack
STACK_OLD = """                    for _, pc in ipairs(pool) do
                        if want >= gap then break end
                        local take = math.min(pc.left, gap - want)"""
STACK_NEW = """                    for _, pc in ipairs(pool) do
                        local take = math.min(pc.left, gap)"""

# the sender is never its own demand
# QM-205: the same rule, re-aimed at QM-199's `Judge.Demand(skipName)`: the
# pass hands its own name in instead of reading `me` from an upvalue.
SELF_OLD = "                and not (skipName and ns.SameToon(name, skipName)) then"
SELF_NEW = "                then"

MUTANTS = [
    ("floorfrommin", JUDGE, HOLD_OLD, FLOORMIN_NEW,
     "[45] bank alt, floor 20, held 0: ONE mail row of 20 to Brinwen"),
    ("floorfromstar", JUDGE, HOLD_OLD, FLOORSTAR_NEW,
     "[45] the account row's hold never becomes the per-toon floor"),
    ("heldunknown0", JUDGE, HELD_OLD, HELD_NEW,
     "[49] Syndicator throws: no mail row, no fabricated shortfall"),
    ("secondbook", JUDGE, BOOK_OLD, BOOK_NEW,
     "[45] ...no second stock book and no order row"),
    ("mailgates", JUDGE, GATES_OLD, GATES_NEW,
     "[50] bound / quest / equipment-set stacks are never demanded"),
    ("autofill", JUDGE, FILL_OLD, FILL_NEW,
     "[45] ...the scan itself mails nothing (one click, one fill)"),
    ("perstack", JUDGE, STACK_OLD, STACK_NEW,
     "[45] ...and the other stack keeps its verdict (20 units vendor)"),
    ("selfmail", JUDGE, SELF_OLD, SELF_NEW,
     "[45] the bank alt's own floor never mails to itself"),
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
        # evidence; the guard hands back one RUN error line and we name it here,
        # because `passes` also carries the OTHER suite's lines.
        text = mutguard.guard_out(p)
        if not mutguard.is_complete(text):
            cut.append(suite)
        out += text
        passes += [x for x in text.splitlines() if x.startswith("PASS")]
        fails += [x for x in text.splitlines() if x.startswith("FAIL")]
    return passes, fails, out, cut


def main():
    tmp = tempfile.mkdtemp(prefix="mut-qm196-")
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
