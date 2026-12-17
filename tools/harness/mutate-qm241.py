#!/usr/bin/env python3
"""mutate-qm241.py -- prove the QM-241 pins catch the CAP WATCH block's two defects.

QM-241 is the AH panel's CAP WATCH: the open orders whose own quote is strictly
BELOW the cap they carry, biggest gap first, five rows at most, absent when
nothing qualifies. The behavioural suite is `ahpanel.lua`, block [18] (the
card's pins 1-6 plus the reader-only and event-refresh rules).

  MA  `quote <= cap` -- the boundary slips from strictly-below to at-or-below,
      so an order sitting EXACTLY on its cap is offered as "cheap"
      -> kills "[18] (c) quote == cap is NOT listed -- strictly below, never equal"
  MB  the five-row cut is removed -- a wall of rows is the block the card forbids
      -> kills "[18] (e) six qualifying orders -> five rows"

Run:  python3 tools/harness/mutate-qm241.py [MA MB]
CAUGHT   = the run printed real `FAIL  ` lines naming EVERY expected check.
SURVIVED = PASS lines and no FAIL naming one of them.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run: this runner's own END check, below), or
           the pattern is not in the file EXACTLY ONCE. An unappliable mutant
           is a RED (the sweep fails on invalid > 0), never a skip.
Env: QM_SRC (the addon dir to copy), QM_MUT (scratch root), QM_REPO, QM_HARNESS.
-- anchors: UI/Auction.lua: CAP.Rows

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
This runner enforces the rule itself: the QM-252 `END` regex below refuses a
truncated run. It imports no mutguard; tools/harness/test-mutguard.py still
drives this file's real code and proves the behaviour.
"""
import os
import re
import shutil
import subprocess
import sys

IS_WIN = (os.name == "nt")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO_DEFAULT = ("C:/Users/black/wow-addons/quartermaster" if IS_WIN
                else os.path.dirname(os.path.dirname(HERE)))
REPO = os.environ.get("QM_REPO") or REPO_DEFAULT
HARNESS = os.environ.get("QM_HARNESS") or os.path.join(REPO, "tools", "harness")
SRC = os.environ.get("QM_SRC") or os.path.join(REPO, "src", "Facteur")
MUT = os.path.join(os.environ.get("QM_MUT")
                   or os.path.join(REPO, "scratch", "qm-mut-qm241"), "qm241")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
NODE_PATH = (os.environ.get("NODE_PATH")
             or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
                 else "/home/pyrho/.local/facteur-tooling/node_modules"))

AUCTION = "UI/Auction.lua"
SUITE = "ahpanel.lua"

# ---- QM-252: a run is evidence only when the SUITE reached its own end line.
# ahpanel's last act is `N passed, M failure(s)` (ahpanel.lua). A run killed
# mid-file -- a Lua error, a V8 out-of-memory -- leaves PASS lines, no FAIL and
# NO end line, and used to score SURVIVED: that is how 16 mutants read as
# survivors while the same bytes caught every one of them from a complete run.
END = re.compile(r"^\d+ passed, \d+ failure\(s\)$", re.M)

# the boundary, as it ships (CAP.Rows)
BOUNDARY = "        if cap and quote and quote < cap then"
BOUNDARY_EQ = "        if cap and quote and quote <= cap then"

# the five-row cut, as it ships
CUT = "    while #out > CAP.MAX do table.remove(out) end\n"

BOUNDARY_NEEDLE = "quote == cap is NOT listed -- strictly below, never equal"
CAP_NEEDLE = "six qualifying orders -> five rows"

# (tag, what, old, new, needles)
MUTANTS = [
    ("MA", "the boundary becomes <= (an order exactly on its cap is listed)",
     BOUNDARY, BOUNDARY_EQ, (BOUNDARY_NEEDLE,)),
    ("MB", "the five-row cut is removed (every qualifying order is drawn)",
     CUT, "", (CAP_NEEDLE,)),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, os.path.join(dst, "src"))
    return os.path.join(dst, "src")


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
        errors="replace", timeout=1200,
    )
    return proc.stdout + proc.stderr


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    # QM-252: the UNMUTATED suite first. A suite that cannot finish green proves
    # nothing about a mutant, and mutations.sh reports that refusal by name
    # (`BASELINE IS NOT GREEN`) instead of reading it as a survivor.
    bout = run_node(fresh_copy("__baseline__"), SUITE)
    blines = bout.splitlines()
    bpass = [l for l in blines if l.startswith("PASS")]
    bfail = [l for l in blines if l.startswith("FAIL")]
    if not END.search(bout) or bfail or not bpass:
        print("BASELINE IS NOT GREEN  the unmutated %s run is not a complete, green run" % SUITE)
        print("baseline: %d PASS / %d FAIL (end line %s)"
              % (len(bpass), len(bfail), "present" if END.search(bout) else "MISSING"))
        print("\ncaught=0 survived=0 invalid=%d of %d" % (len(MUTANTS), len(MUTANTS)))
        return 1
    print("baseline: %d PASS / 0 FAIL (the suite reached its end line)" % len(bpass))
    caught = survived = invalid = total = 0
    for tag, what, old, new, needles in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, AUCTION, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], AUCTION))
            invalid += 1
            continue
        out = run_node(root, SUITE)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = [l for l in fails if any(n in l for n in needles)]
        missing = [n for n in needles if not any(n in l for l in fails)]
        # QM-252: no end line = the suite stopped mid-file. Whatever it printed
        # before that is not a verdict on this mutant.
        if not END.search(out):
            print("INVALID  %-3s %s -- the suite stopped before its end line (%d PASS, %d FAIL)"
                  % (tag, what, len(passes), len(fails)))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif named and not missing:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails), named[0][:150]))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %r)"
                  % (tag, what, len(passes), len(fails), missing or needles))
            if fails:
                print("         " + fails[0][:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
