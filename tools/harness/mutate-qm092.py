#!/usr/bin/env python3
"""mutate-qm092.py -- prove the `disenchant` route, once around the loop.

QM-092, Logic/Judge.lua: an item whose Auctionator/probe disenchant value beats
both what the vendor and the AH net pay becomes a `disenchant` row, mailed to
the enchanter -- and only when an enchanter is set, and never for a soulbound
item that belongs to another toon (the mailbox refuses it).

  MA  route a BOUND item to the enchanter   -> the mail a mailbox cannot make
  MB  ignore the enchanter                  -> route with no enchanter set
  MC  compare DE > vendor only              -> a sell-paying item disenchanted
  MD  reverse the comparison (<)            -> the route never fires when it should
  ME  drop the `to` on an unbound row       -> Fill stops mailing it

Run:  python tools/harness/mutate-qm092.py
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern was gone.
-- anchors: Logic/Judge.lua: EnchanterRoute, DEEstimate, DeliveryTo, disenchant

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
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm092")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

JUDGE = "Logic/Judge.lua"

BOUND_GATE = ('            if beats and select(2, EnchanterRoute()) == "me" then\n'
              '                return "disenchant",\n'
              '                    "Disenchant here: " .. DEWhy(disenchant, deSource, "vendor", vendor), nil\n'
              '            end\n')

UNBOUND_GATE = '            if disenchantable and state ~= "none" then\n'

COMPARE = '        if disenchant and disenchant > rival then\n'

ROUTE_TO = '                return "disenchant", why, to\n'

G_BOUND_VENDOR = "[3] a soulbound item on another toon keeps today's vendor verdict"
G_BOUND_NO_TO = "[3] ...NEVER a `to`"
G_HEAD = "[7] no enchanter: item 51001 is the pre-card row"
G_CONTROL = "[5] DE below the AH net leaves the AH verdict alone"
G_ROUTE = "[5] DE above the AH nets a `disenchant` row"
G_TO = "[5] ...mailed to the enchanter"

# (tag, [(file, old, new), ...], [(suite, needle-that-must-appear-in-a-FAIL), ...])
MUTANTS = [
    ("MA-route-a-bound-item-to-the-enchanter", [
        (JUDGE, BOUND_GATE,
         '            if beats and select(2, EnchanterRoute()) ~= "none" then   -- MUTANT MA\n'
         '                local mutTo = select(1, EnchanterRoute())\n'
         '                return "disenchant",\n'
         '                    "Disenchant here: " .. DEWhy(disenchant, deSource, "vendor", vendor), mutTo\n'
         '            end\n'),
    ], [("disenchant.lua", G_BOUND_NO_TO)]),
    ("MB-ignore-the-enchanter", [
        (JUDGE, UNBOUND_GATE,
         '            if disenchantable then   -- MUTANT MB: no enchanter needed\n'),
    ], [("disenchant.lua", G_HEAD)]),
    ("MC-compare-DE-against-the-vendor-only", [
        (JUDGE, COMPARE,
         '        if disenchant and disenchant > vendor then   -- MUTANT MC: the AH net ignored\n'),
    ], [("disenchant.lua", G_CONTROL)]),
    ("MD-reverse-the-comparison", [
        (JUDGE, COMPARE,
         '        if disenchant and disenchant < rival then   -- MUTANT MD: reversed\n'),
    ], [("disenchant.lua", G_ROUTE)]),
    ("ME-drop-the-destination", [
        (JUDGE, ROUTE_TO,
         '                return "disenchant", why, nil   -- MUTANT ME: Fill has nowhere to send it\n'),
    ], [("disenchant.lua", G_TO)]),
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
                print("INVALID  %-38s pattern gone from %s" % (tag, rel))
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
                print("INVALID  %-38s %-14s suite did not run" % (tag, suite))
                for l in run_error[:1]:
                    print("         " + l[:170])
                invalid += 1
            elif named:
                print("CAUGHT   %-38s %-14s %d PASS / %d FAIL -- %s"
                      % (tag, suite, len(passes), len(fails), named[0][:110]))
                caught += 1
            else:
                print("SURVIVED %-38s %-14s %d PASS / %d FAIL (no FAIL naming %r)"
                      % (tag, suite, len(passes), len(fails), needle))
                if fails:
                    print("         " + fails[0][:170])
                survived += 1
    total = len(MUTANTS)
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (caught == total and survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
