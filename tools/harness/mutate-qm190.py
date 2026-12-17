#!/usr/bin/env python3
"""mutate-qm190.py -- prove the bank SIDE panel (QM-190) is tested, not just wired.

QM-190 adds the window beside the banker: STORE = the judged rows the player
called `bank`, RETRIEVE = the bank's own containers judged through the same
rules, ONE click = ONE stack in exactly two client calls, right-click = keep.
The gate's real risk is not a typo: it is that the panel grows a second ledger,
moves more than the player asked for, or answers a question with a guess (a
literal bag id, a fabricated item name).

Each mutant is a literal replacement in a copy of src; its suite must print a
real `FAIL  <check name>` line naming the check below. THE BASELINE RUNS FIRST:
a red baseline refuses to score, because from there a survivor and a broken
check are the same reading.

  MA  the bank switch is ignored -> the panel builds while the category is off
      -> "[2] flag off: the event builds NO frame"
  MB  a SECOND bank ledger (ns.db.bankRows) is read instead of the judged rows
      -> "[3] STORE is the judged rows"
  MC  the bank containers are a literal (5 + i) instead of the client enum
      -> "[5] the bank containers come from Enum.BagIndex"
  MD  the click moves a second stack (a loop's first iteration)
      -> "[7] ONE click makes exactly TWO client calls"
  ME  a partial move is reported as complete (QM-237: the store-only verb)
      -> "[7] the chat line reports what moved and what is left"
  MF  a bare GetItemInfo is called (the global 16001 dropped)
      -> "[12] no bare GetItemInfo call in the panel"
  MG  the panel is built at load instead of on the bank event
      -> "[1] NOTHING is built at load"

Run:  python3 tools/harness/mutate-qm190.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or a pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Bank.lua: Bank:Open, Bank.Collect, Bank.BankBags, Bank:MoveRow, ItemName, Build
-- suite:   bankpanel.lua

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

REPO = os.environ.get("QM_REPO",
                      os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm190"), "qm190")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES",
                           os.path.expanduser("~/.local/facteur-tooling/node_modules"))

BANK = "UI/Bank.lua"

# MA: the switch is not asked before building.
OPEN_OK = ('function Bank:Open()\n'
           '    if not BankOn() then return false end\n'
           '    if InCombat() then return false end\n')
OPEN_BAD = ('function Bank:Open()\n'
            '    -- MUTANT MA: the switch is not asked\n'
            '    if InCombat() then return false end\n')

# MB: a second ledger beside the judged rows.
LEDGER_OK = '    for _, r in ipairs(JudgeRows()) do\n'
LEDGER_BAD = ('    local ledger = type(ns.db) == "table" and ns.db.bankRows or nil   -- MUTANT MB\n'
              '    for _, r in ipairs(type(ledger) == "table" and ledger or JudgeRows()) do\n')

# MC: a guessed bag id instead of the client's enum.
ENUM_OK = '        local bag = idx["CharacterBankTab_" .. i]\n'
ENUM_BAD = '        local bag = 5 + i   -- MUTANT MC: a literal, not the enum\n'

# MD: the click moves more than one stack.
MOVE_OK = ('    local name = ItemName(itemID, link)\n'
           '    local left\n')
MOVE_BAD = ('    ns.PCall({ "C_Container.PickupContainerItem" }, srcBag, srcSlot)   -- MUTANT MD: a second stack\n'
            '    ns.PCall({ "C_Container.PickupContainerItem" }, dstBag, dstSlot)\n'
            '    local name = ItemName(itemID, link)\n'
            '    local left\n')

# ME: a partial move reported as complete. QM-237: Bank:MoveRow is the store-only
# verb now, so this is the bags -> bank tail, and bankpanel [7]'s chat line is
# the check that reads it.
TAIL_OK = ('    local tail\n'
           '    if left > 0 then\n'
           '        tail = ("%d still in your bags"):format(left)\n'
           '    else\n'
           '        tail = "nothing left in your bags"\n'
           '    end\n')
TAIL_BAD = '    local tail = "nothing left in your bags"   -- MUTANT ME: a partial move reported as complete\n'

# MF: a bare GetItemInfo (there is no bare global on 16001). The call sits behind
# `if false` so the mutant proves the STATIC guardrail alone -- a bare call that
# does not fire today is exactly what a later edit makes live.
ITEM_OK = ('local function ItemName(itemID, link)\n'
           '    local id = tonumber(itemID)\n')
ITEM_BAD = ('local function ItemName(itemID, link)\n'
            '    local id = tonumber(itemID)\n'
            '    if false then local bareName = GetItemInfo(id) end   -- MUTANT MF\n')

# MG: built at load instead of on the bank event.
LOAD_ANCHOR = 'local boot = CreateFrame("Frame")\n'
LOAD_BAD = ('Build()   -- MUTANT MG: built at load, not on the bank event\n'
            'local boot = CreateFrame("Frame")\n')

MUTANTS = [
    ("MA", "the bank switch is ignored", [(OPEN_OK, OPEN_BAD)],
     "[2] flag off: the event builds NO frame"),
    ("MB", "a second bank ledger beside the judged rows", [(LEDGER_OK, LEDGER_BAD)],
     "[3] STORE is the judged rows"),
    ("MC", "the bank containers are a literal, not the enum", [(ENUM_OK, ENUM_BAD)],
     "[5] the bank containers come from Enum.BagIndex"),
    ("MD", "the click moves a second stack", [(MOVE_OK, MOVE_BAD)],
     "[7] ONE click makes exactly TWO client calls"),
    ("ME", "a partial move is reported as complete", [(TAIL_OK, TAIL_BAD)],
     "[7] the chat line reports what moved and what is left"),
    ("MF", "a bare GetItemInfo is called", [(ITEM_OK, ITEM_BAD)],
     "[12] no bare GetItemInfo call in the panel"),
    ("MG", "the panel is built at load", [(LOAD_ANCHOR, LOAD_BAD)],
     "[1] NOTHING is built at load"),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, pairs):
    """Replace every (old, new) ONCE; False when a pattern is not there exactly once."""
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    for old, new in pairs:
        if text.count(old) != 1:
            print("         pattern %r appears %d times" % (old[:60], text.count(old)))
            return False
        text = text.replace(old, new, 1)
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text)
    return True


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=2400,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def counts(out):
    lines = out.splitlines()
    passes = [l for l in lines if l.startswith("PASS")]
    fails = [l for l in lines if l.startswith("FAIL")]
    errors = [l for l in lines if l.startswith("RUN error") or "LOAD error" in l
              or l.startswith("SYNTAX")]
    return passes, fails, errors


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)

    # ---- the baseline: an unmutated tree must be green, or nothing is scored.
    root = fresh_copy("baseline")
    passes, fails, errors = counts(run_node(root, "bankpanel.lua"))
    print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
    if not passes or fails or errors:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for l in (fails + errors)[:3]:
            print("         " + l[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, pairs, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, BANK, pairs):
            print("INVALID  %-3s APPLY FAILED: %s (not in %s exactly once)" % (tag, what, BANK))
            invalid += 1
            continue
        out = run_node(root, "bankpanel.lua")
        passes, fails, errors = counts(out)
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in errors[:1]:
                print("         " + l[:170])
            invalid += 1
        elif named:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails), named[0][:150]))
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
