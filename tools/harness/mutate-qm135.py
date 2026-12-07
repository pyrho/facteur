#!/usr/bin/env python3
"""mutate-qm135.py -- prove the recorder replaces a small scan instead of dropping
the full one that follows it, and that the verify pass repairs a scan the live
list outgrew.

QM-135: `Begin` refused any scan inside the 10-minute gap before its size was
known, so the small scan a half-arrived stream left behind kept the slot and the
full scan after it was dropped (`inside 10 minutes of the previous scan`, the
player's Dump). The rule now decides on the COUNT (Check refuses a similar or
smaller list without reading it, Commit applies the same test again) and one
verify pass re-reads a list that was still growing. Each mutant is a literal
replacement in a copy of src; market.lua must print a real
`FAIL  <check name>` line naming the check listed below.

  MA  the replace never happens (the shipped bug: a bigger scan is refused)
  MB  the replace happens for a SMALLER scan too (the grow test removed)
  MC  the replace ignores the 10-minute window (an old scan is replaced)
  MD  the grow factor is 1.0 instead of 1.25 (a 1.1x scan replaces)
  ME  two scans are stored inside the window (refusal appends instead)
  MF  the verify threshold is dropped (a repair pass on every scan)
  MG  the refused counters are not incremented (the Dump cannot explain it)
  MH  the pass cap is removed (a growing list is read for ever)
  MI  the verify timer is never cancelled (timers stack across sessions)
  MJ  a repair pass APPENDS a second scan instead of replacing the slot
  MK  `live` is never recorded, so `captured=` can only ever read n/a

Run:  python tools/harness/mutate-qm135.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or a pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (the sweep fails on
           invalid > 0), never a skip.
-- anchors: Logic/Market.lua: Commit, Check
-- anchors: Logic/Market.lua: ArmVerify, CancelVerify
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm135"), "qm135")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

MARKET = "Logic/Market.lua"

# The Commit guard: the ONLY place that decides replace vs refuse.
REFUSE = """            if had > 0 and got < had * K.grow then
                Bump(m, "inwin")
                Bump(m, "small")
                return false, "inside 10 minutes of the previous scan", "refused"
            end"""
# The Check gate: refuse a similar/smaller list without reading it.
GATE = "        if had > 0 and count < had * K.grow then"
# The window test in Commit.
WINDOW = "        if t and (rec.t - t) < K.gap then"
# The repair-pass slot test.
SAME_SLOT = "    if same and last == same then"
# The verify threshold and the pass cap.
THRESHOLD = "        if had > 0 and (live * 100) > (had * (100 + K.vgrow)) then"
PASS_CAP = "            if (s.pass or 1) < K.maxPasses then"
# The verify cancel guard.
CANCEL = """local function CancelVerify()
    if state.vpend then"""
# The refused counters (Check): the anchor carries the preceding line because
# Commit's inwin/small pair has the same two indented lines.
COUNTERS = """                state.refusedH = state.house
                Bump(m, "inwin")
                Bump(m, "small")"""

MUTANTS = [
    ("MA", "the replace never happens (the shipped bug)", MARKET,
     [(REFUSE, REFUSE.replace("if had > 0 and got < had * K.grow then", "if true then"))],
     "[15] (a) 3.9x bigger inside the window REPLACES it in the same slot"),
    ("MB", "the replace happens for a SMALLER scan too", MARKET,
     [(GATE, "        if false then"),
      (REFUSE, REFUSE.replace("if had > 0 and got < had * K.grow then", "if false then"))],
     "[15] (b) a 1.1x scan inside the window is REFUSED and the stored one stays"),
    ("MC", "the replace ignores the 10-minute window", MARKET,
     [(WINDOW, "        if t then")],
     "[15] (d) the same shape OUTSIDE the window is stored as a second scan"),
    ("MD", "the grow factor is 1.0 instead of 1.25", MARKET,
     [(GATE, "        if false then"),
      ("had * K.grow then\n                Bump(m, \"inwin\")",
       "had * 1 then\n                Bump(m, \"inwin\")")],
     "[15] (b) a 1.1x scan inside the window is REFUSED and the stored one stays"),
    ("ME", "two scans are stored inside the window", MARKET,
     [(GATE, "        if false then"),
      (REFUSE, REFUSE.replace("if had > 0 and got < had * K.grow then", "if false then"))],
     "[15] (b) a 1.1x scan inside the window is REFUSED and the stored one stays"),
    ("MF", "the verify threshold is dropped", MARKET,
     [(THRESHOLD, "        if had > 0 then")],
     "[16] (f) exactly 5 percent growth runs NO pass and reports grew=0"),
    ("MG", "the refused counters are not incremented", MARKET,
     [(COUNTERS, "                -- the mutant counts nothing")],
     "[15] (b) ... counted as inside-window AND smaller-than-stored"),
    ("MH", "the pass cap is removed", MARKET,
     [(PASS_CAP, "            if true then")],
     "[16] (k) the pass cap holds: 3 read passes, still ONE stored scan"),
    ("MI", "the verify timer is never cancelled", MARKET,
     [(CANCEL, CANCEL.replace("if state.vpend then", "if false and state.vpend then"))],
     "[16] (l) a new session REPLACES the pending verify instead of stacking it"),
    ("MJ", "a repair pass APPENDS instead of replacing the slot", MARKET,
     [(SAME_SLOT, "    if false and same and last == same then")],
     "[16] (j) 10 percent growth runs ONE more pass in the SAME slot"),
    ("MK", "`live` is never recorded, so captured= reads n/a", MARKET,
     [("        rec.live = live", "        rec.live = nil")],
     "[16] (n) a repaired scan prints captured=<auctions>/<live> (<pct>%)"),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, pairs):
    """Apply every (old, new) ONCE. False when an old string is not there once."""
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    for old, new in pairs:
        if text.count(old) != 1:
            print("         pattern not in %s exactly once: %r" % (rel, old[:70]))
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
        errors="replace", timeout=900,
    )
    return proc.stdout + proc.stderr


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, rel, pairs, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, pairs):
            print("INVALID  %-3s APPLY FAILED for %s" % (tag, what))
            invalid += 1
            continue
        out = run_node(root, "market.lua")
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
