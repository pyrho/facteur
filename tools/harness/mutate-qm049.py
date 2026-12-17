#!/usr/bin/env python3
"""mutate-qm049.py -- prove the QM-049 checks are not vacuous.

-- anchors: UI/Settings.lua: tooltip
-- anchors: UI/Tooltip.lua: Tooltip

QM-049: the item tooltip gains one block with that item's decision. The
promises this script breaks on purpose, one at a time:

  (i)   a re-fire appends a SECOND block instead of rewriting ours
  (ii)  a hover scans the bags (Judge.last is not used)
  (iii) the header loses the accent (a skin re-colour would win)
  (iv)  an absent setting key reads as OFF instead of ON
  (v)   the switch's square never empties (off looks like on)
  (vi)  the destination is repeated under a reason that already names it

Each mutant copies src/Facteur into scratch/qm-mut/qm049-<n>, changes ONE
spot with str.replace (bail when the pattern is gone), and runs tooltip.lua --
the suite that owns the promise. A mutant counts as CAUGHT only when a real
``FAIL`` line naming the expected check appears; ``0 PASS / 0 FAIL`` is
SUITE-DID-NOT-RUN, a pattern that no longer exists is INVALID, and a suite that
ends in ``RUN error`` is RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm049.py [--keep]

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

REPO = r"C:\Users\black\wow-addons\quartermaster"
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
SCRATCH = r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
NODE = r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64"
MODULES = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")
MUTROOT = os.environ.get("QM_MUT", os.path.join(SCRATCH, "qm-mut"))
SUITE = "tooltip.lua"

TOOLTIP = os.path.join("UI", "Tooltip.lua")
SETTINGS = os.path.join("UI", "Settings.lua")

# (i) rewrite, not append: the re-fire finds no header and appends again
REWRITE = """    if start then
"""
REWRITE_GONE = """    if false then   -- MUTANT: a re-fire appends a second block
"""

# (ii) a hover scans the bags
CACHE = """    local row = RowFor(itemID)
"""
CACHE_SCAN = """    ns.Scan:All()   -- MUTANT: a hover scans the bags
    local row = RowFor(itemID)
"""

# (iii) the header takes body ink instead of the accent
ACCENT = """    local ar, ag, ab = Accent()
"""
ACCENT_BODY = """    local ar, ag, ab = ns.Shade(ns.Ink("text"))   -- MUTANT: the header loses the accent
"""

# (iv) absent reads as OFF
ENABLED = """    return not (type(db) == "table" and db.tooltip == false)
"""
ENABLED_OFF = """    return not (type(db) == "table" and (db.tooltip == false or true))   -- MUTANT: absent = off
"""

# (v) the switch square never empties
PAINT = """    tooltipSwitch.fill:SetShown(on and true or false)
"""
PAINT_ALWAYS = """    tooltipSwitch.fill:SetShown(true)   -- MUTANT: the square never empties
"""

# (vi) the destination is said twice
DEDUPE = """    return reason:find("-> " .. label, 1, true) ~= nil
"""
DEDUPE_GONE = """    return false   -- MUTANT: the destination is repeated
"""

# (vii) no re-entry guard: the DE probe's own tooltip gets a block too
BUSY = """    if busy then return end
"""
BUSY_GONE = """    -- MUTANT: no re-entry guard
"""

# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("i duplicate-block", TOOLTIP, REWRITE, REWRITE_GONE,
     "[3] three fires leave one block",
     "a second fire appends the block again"),
    ("ii hover-scan", TOOLTIP, CACHE, CACHE_SCAN,
     "[5] on: a hover scans no bag slot",
     "the hover scans the bags instead of reading Judge.last"),
    ("iii header-not-accent", TOOLTIP, ACCENT, ACCENT_BODY,
     "[3] the header is drawn in the live accent token",
     "the header is drawn in body ink"),
    ("iv missing-key-reads-off", TOOLTIP, ENABLED, ENABLED_OFF,
     "[1] a save with no tooltip key starts enabled",
     "a save written before the feature starts disabled"),
    ("v square-never-empties", SETTINGS, PAINT, PAINT_ALWAYS,
     "[6] click: the setting goes off",
     "off looks like on"),
    ("vi destination-repeated", TOOLTIP, DEDUPE, DEDUPE_GONE,
     "[3] ...so the destination is not said a second time",
     "the bank alt is named twice on an AH row"),
    ("vii no-reentry-guard", TOOLTIP, BUSY, BUSY_GONE,
     "[4] a nested fire from our own verdict draws nothing",
     "the Disenchant probe's tooltip gets its own block"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", addon_dir, "harness.lua", SUITE],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=900)
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def score(out_text):
    passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
    fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
    return passes, fails


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm049-base")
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
        work = os.path.join(MUTROOT, "qm049-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, rel)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("%-30s INVALID  (pattern not found in %s)" % (name, rel))
            invalid.append(name)
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work)
        passes, fails = score(out_text)
        if passes == 0 and not fails:
            print("%-30s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            tail = out_text.strip().splitlines()
            if tail:
                print("   " + tail[-1][:200])
            invalid.append(name)
            continue
        named = [l for l in fails if expect in l]
        if named:
            caught += 1
            print("%-30s CAUGHT  %-3d FAIL  named: %s" % (name, len(fails), named[0][:110]))
        elif fails:
            print("%-30s WRONG-FAIL (%d) -- expected %r, got: %s"
                  % (name, len(fails), expect, fails[0][:110]))
            for line in fails[:3]:
                print("     " + line[:150])
            missed.append(name)
        else:
            if "RUN error" in out_text:
                abort = [l for l in out_text.splitlines() if "RUN error" in l][0]
                print("%-30s RUN-ERROR (%d PASS) -- the suite aborted: %s"
                      % (name, passes, abort[:140]))
            else:
                print("%-30s SURVIVED (%d PASS) -- %s" % (name, passes, why))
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
