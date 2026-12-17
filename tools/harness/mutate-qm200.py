#!/usr/bin/env python3
"""mutate-qm200.py -- a `keep` override must not block the per-toon floor's surplus.

Field case (Brinwen, 0.29.33): 20 + 12 Mageweave Bandage (8544) against her own
STOCK floor of 20, `keep` override on the item because the automatic verdict was
`vendor` -- nothing mailed. The rule this card adds: a `keep` call is a ROUTE
veto, the toon's floor is the QUANTITY, so both apply and the surplus ships.

Two defects would put the old answer back (both in tools/harness/mailmoney.lua):

  exempt       the new exemption is dropped -- `SkipReason` answers "override"
               for every classified row again, so the floor never caps it
               -> "[55] floor 20 + 32 held: the straddling stack mails 12 and
                  keeps 20"
  nofloorgate  the CONTROL: the exemption is lifted for every `keep` call, with
               or without a floor. The player's keep-without-floor case then
               stops being a skipped row (it is not capped either -- there is no
               floor to cap it with), so only the pass's own counter can see it
               -> "[54] ...the cap pass still leaves that row alone (it is a
                  skipped row)"

Round 1's review found a third defect, in the HALF the mailmoney suite cannot
see: the right-click entry that clears the call (`Judge.FloorNote`) promised a
mail in states where the cap pass does not mail (a route override, no bank alt,
the bank alt itself, a soulbound row). The ux2 suite pins those labels:

  floornote    FloorNote's gates are dropped, so the label is built from
               (floor, held) alone again
               -> "[9] a vendor call with a floor keeps the plain label
                  (nothing mails)"

QM-204 found the per-STACK half of the same promise: `held` summed EVERY row of
the item, so a soulbound SIBLING stack inflated the mail the label named.

  heldsibling  FloorNote's `held` drops SkipReason (the cap pass's own gate), so
               the bound 20-stack counts toward the surplus again
               -> "[9] a bound sibling stack does not count toward the floor's
                  mail"

Run:  python3 tools/harness/mutate-qm200.py
CAUGHT   = a real `FAIL  <check name>` line naming the check above.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = a pattern is not in the file EXACTLY ONCE, or the suite did not run.
           An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Judge.lua: SkipReason, PlayerOverride, ApplyKeepCounts, CapSentence, FloorNote
-- suite:   mailmoney.lua (the rule) + ux2.lua (the menu label)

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

EXEMPT_OLD = "        if not (ov.verdict == \"keep\" and own and own[tonumber(entry.itemID)]) then"

EXEMPT_NEW = "        if true then"

NOFLOORGATE_NEW = "        if ov.verdict ~= \"keep\" then"

# The four gates FloorNote asks before it promises a mail the cap pass will do.
FLOORNOTE_OLD = """    local ov = PlayerOverride(type(entry) == "table" and entry or { itemID = id })
    if not ov or ov.verdict ~= "keep" then return nil end
    local alts = ns.Alts
    local bank = type(alts) == "table" and alts.Bank and alts:Bank() or nil
    if type(bank) ~= "string" or bank == "" then return nil end
    if ns.SameToon(bank, MyName()) then return nil end
    if type(entry) == "table" and entry.bound == true then return nil end
"""

FLOORNOTE_NEW = "    -- mutant: the label is built from (floor, held) alone again\n"

# QM-204: the per-stack half of the note. Drop the pass's own skip gate from
# `held` and a bound sibling stack is counted as surplus again.
HELD_OLD = """        if type(e) == "table" and tonumber(e.itemID) == id
            and not SkipReason(row, gateOwn, ov) then"""

HELD_NEW = """        if type(e) == "table" and tonumber(e.itemID) == id then"""

# (name, old, new, suite, the FAIL line that must name the behaviour)
MUTANTS = [
    ("exempt", EXEMPT_OLD, EXEMPT_NEW, "mailmoney.lua",
     "[55] floor 20 + 32 held: the straddling stack mails 12 and keeps 20"),
    ("nofloorgate", EXEMPT_OLD, NOFLOORGATE_NEW, "mailmoney.lua",
     "[54] ...the cap pass still leaves that row alone (it is a skipped row)"),
    ("floornote", FLOORNOTE_OLD, FLOORNOTE_NEW, "ux2.lua",
     "[9] a vendor call with a floor keeps the plain label"),
    ("heldsibling", HELD_OLD, HELD_NEW, "ux2.lua",
     "[9] a bound sibling stack does not count toward the floor's mail"),
]


def run(src, suite):
    env = dict(os.environ, NODE_PATH=NODE_PATH)
    p = subprocess.run([NODE, HARNESS + "/run.js", src, HARNESS + "/harness.lua",
                        HARNESS + "/" + suite],
                       cwd=HARNESS, env=env, capture_output=True, text=True, timeout=300)
    out = mutguard.guard_out(p)
    return ([x for x in out.splitlines() if x.startswith("PASS")],
            [x for x in out.splitlines() if x.startswith("FAIL")], out)


def main():
    tmp = tempfile.mkdtemp(prefix="mut-qm200-")
    try:
        base = tmp + "/base"
        shutil.copytree(SRC, base)
        for suite in sorted({m[3] for m in MUTANTS}):
            passes, fails, out = run(base, suite)
            print("baseline %s: %d PASS / %d FAIL" % (suite, len(passes), len(fails)))
            if not passes or fails or "RUN error" in out:
                print("BASELINE IS NOT GREEN -- refusing to score mutants")
                return 2
        caught = survived = invalid = 0
        for name, old, new, suite, needle in MUTANTS:
            dst = tmp + "/" + name
            shutil.copytree(SRC, dst)
            path = dst + JUDGE
            text = open(path, encoding="utf-8").read()
            if text.count(old) != 1:
                print("INVALID %s: needle count=%d" % (name, text.count(old)))
                invalid += 1
                continue
            open(path, "w", encoding="utf-8").write(text.replace(old, new, 1))
            ps, fs, result = run(dst, suite)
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
