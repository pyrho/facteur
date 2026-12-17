#!/usr/bin/env python3
"""mutate-qm226.py -- prove the QM-226 checks are not vacuous.

-- anchors: UI/Main.lua: PlaceCollapse
-- anchors: UI/Main.lua: BuildCollapseButton

QM-226: the floating collapse mark drags, its spot is remembered at
`ns.db.collapsePos`, and the restore clamps that spot inside the screen. The
suite that owns the promise is ux2 block [11]; each mutant copies src/Facteur
into scratch/qm-mut/qm226-<n>, changes ONE thing, and runs ux2.lua against that
copy.

  A  the save happens on the PRESS instead of on the drop.
        -> must FAIL: [11] (6) a press that never drops writes nothing to the save
     (The card words this mutant "save on every frame". This code base has no
     per-frame path to save from -- the mark follows the cursor with the client's
     own StartMoving, not an OnUpdate -- and a fengari suite cannot tick an
     OnUpdate anyway. The press is the same class of bug: a write outside the
     drop, which is exactly what check (6) pins.)
  B  the drop is applied without the screen clamp.
        -> must FAIL: [11] (4) an off-screen saved spot is clamped inside the screen
  C  a settled drag still fires the restore click.
        -> must FAIL: [11] (2) a >4 px press drops the mark and never opens the window

A mutant counts as CAUGHT only when a real FAIL line naming the expected check
appears; 0 PASS / 0 FAIL is SUITE-DID-NOT-RUN, and a pattern that no longer
exists is INVALID -- never "caught".

    python3 tools/harness/mutate-qm226.py [--keep]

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

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
HARNESS = os.environ.get("QM_HARNESS", HERE)
SRC = os.environ.get("QM_SRC", os.path.join(REPO, "src", "Facteur"))
SCRATCH = os.environ.get(
    "QM_MUT",
    os.path.join(os.path.expanduser("~"), ".hermes", "profiles", "van-cleef",
                 "cache", "scratch", "qm-mut"))
MODULES = os.environ.get(
    "QM_NODE_MODULES",
    "/home/pyrho/.local/facteur-tooling/node_modules"
    if os.name == "posix" else "C:/Users/black/.local/facteur-tooling/node_modules")
NODE = os.environ.get("QM_NODE", "node")
SUITE = "ux2.lua"

MAIN = os.path.join("UI", "Main.lua")

PRESS_SAVE_OLD = ("        suppressClick = false\n"
                  "        collapseDragging = false\n"
                  "    end)")
PRESS_SAVE_NEW = ("        suppressClick = false\n"
                  "        collapseDragging = false\n"
                  "        Main.SaveCollapse(\"TOPLEFT\", 1, 1)   -- MUTANT A: a save outside the drop\n"
                  "    end)")

NO_CLAMP_OLD = "        local point, x, y, moved = Main.ClampCollapsePos(rec.point, rec.x, rec.y, size, size, sw, sh)"
NO_CLAMP_NEW = "        local point, x, y, moved = rec.point, rec.x, rec.y, false   -- MUTANT B: no clamp"

CLICK_GUARD_OLD = "        if suppressClick then suppressClick = false return end"
CLICK_GUARD_NEW = "        if false then suppressClick = false return end   -- MUTANT C: the drop also fires the click"

MUTANTS = [
    ("A-save-on-press", [(MAIN, PRESS_SAVE_OLD, PRESS_SAVE_NEW)],
     "[11] (6) a press that never drops writes nothing to the save"),
    ("B-no-clamp", [(MAIN, NO_CLAMP_OLD, NO_CLAMP_NEW)],
     "[11] (4) an off-screen saved spot is clamped inside the screen"),
    ("C-drag-fires-the-click", [(MAIN, CLICK_GUARD_OLD, CLICK_GUARD_NEW)],
     "[11] (2) a >4 px press drops the mark and never opens the window"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        [NODE, os.path.join(HARNESS, "run.js"), addon_dir,
         os.path.join(HARNESS, "harness.lua"), os.path.join(HARNESS, SUITE)],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def score(out_text):
    passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
    fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
    return passes, fails


def main():
    keep = "--keep" in sys.argv
    os.makedirs(SCRATCH, exist_ok=True)
    base_dir = os.path.join(SCRATCH, "qm226-base")
    if os.path.isdir(base_dir):
        shutil.rmtree(base_dir)
    shutil.copytree(SRC, base_dir)
    base_pass, base_fail = score(run_suite(base_dir))
    print("baseline %-10s %d PASS / %d FAIL" % (SUITE, base_pass, len(base_fail)))
    if base_fail or base_pass == 0:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        return 2
    if not keep:
        shutil.rmtree(base_dir, ignore_errors=True)

    caught = 0
    missed = []
    invalid = []
    for i, (name, edits, expect) in enumerate(MUTANTS, 1):
        work = os.path.join(SCRATCH, "qm226-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        applied = True
        for rel, old, new in edits:
            path = os.path.join(work, rel)
            with open(path, "r", encoding="utf-8", newline="") as fh:
                text = fh.read()
            if text.count(old) != 1:
                print("%-26s INVALID  (pattern %d times in %s)" % (name, text.count(old), rel))
                applied = False
                break
            with open(path, "w", encoding="utf-8", newline="") as fh:
                fh.write(text.replace(old, new, 1))
        if not applied:
            invalid.append(name)
            continue

        out_text = run_suite(work)
        passes, fails = score(out_text)
        if passes == 0 and not fails:
            print("%-26s SUITE-DID-NOT-RUN" % name)
            tail = out_text.strip().splitlines()
            if tail:
                print("   " + tail[-1][:200])
            invalid.append(name)
            continue
        named = [l for l in fails if expect in l]
        if named:
            caught += 1
            print("%-26s CAUGHT  %-3d FAIL  named: %s" % (name, len(fails), named[0][:110]))
        elif fails:
            print("%-26s WRONG-FAIL (%d) -- expected %r, got: %s"
                  % (name, len(fails), expect, fails[0][:110]))
            missed.append(name)
        else:
            print("%-26s SURVIVED (%d PASS)" % (name, passes))
            missed.append(name)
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
