#!/usr/bin/env python3
"""mutate-qm183.py -- prove the EQUIP floor cannot be walked around.

QM-183: an item in one of the player's saved equipment sets is never handled --
no vendor sell, no AH post, no mail fill, no floor/cap stock -- and it stays
VISIBLE (its own section, drawn first). Every mutant below breaks ONE of those
promises in a copy of src; the named check in qm183.lua must print a real
`FAIL  <check name>` line naming it. Each suite's baseline runs FIRST: a red
baseline refuses to score.

  MA  the verdict loses the floor (equip is never answered) -- the set item
      falls through to the price ladder and reads vendor/auction again
  MB  DeliveryTo loses its lock -- a set item rides the mailbox / AH staging
  MC  the VENDOR panel's lock is gone -- a stale vendor row for a set item is
      staged for sale
  MD  Judge:SetOverride loses the gate -- a manual vendor/keep call is accepted
  ME  the bound word is dropped from the sentence -- a BoP set piece reads as a
      bare set note instead of the client's own binding
  MF  the drawn order moves EQUIP behind Keep
  MG  the summary's equip token is gone (the pile exists but the bar hides it)
  MH  the item-id read is gone -- sets are enumerated but no item is protected
  ML  the id list is walked with ipairs -- a HOLE (an unassigned slot) stops
      the walk and the items behind it stop being protected
  MI  EQUIPMENT_SETS_CHANGED is not registered -- a set saved mid-session is
      not seen until a /reload
  MJ  the floor/cap pass loses its equip skip -- a floored/capped set item is
      converted into a mail row
  MK  the AH panel's lock is gone -- a stale auction row for a set item is
      staged for posting

Run:  python3 tools/harness/mutate-qm183.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Judge.lua: VerdictOf, EquipReason, DeliveryTo, Judge:SetOverride,
            SkipReason; Logic/Equip.lua: Refresh; UI/Main.lua: BuildSections,
            SummaryText; UI/Vendor.lua: Vendor.Collect; UI/Auction.lua:
            Panel.Collect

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

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm183"), "qm183")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

JUDGE = "Logic/Judge.lua"
EQUIP = "Logic/Equip.lua"
MAIN = "UI/Main.lua"
VENDOR = "UI/Vendor.lua"
AUCTION = "UI/Auction.lua"

# The verdict's floor.
FLOOR = """    local setName = EquipSetName(entry.itemID)
    if setName then
        return "equip", EquipReason(entry, setName)
    end"""
# The second lock on every route out of the bags.
DELIVERY = "    if entry and EquipSetName(entry.itemID) then return nil end"
# The override gate.
GATE = """    local setName = EquipSetName(itemID)
    if setName then return false, "it is in equipment set " .. setName end"""
# The bound word in the sentence.
WORD = """    if type(entry) == "table" and entry.bound then
        reason = BindWord(entry) .. " - " .. reason
    end"""
# The floor/cap skip.
SKIP = '    if EquipSetName(entry.itemID) then return "equip" end'
# The item-id read (sets enumerated, nothing protected).
ITEMIDS = "            local okItems, items = ns.PCall(ITEMS_CALL, setID)"
# The hole-proof walk over the client's id array.
WALK = "                for _, value in pairs(items) do"
# The client's change event.
EVENTS = 'for _, event in ipairs({ "PLAYER_LOGIN", "EQUIPMENT_SETS_CHANGED" }) do'
# The drawn order.
ORDER = '    local seq = { "equip", "keep", "bank" }'
# The summary token.
TOKEN = """    if (d.counts.equip or 0) > 0 then
        out[#out + 1] = ("equip %d"):format(d.counts.equip)
    end"""
# The two panels' own locks (identical text, one file each).
VENDOR_LOCK = """        if e and r.verdict == "vendor" and not r.questItem and e.itemID
            and not SetItem(e.itemID) then"""
AUCTION_LOCK = """        if e and r.verdict == "auction" and not r.questItem and e.itemID
            and not SetItem(e.itemID) then"""

MUTANTS = [
    ("MA", "the verdict loses the floor (equip is never answered)",
     JUDGE, FLOOR, FLOOR.replace("    if setName then", "    if false then"),
     "qm183.lua", "[2] an unbound set item with a vendor price answers equip"),
    ("MB", "DeliveryTo loses its lock (a set item rides the mailbox)",
     JUDGE, DELIVERY, "    if false then return nil end",
     "qm183.lua", "[5] a set item never carries a mail/AH destination"),
    ("MC", "the vendor panel stages a stale set row",
     VENDOR, VENDOR_LOCK,
     """        if e and r.verdict == "vendor" and not r.questItem and e.itemID then""",
     "qm183.lua", "[5] the vendor panel stages no set item"),
    ("MD", "a manual vendor/keep call on a set item is accepted",
     JUDGE, GATE, GATE.replace("    if setName then", "    if false then"),
     "qm183.lua", "[4] a manual vendor call on a set item is refused"),
    ("ME", "the bound word is dropped from the sentence",
     JUDGE, WORD, WORD.replace('    if type(entry) == "table" and entry.bound then',
                               "    if false then"),
     "qm183.lua", "[3] ...and its sentence leads with the client's own word"),
    ("MF", "the drawn order puts EQUIP behind Keep",
     MAIN, ORDER, '    local seq = { "keep", "equip", "bank" }',
     "qm183.lua", "[6] EQUIP is the FIRST section drawn"),
    ("MG", "the summary's equip token is gone",
     MAIN, TOKEN, TOKEN.replace("    if (d.counts.equip or 0) > 0 then", "    if false then"),
     "qm183.lua", "[6] the summary bar counts the pile"),
    ("MH", "the item-id read is gone (no item is protected)",
     EQUIP, ITEMIDS, "            local okItems, items = false, nil",
     "qm183.lua", "[1] both set items are protected, keyed by itemID"),
    ("ML", "the id list is walked with ipairs (a hole stops the walk)",
     EQUIP, WALK, "                for _, value in ipairs(items) do",
     "qm183.lua", "[1] a HOLE in the client's id list does not stop the read"),
    ("MI", "EQUIPMENT_SETS_CHANGED is not registered",
     EQUIP, EVENTS, 'for _, event in ipairs({ "PLAYER_LOGIN" }) do',
     "qm183.lua", "[8] EQUIPMENT_SETS_CHANGED is registered and delivered"),
    ("MJ", "the floor/cap pass converts a set item into a mail row",
     JUDGE, SKIP, '    if false then return "equip" end',
     "qm183.lua", "[5] the cap pass leaves the set row alone"),
    ("MK", "the AH panel stages a stale set row",
     AUCTION, AUCTION_LOCK,
     """        if e and r.verdict == "auction" and not r.questItem and e.itemID then""",
     "qm183.lua", "[5] the AH panel stages no set item"),
]


def fresh(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    root = dst + "/src"
    shutil.copytree(SRC, root)
    return root


def apply(path, old, new):
    """Replace `old` by `new` ONCE; False when `old` is not there exactly once."""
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
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua",
         HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def counts(out):
    lines = out.splitlines()
    passes = [l for l in lines if l.startswith("PASS")]
    fails = [l for l in lines if l.startswith("FAIL")]
    errors = [l for l in lines
              if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
    return passes, fails, errors


def main():
    only = set(sys.argv[1:] or [])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)

    # ---- each suite's baseline: unmutated trees must be green, or nothing scores
    for suite in sorted(set(m[5] for m in MUTANTS if m[0] in only or not only)):
        root = fresh("baseline-" + suite.rsplit(".", 1)[0])
        out = run_node(root, suite)
        passes, fails, errors = counts(out)
        print("baseline %-11s: %d PASS / %d FAIL" % (suite, len(passes), len(fails)))
        if not passes or fails or errors:
            print("BASELINE IS NOT GREEN -- refusing to score mutants")
            for l in (fails + errors)[:3]:
                print("         " + l[:170])
            return 2

    caught = survived = invalid = total = 0
    for tag, what, fname, old, new, suite, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        target = os.path.join(root, fname)
        if not apply(target, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], fname))
            invalid += 1
            continue
        out = run_node(root, suite)
        passes, fails, errors = counts(out)
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in errors[:1]:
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
