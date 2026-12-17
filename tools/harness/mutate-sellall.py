#!/usr/bin/env python3
"""mutate-sellall.py -- prove the confirmed SELL ALL cannot be walked around.

QM-186: the vendor panel's bulk sale is TWO presses. The first press only
freezes what it would sell and asks; CONFIRM is the consent; every sale re-runs
the eligible pass and re-checks the vendor, combat, the cursor and the live
slot; CANCEL sells nothing; one offer buys one run.
QM-215: the confirmed run WAITS for the client between stacks (the bags answer
the old stack until the next bag-update frame). MA puts the synchronous re-read
back; MB removes the wait's budget.

Each mutant below breaks ONE of those promises in a copy of src, and the named
check in qm019.lua must print a real `FAIL  <check name>` line naming it. The
suite's baseline runs FIRST: a red baseline refuses to score.

  SA  the confirmation gate is gone -- the first press sells the whole pile
  SB  CANCEL sells instead of cancelling
  SC  the per-step fresh pass is gone -- a frozen list decides every step
  SD  the offer is not consumed and `selling` does not guard a second press
  MA  the bags are read synchronously instead of waited on (the pre-fix loop)
  MB  the wait has no budget -- a stalled client is never named

Run:  python3 tools/harness/mutate-sellall.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Vendor.lua: Vendor:OfferSellAll, Vendor:CancelSellAll,
            Vendor:ConfirmSellAll, SellStep, SellWait, Vendor.Stacks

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-sellall"), "sellall")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

VENDOR = "UI/Vendor.lua"

# The offer: the snapshot, the sentence, the popup -- and no sale.
OFFER = """    state.pending = { count = #stacks, value = value,
        at = (type(time) == "function") and time() or true }
    state.lastBlock = nil
    confirmText:SetText(("Sell %d %s for ~%s?"):format(#stacks,
        #stacks == 1 and "stack" or "stacks", Money(value)))
    ShowConfirm()
    return true
end"""
SELL_ON_FIRST_PRESS = """    state.pending = { count = #stacks, value = value,
        at = (type(time) == "function") and time() or true }
    state.lastBlock = nil
    return Vendor:ConfirmSellAll()
end"""

# CANCEL: the offer is dropped, no client call.
CANCEL = """function Vendor:CancelSellAll()
    state.pending = nil
    Vendor.HideConfirm()
    state.lastBlock = nil
    ns.Print("Sell all cancelled - nothing was sold.")
    return true
end"""
CANCEL_SELLS = """function Vendor:CancelSellAll()
    local ok = Vendor:ConfirmSellAll()
    ns.Print("Sell all cancelled - nothing was sold.")
    return ok
end"""

# The fresh pass every step, which is also the next step's list (QM-215: the
# scan itself -- a frozen list is the "the offer is a to-do list" defect).
FRESH = """    local stacks = Vendor.Stacks()
    local target = stacks[1]"""
FROZEN = """    local stacks = run.frozen or Vendor.Stacks()
    run.frozen = stacks
    local target = stacks[1]"""

# The offer is spent before the run starts, and `selling` owns the bags while a
# run is in flight: without either, a second press starts a second run.
CONSUME = """    if state.selling then
        state.lastBlock = "a sell all is already running"
        return false
    end
    local offer = state.pending
    if type(offer) ~= "table" then
        state.lastBlock = "confirm with no offer on screen"
        return false
    end
    -- CONSUMED FIRST: the offer is spent before the run starts, so a second
    -- press on the same popup cannot start a second run.
    state.pending = nil"""
REUSE = """    local offer = state.pending or { count = 0 }"""

# QM-215: the WAIT is the fix. MA puts the synchronous re-read back in charge
# (the pre-fix loop); MB removes the budget so a stalled client is waited on for
# ever and the run never says why it stopped.
# MA inserts the pre-fix decision at the TOP of the wait, so the remainder of
# SellWait stays live Lua: a replacement that leaves a bare `return` mid-block
# is a syntax error, which the suite reports as LOAD FAILED / a nil module --
# that reads as SURVIVED while it actually never ran (QM-215).
WAIT = """SellWait = function(run, before, waited)
    if sellRun ~= run then return end"""
SYNC_READ = """SellWait = function(run, before, waited)
    if sellRun ~= run then return end
    if PileUnits(Vendor.Stacks()) >= before then
        return SellFinish(run, "the vendor did not take it")
    end"""

BUDGET = """    waited = waited + 1
    if waited >= SELL_POLLS then"""
NO_BUDGET = """    waited = waited + 1
    if false then"""

MUTANTS = [
    ("SA", "the confirmation gate is gone (the first press sells)", VENDOR,
     OFFER, SELL_ON_FIRST_PRESS, "qm019.lua",
     "...and sells NOTHING (zero UseContainerItem calls)"),
    ("SB", "CANCEL sells instead of cancelling", VENDOR,
     CANCEL, CANCEL_SELLS, "qm019.lua",
     "cancel sells nothing and closes the offer"),
    ("SC", "the per-step fresh pass is gone (a frozen list decides)", VENDOR,
     FRESH, FROZEN, "qm019.lua",
     "the tally is the honest partial"),
    ("SD", "the offer is not consumed and `selling` does not guard a second press", VENDOR,
     CONSUME, REUSE, "qm019.lua",
     "a second confirm on the same popup sells nothing"),
    ("MA", "the synchronous re-read decides (the pre-QM-215 loop)", VENDOR,
     WAIT, SYNC_READ, "qm019.lua",
     "the delayed client presses once and sells all 4 stacks"),
    ("MB", "the wait has no budget (a stalled client is waited on for ever)", VENDOR,
     BUDGET, NO_BUDGET, "qm019.lua",
     "a client that never updates stops after the first stack with the budget reason"),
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

    # ---- the baseline: an unmutated tree must be green, or nothing scores
    root = fresh("baseline")
    out = run_node(root, "qm019.lua")
    passes, fails, errors = counts(out)
    print("baseline qm019.lua: %d PASS / %d FAIL" % (len(passes), len(fails)))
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
