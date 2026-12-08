#!/usr/bin/env python3
"""mutate-qm182.py -- prove the BUY press claims a purchase ONLY on a proven spend.

QM-182: on 16001 the purchase calls are RESTRICTED. An addon caller is refused
with no Lua error (ADDON_ACTION_BLOCKED '*** ForceTaint_Strong ***'), so
ns.PCall answers ok=true / res=nil; 0.29.28 booked the units and printed
"bought ... = 42s 95c" on exactly that. The press now books a unit only when the
spend is proven: the PURSE fell by at least the plan's cost, the client's own
COMMODITY_PURCHASE_SUCCEEDED named our item, or (a partial) the money covered
fewer units -- and the refusal sentence otherwise, in the card's own words.

Each mutant is ONE literal replacement in a copy of src; the named suite must
print a real `FAIL  <check name>` line naming the check below. Each suite's
baseline is run FIRST: a red baseline refuses to score.

  MA  book on the pcall alone (the 0.29.28 bug: proven = true) -- the silent
      refusal is then BOOKED and the refusal sentence never prints
  MB  a partial spend accepted as the whole plan (spend > 0 instead of >= cost)
  MC  the client's open buy dialog treated as nothing (the timer refuses over
      the player's head instead of saying "accept it there")
  MD  the session's blocked finding ignored -- every press asks the client again
  ME  ConfirmCommoditiesPurchase comes back (a second call behind the player)
  MF  the purse is never read -- proof (a) is gone, so a real spend cannot book

Run:  python3 tools/harness/mutate-qm182.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Auction.lua: Panel:BuySettle, Panel:BuyRow, Purse, BuyDialogOpen
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm182"), "qm182")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

PANEL = "UI/Auction.lua"

# The one line the whole card hangs on.
PROOF = "    local proven = (cost > 0 and spend >= cost) or outcome == \"succeeded\""
# The session's finding that this client refuses the path.
BLOCKED = "    if commodityPlan and state.buyBlocked then"
# The client's own dialog: a question, not a purchase.
DIALOG = "    if BuyDialogOpen() then"
# The send loop's tail: one commodity call covers the quantity.
SEND_TAIL = ("        if failed then break end\n"
             "        if r.kind == \"commodity\" then break end   -- one call covers the quantity")
# The purse.
PURSE = ("local function Purse()\n"
         "    local fn = rawget(_G, \"GetMoney\")\n"
         "    if type(fn) ~= \"function\" then return nil end")

MUTANTS = [
    ("MA", "book on the pcall alone (the 0.29.28 bug: proven = true)",
     PANEL, PROOF, "    local proven = true",
     "ahpanel.lua", "[13] (f2) the timeout prints the protected-path refusal, not a purchase"),
    ("MB", "a partial spend accepted as the whole plan",
     PANEL, PROOF, "    local proven = (cost > 0 and spend > 0) or outcome == \"succeeded\"",
     "ahpanel.lua", "[13] (f3) ...and it never claims the whole plan"),
    ("MC", "the client's open buy dialog treated as nothing",
     PANEL, DIALOG, "    if false then",
     "ahpanel.lua", "[13] (f5) an open client dialog is named, and NOTHING is booked"),
    ("MD", "the session's blocked finding ignored (asks the client every press)",
     PANEL, BLOCKED, "    if false and state.buyBlocked then",
     "ahpanel.lua", "[13] (f2) a second press refuses WITHOUT calling the client again"),
    ("ME", "ConfirmCommoditiesPurchase comes back (behind the player's back)",
     PANEL, SEND_TAIL,
     ("        if failed then break end\n"
      "        if r.kind == \"commodity\" then\n"
      "            ns.PCall(\"C_AuctionHouse.ConfirmCommoditiesPurchase\", itemID, plan.units)\n"
      "            break\n"
      "        end"),
     "ahpanel.lua", "[13] ...the one press lives in the panel, and it is the only one"),
    ("MF", "the purse is never read (proof (a) is gone)",
     PANEL, PURSE,
     ("local function Purse()\n"
      "    local fn = nil\n"
      "    if type(fn) ~= \"function\" then return nil end"),
     "ahpanel.lua", "[13] (c) the press returns true when the purse proves the spend"),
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
    return proc.stdout + proc.stderr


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
