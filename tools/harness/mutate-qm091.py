#!/usr/bin/env python3
"""mutate-qm091.py -- prove the AH pile merges into Mail to <bank alt> by ACTION.

QM-091, UI/Main.lua's BuildSections: an `auction` row the bank-alt rule routed
is filed under the same `mail:<to>` key as a mail row to that toon, while its
OWN verdict stays "auction". Three defects the card names:

  MA  merge every auction row regardless of destination -- the bank alt itself
      and a roster with no bank alt then grow a bogus mail:"?" section
  MB  pick the destination without DeliveryTo/IsMe -- the bank alt gets a
      Mail-to-itself section out of its own AH pile
  MC  make the row's verdict follow the section ("mail") -- the row stops being
      an auction row on screen even though the section merged

Run:  python tools/harness/mutate-qm091.py
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern was gone.
-- anchors: UI/Main.lua: BuildSections, DeliveryTo, mixedAuction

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
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm091")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

MAIN = "UI/Main.lua"

ROUTED = ('            local routedTo = ((v == "auction" or v == "disenchant") '
          'and DeliveryTo(r)) or nil\n')

NO_BANK_SELF = "[3] ...and no Mail section to itself exists"
BANK_SECTION = "[3] the bank alt keeps a real Auction house section with its grouped row"
ROW_STILL_AH = "[1] the AH row rides the bank alt's MAIL header; no Auction house header"

# (tag, [(file, old, new), ...], [(suite, needle-that-must-appear-in-a-FAIL), ...])
MUTANTS = [
    ("MA-merge-every-auction-row", [
        (MAIN, ROUTED,
         '            local routedTo = ((v == "auction" or v == "disenchant") and (DeliveryTo(r) or "?")) or nil   -- MUTANT MA\n'),
    ], [("qm029.lua", BANK_SECTION)]),
    ("MB-forget-DeliveryTo-and-IsMe", [
        (MAIN, ROUTED,
         '            local routedTo = nil   -- MUTANT MB: route by the bank alt, not by the row\n'
         '            if v == "auction" or v == "disenchant" then\n'
         '                local b = (ns.Alts and type(ns.Alts.Bank) == "function") and ns.Alts:Bank() or nil\n'
         '                routedTo = DeliveryTo(r) or ((type(b) == "string" and b ~= "") and b or nil)\n'
         '            end\n'),
    ], [("qm029.lua", NO_BANK_SELF)]),
    ("MC-verdict-follows-the-section", [
        (MAIN,
         '            elseif routedTo then\n'
         '                s = section("mail:" .. routedTo, "mail", "Mail to " .. routedTo, routedTo)\n',
         '            elseif routedTo then\n'
         '                r.verdict = "mail"    -- MUTANT MC: the row is relabelled to match its section\n'
         '                s = section("mail:" .. routedTo, "mail", "Mail to " .. routedTo, routedTo)\n'),
    ], [("ux1.lua", ROW_STILL_AH)]),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, old, new):
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8") as fh:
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
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, edits, guards in MUTANTS:
        root = fresh_copy(tag)
        applied = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("INVALID  %-34s pattern gone from %s" % (tag, rel))
                applied = False
                break
        if not applied:
            invalid += 1
            continue
        for suite, needle in guards:
            out = run_node(root, suite)
            lines = out.splitlines()
            passes = [l for l in lines if l.startswith("PASS")]
            fails = [l for l in lines if l.startswith("FAIL")]
            run_error = [l for l in lines
                         if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
            named = [l for l in fails if needle in l]
            if not passes and not fails:
                print("INVALID  %-34s %-10s suite did not run" % (tag, suite))
                for l in run_error[:1]:
                    print("         " + l[:170])
                invalid += 1
            elif named:
                print("CAUGHT   %-34s %-10s %d PASS / %d FAIL -- %s"
                      % (tag, suite, len(passes), len(fails), named[0][:110]))
                caught += 1
            else:
                print("SURVIVED %-34s %-10s %d PASS / %d FAIL (no FAIL naming %r)"
                      % (tag, suite, len(passes), len(fails), needle))
                if fails:
                    print("         " + fails[0][:170])
                survived += 1
    total = len(MUTANTS)
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (caught == total and survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
