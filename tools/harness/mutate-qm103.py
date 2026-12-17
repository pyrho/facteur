#!/usr/bin/env python3
"""mutate-qm103.py -- prove the mailbox boundary, once around the loop.

QM-103: a soulbound item can never leave the toon. `Judge.DeliveryTo` refuses a
bound row whatever the verdict, `VerdictOf` degrades a saved mail/auction
override (or a DE one with a mail target) to `keep` + the mailbox sentence,
`Judge:SetOverride` refuses the write, and `Mail:Fill` pre-flights the delivery:
it names a bound row in the pile and keeps going with the rest. The suite that
owns the behaviour (mailmoney) must print a real `FAIL  <check name>` line that
NAMES the check below.

  MA  DeliveryTo guards `disenchant` only again (the 092 shape) -> a bound mail
                                                                 row is delivered
  MB  SetOverride drops the bound check                         -> a soulbound item
                                                                 is given a
                                                                 destination that
                                                                 can never work
  MC  Fill aborts the whole run when one row is bound           -> the unbound rows
                                                                 never go out
  MD  the refusal names the wrong blocker                       -> the player is told
                                                                 a vendor rule fired
                                                                 when the mailbox did

Run:  python tools/harness/mutate-qm103.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.
-- anchors: Logic/Judge.lua: Judge.DeliveryTo, Judge:SetOverride
           Logic/Mail.lua: Mail:Fill pre-flight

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

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm103"), "qm103")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

JUDGE = "Logic/Judge.lua"
MAIL = "Logic/Mail.lua"

# DeliveryTo's bound guard, exactly as it ships (must occur exactly once).
DELIVERY = (
    "    local entry = type(row.entry) == \"table\" and row.entry or nil\n"
    "    if entry and entry.bound then return nil end"
)
DELIVERY_092 = (
    "    local entry = type(row.entry) == \"table\" and row.entry or nil\n"
    "    if row.verdict == \"disenchant\" and entry and entry.bound then return nil end"
)

# SetOverride's write-time refusal (exactly once).
SETOVERRIDE = (
    "    local entry = ScannedEntry(itemID)\n"
    "    if entry and entry.bound and (verdict == \"mail\" or verdict == \"auction\"\n"
    "        or (verdict == \"disenchant\" and to ~= nil)) then\n"
    "        return false, BindWord(entry) .. \" - the mailbox refuses it\"\n"
    "    end"
)
SETOVERRIDE_NOBOUND = "    -- QM-103 guard removed (mutant MB)"

# Mail:Fill's pre-flight: the mixed run keeps going.
MIXED_PRINT = "        ns.Print(boundWhy .. \" - not attached\")\n    end"
MIXED_ABORT = "        return false, boundWhy\n    end"

# The named reason (exactly once).
BOUND_WHY = "boundWhy = \"soulbound item in the pile: \" .. StepName(item)"
WRONG_WHY = "boundWhy = \"vendor item in the pile: \" .. StepName(item)"

# (tag, what, file, old, new, needle that must appear in a FAIL line of mailmoney)
MUTANTS = [
    ("MA", "DeliveryTo guards disenchant only again (the 092 shape)", JUDGE,
     DELIVERY, DELIVERY_092,
     "[27] DeliveryTo refuses a bound row whatever the verdict"),
    ("MB", "SetOverride drops the bound check", JUDGE,
     SETOVERRIDE, SETOVERRIDE_NOBOUND,
     "[23] SetOverride refuses a mail override on a bound item"),
    ("MC", "Fill aborts the whole run when one row is bound", MAIL,
     MIXED_PRINT, MIXED_ABORT,
     "[25] mixed fill: the run does not abort"),
    ("MD", "the refusal names the wrong blocker", MAIL,
     BOUND_WHY, WRONG_WHY,
     "[25] ...the bound row is refused by NAME in chat"),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, old, new):
    """Replace `old` by `new` ONCE; False when `old` is not there exactly once."""
    path = os.path.join(root, rel)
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
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, rel, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root, "mailmoney.lua")
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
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
