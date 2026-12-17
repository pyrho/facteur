#!/usr/bin/env python3

"""mutate-qm145.py -- prove the VENDOR fallback names the AH gate that refused its quote.

Player report (2026-12-07, Brinwen, Facteur 0.29.23): item 249873 (Mrrggl Smrrthle, 1x, AH net 3s 7c,
vendor 1c) drew the reason "Vendor 1c (AH 3s 7c)", which reads as "the vendor beat the AH" on a 307x
gap. The real blocker was `Prices:Compare`'s `under_floor` (net 307 < the player's 10s MIN_NET), and the
vendor branch already HELD that why-code (`ahWhy`) while formatting only the net. QM-053's rule -- a row
with a price on it names the gate that refused it -- was wired into the AH and reagent branches only.

The fix routes the parenthetical through `Judge.RefusalText(ahWhy, ahNet, ahVendor)`, and keeps the plain
net as the fallback for a why-code RefusalText does not know. `tools/harness/pricesgate.lua` [2], [3],
[7] and the new [12] own the promises; `prices.lua` [7] and `disenchant.lua` [7]/[7b] pin the same
sentence on their own fixtures.

  MA  the vendor branch formats the plain net again (the shipped defect, gate unnamed)
      -> "[12] ...and the reason names the 10s floor, not a vendor win"
  MB  the no-quote row gets an invented parenthetical instead of exactly "Vendor <money>"
      -> "[12] a vendor row with NO quote says exactly"

A mutant counts as CAUGHT only when a real FAIL line naming the expected check appears. ``0 PASS / 0 FAIL``
is SUITE-DID-NOT-RUN, a pattern that no longer exists is INVALID, a suite that fails elsewhere is not
"caught".

Run:  python3 tools/harness/mutate-qm145.py [MA|MB]
-- anchors: Logic/Judge.lua: Verdict, RefusalText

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

IS_WIN = (os.name == "nt")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO_DEFAULT = ("C:/Users/black/wow-addons/quartermaster" if IS_WIN
                else os.path.dirname(os.path.dirname(HERE)))
REPO = os.environ.get("QM_REPO") or REPO_DEFAULT
SRC = os.environ.get("QM_SRC") or os.path.join(REPO, "src", "Facteur")
HARNESS = os.environ.get("QM_HARNESS") or os.path.join(REPO, "tools", "harness")
MUT = os.path.join(os.environ.get("QM_MUT") or os.path.join(REPO, "scratch", "qm-mut-qm145"), "qm145")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
MODULES = (os.environ.get("NODE_PATH")
           or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
               else "/home/pyrho/.local/facteur-tooling/node_modules"))

JUDGE = "Logic/Judge.lua"
SUITE = "pricesgate.lua"


def native(p):
    """mutations.sh exports QM_* as MSYS paths (/c/Users/...); a native python would write to C:\\c\\Users\\..."""
    if IS_WIN and len(p) > 2 and p[0] == "/" and p[1].isalpha() and p[2] == "/":
        return p[1].upper() + ":" + p[2:]
    return p


SRC, HARNESS = native(SRC), native(HARNESS)

# The shipped fix: the parenthetical is the gate's own sentence, the plain net
# only when RefusalText has no answer for the code it was handed.
FIXED = ("            local refused = ahWhy and Judge.RefusalText(ahWhy, ahNet, ahVendor, ahQuote)\n"
         "            local tail = \"\"\n"
         "            if refused then\n"
         "                tail = (\" (%s)\"):format(refused)\n"
         "            elseif ahNet then\n"
         "                tail = (\" (AH %s)\"):format(ns.Prices.Money(ahNet))\n"
         "            end\n"
         "            return \"vendor\", (\"Vendor %s%s\"):format(ns.Prices.Money(vendor), tail), nil, hint")
# MA: the defect as it shipped -- the net, and the gate never named.
PLAIN_NET = ("            return \"vendor\", (\"Vendor %s%s\"):format(ns.Prices.Money(vendor),\n"
             "                ahNet and (\" (AH %s)\"):format(ns.Prices.Money(ahNet)) or \"\"), nil, hint")
# MB: a sentence invented for a code RefusalText refuses to answer (no_quote).
GUARD = "            local refused = ahWhy and Judge.RefusalText(ahWhy, ahNet, ahVendor, ahQuote)\n"
GUARD_BROKEN = ("            local refused = ahWhy and Judge.RefusalText(ahWhy, ahNet, ahVendor)"
                " or \"no quote yet\"\n")

# (tag, what, old, new, the check that must name FAIL)
MUTANTS = [
    ("MA", "the vendor branch formats the plain net again (the defect: gate unnamed)",
     FIXED, PLAIN_NET,
     "[12] ...and the reason names the 10s floor, not a vendor win"),
    ("MB", "a no-quote vendor row gets an invented parenthetical",
     GUARD, GUARD_BROKEN,
     "[12] a vendor row with NO quote says exactly"),
]


def fresh(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    root = os.path.join(dst, "src")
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


def run_suite(addon_dir):
    env = dict(os.environ)
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        [NODE, os.path.join(HARNESS, "run.js"), addon_dir,
         os.path.join(HARNESS, "harness.lua"), os.path.join(HARNESS, SUITE)],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=1800,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def tally(out):
    lines = out.splitlines()
    return (sum(1 for l in lines if l.startswith("PASS")),
            sum(1 for l in lines if l.startswith("FAIL")), lines)


def main():
    only = set(sys.argv[1:])
    bp, bf, bl = tally(run_suite(SRC))
    print("baseline: %d PASS / %d FAIL" % (bp, bf))
    if bf or bp == 0:
        print("\n".join(bl[-12:]))
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        return 2
    caught = survived = invalid = total = 0
    for tag, what, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        if not apply(os.path.join(root, JUDGE), old, new):
            print("INVALID  %-3s APPLY FAILED: the anchor is not in %s exactly once"
                  % (tag, JUDGE))
            invalid += 1
            continue
        out = run_suite(root)
        passes, fails, lines = tally(out)
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = [l for l in lines if l.startswith("FAIL") and needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif named:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, passes, fails, named[0][:140]))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %r)"
                  % (tag, what, passes, fails, needle))
            for l in lines:
                if l.startswith("FAIL"):
                    print("         " + l[:170])
                    break
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
