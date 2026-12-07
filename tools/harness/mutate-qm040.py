#!/usr/bin/env python3
"""mutate-qm040.py -- prove the QM-040 checks are not vacuous.

-- anchors: UI/GoldGraph.lua: Scale

QM-040 (gold chart): the y-axis has a MIN | 0 switch in the gold page's header.
The promises this script breaks on purpose, one at a time:

  (i)   'zero' still floors at the minimum   (the toggle does nothing)
  (ii)  the chosen mode is not persisted
  (iii) a flat / all-zero series loses its span guard (divide by zero -> NaN)
  (iv)  clicking a chip does not redraw
  (v)   the bottom label keeps naming the minimum on a zero-based axis
  (vi)  Heights ignores the chosen axis (one scale for both modes)

Each mutant copies src/Facteur into scratch/qm-mut/qm040-<n>, changes ONE
thing, and runs goldgraph.lua (the suite that owns the promise). A mutant counts
as CAUGHT only when a real ``FAIL`` line naming the expected check appears;
``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern that no longer exists is
INVALID, and a suite that ends in ``RUN error`` is RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm040.py [--keep]
"""
import os
import shutil
import subprocess
import sys

REPO = r"C:\Users\black\wow-addons\quartermaster"
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
SCRATCH = r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
NODE = r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64"
MODULES = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")
MUTROOT = os.environ.get("QM_MUT", os.path.join(SCRATCH, "qm-mut"))
SUITE = "goldgraph.lua"

GRAPH = os.path.join("UI", "GoldGraph.lua")

ZERO_FLOOR = "    local floor = (axis == \"zero\") and 0 or lo * (1 - GoldGraph.AXIS_PAD)\n"

PERSIST = "    cfg.axis = mode\n"

FLAT_GUARD = "    if ceiling <= floor then ceiling = floor + GoldGraph.FLAT_PAD end\n"

REDRAW = "    if S.frame and S.frame:IsShown() then GoldGraph.Draw() end\n"

BASE_LABEL = "    S.minFS:SetText(model.floor == 0 and \"0\" or ns.Gold.Coin(model.floor, true))\n"

HEIGHTS_MODE = "    local heights, lo, hi, floor, ceiling = GoldGraph.Heights(bars, PLOT_H, MIN_BAR_H, axis)\n"

# (name, file, original, replacement, expected FAIL text, what it breaks)
# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   v  base-label-names-the-minimum -- the base label's text moved into
#      GoldGraph.RowLayout's model (QM-073, notes/thinking/QM-073.md);
#      S.minFS:SetText(...) is gone.
#
#   vi heights-ignore-the-axis -- GoldGraph.Heights was replaced by QM-048's axis maths
#      and then by QM-073's RowLayout; mutate-goldaxis.py owns the heights.
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("i zero-still-floors-at-min", GRAPH,
     ZERO_FLOOR,
     "    local floor = lo * (1 - GoldGraph.AXIS_PAD)   -- MUTANT: the mode is ignored\n",
     "[11] 'zero' floors the same series at 0",
     "the 0 chip changes nothing: both modes start under the minimum"),
    ("ii setting-not-persisted", GRAPH,
     PERSIST,
     "    -- MUTANT: the chosen mode is never written to the save\n",
     "[12] pressing 0 writes ns.db.goldGraph.axis",
     "the switch resets to MIN on the next login"),
    ("iii flat-series-no-span-guard", GRAPH,
     FLAT_GUARD,
     "    -- MUTANT: an all-zero series has floor == ceiling (0 / 0)\n",
     "[11] an all-zero series still gets a positive span",
     "a flat or all-zero series divides by zero and draws NaN bars"),
    ("iv click-does-not-redraw", GRAPH,
     REDRAW,
     "    -- MUTANT: the switch stores the mode but never repaints\n",
     "[12] ...redraws in place",
     "the chart only changes on the next tab switch"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", (addon_dir if os.name == "posix" else addon_dir.replace("/", "\\")), "harness.lua", SUITE],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return proc.stdout + proc.stderr


def score(out_text):
    passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
    fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
    return passes, fails


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm040-base")
    if os.path.isdir(base_dir):
        shutil.rmtree(base_dir)
    shutil.copytree(SRC, base_dir)
    base_pass, base_fail = score(run_suite(base_dir))
    print("baseline %-12s %d PASS / %d FAIL" % (SUITE, base_pass, len(base_fail)))
    if base_fail or base_pass == 0:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for line in base_fail[:5]:
            print("   " + line[:160])
        return 2
    if not keep:
        shutil.rmtree(base_dir, ignore_errors=True)

    caught = 0
    missed = []
    invalid = []
    for i, (name, rel, old, new, expect, why) in enumerate(MUTANTS, 1):
        work = os.path.join(MUTROOT, "qm040-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, rel)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("%-34s INVALID  (pattern not found in %s)" % (name, rel))
            invalid.append(name)
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work)
        passes, fails = score(out_text)
        if passes == 0 and not fails:
            print("%-34s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            tail = out_text.strip().splitlines()
            if tail:
                print("   " + tail[-1][:200])
            invalid.append(name)
            continue
        named = [l for l in fails if expect in l]
        if named:
            caught += 1
            print("%-34s CAUGHT  %-3d FAIL  named: %s" % (name, len(fails), named[0][:120]))
        elif fails:
            print("%-34s WRONG-FAIL (%d) -- expected %r, got: %s"
                  % (name, len(fails), expect, fails[0][:110]))
            for line in fails[:3]:
                print("     " + line[:150])
            missed.append(name)
        else:
            if "RUN error" in out_text:
                print("%-34s RUN-ERROR (%d PASS, no named FAIL) -- the suite aborted: %s"
                      % (name, passes, [l for l in out_text.splitlines() if "RUN error" in l][0][:140]))
            else:
                print("%-34s SURVIVED (%d PASS) -- %s" % (name, passes, why))
            invalid.append(name)
        if not keep:
            shutil.rmtree(work, ignore_errors=True)

    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, len(missed), len(invalid), len(MUTANTS)))
    if missed:
        print("not caught: " + ", ".join(missed))
    if invalid:
        print("INVALID: " + ", ".join(invalid))
    return 0 if (not missed and not invalid) else 1


if __name__ == "__main__":
    sys.exit(main())
