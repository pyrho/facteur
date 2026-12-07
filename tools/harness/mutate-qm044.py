#!/usr/bin/env python3
"""mutate-qm044.py -- prove the QM-044 checks are not vacuous.

-- anchors: UI/GoldGraph.lua: Scale

QM-044 (gold chart): inside a bar the segments stack by purse with the SMALLEST
on top, the white ramp is six widely spaced steps, and each bar's tooltip names
its own characters with a colour chip painted by the same resolver as the
segment. The promises this script breaks on purpose, one at a time:

  (i)   the stack order reversed                  (largest on top again)
  (ii)  a collapsed ramp                          (adjacent steps < .15 apart)
  (iii) the chip painted from a second source     (not SegColor's answer)
  (iv)  a tooltip that keeps the first bar's set  (stale between bars)
  (v)   a zero-copper toon dropped from the tip   (it owns a colour, not a band)

Each mutant copies src/Facteur into scratch/qm-mut/qm044-<n>, applies ONE
mutant (one or more literal edits), and runs goldgraph.lua (the suite that owns
the promise). A mutant counts as CAUGHT only when a real ``FAIL`` line naming the
expected check appears; ``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern that
no longer exists is INVALID, and a suite that ends in ``RUN error`` is
RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm044.py [--keep]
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

# The one comparator that decides the stack order (Stack()).
ORDER = "        return ca > cb\n"

# The ramp itself, constants line included.
RAMP = "GoldGraph.PALETTE = { 0.90, 0.74, 0.58, 0.42, 0.26, 0.10 }\n"

# The chip's paint call: `col`/`alpha` come from GoldGraph.SegColor via TipRows.
CHIP_PAINT = "    ns.PaintTex(tex, col, alpha)\n"

# TipRows' own entry (unique: DetailRows starts `model = model or {}`).
TIP_ENTRY = ("    model = type(model) == \"table\" and model or {}\n"
             "    local per = type(bar) == \"table\" and bar.per or nil\n")

TIP_TAIL = "    return rows\nend\n\n--- The details section's rows"

# The row builder's admission test (a zero purse passes it today).
TIP_ADMIT = "        if type(name) == \"string\" and name ~= \"\" and v then\n"

# (name, [(old, new), ...], expected FAIL text, what it breaks)
# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   ii collapsed-ramp -- the per-segment alpha ramp became QM-072's single ramp
#       function (0.26.7 b79a0aa); mutate-goldgraphgeom.py owns it.
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("i order-reversed", [
        (ORDER, "        return ca < cb   -- MUTANT: largest on top again\n"),
     ],
     "[14] order: 12,000 is on the baseline",
     "the smallest purse goes to the baseline again (the player's order undone)"),

    ("iii chip-from-a-second-source", [
        (CHIP_PAINT, "    ns.PaintTex(tex, col, 0.5)   -- MUTANT: the chip ignores SegColor's alpha\n"),
     ],
     "[14] every character line carries a chip painted from the segment's own answer",
     "the chip is painted from a literal instead of the resolver the segment used"),

    ("iv tooltip-stale-between-bars", [
        (TIP_ENTRY, "    if S.tipCache then return S.tipCache end   -- MUTANT: first bar's set forever\n"
                    "    model = type(model) == \"table\" and model or {}\n"
                    "    local per = type(bar) == \"table\" and bar.per or nil\n"),
        (TIP_TAIL, "    S.tipCache = rows   -- MUTANT\n    return rows\nend\n\n--- The details section's rows"),
     ],
     "[14] hovering bar B lists B's own set",
     "the tooltip stops answering per bar: bar B lists bar A's characters"),

    ("v zero-purse-dropped-from-tip", [
        (TIP_ADMIT, "        if type(name) == \"string\" and name ~= \"\" and v and v > 0 then   -- MUTANT: 0c toon vanishes\n"),
     ],
     "[14] ...one line per character of THAT sample, richest first",
     "a character holding 0c disappears from the tooltip instead of owning a colour"),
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

    base_dir = os.path.join(MUTROOT, "qm044-base")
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
    for i, (name, edits, expect, why) in enumerate(MUTANTS, 1):
        work = os.path.join(MUTROOT, "qm044-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, GRAPH)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        missing = [old for old, _ in edits if old not in text]
        if missing:
            print("%-32s INVALID  (pattern not found in %s)" % (name, GRAPH))
            for old in missing:
                print("   " + old.strip().splitlines()[0][:120])
            invalid.append(name)
            continue
        for old, new in edits:
            text = text.replace(old, new, 1)
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text)

        out_text = run_suite(work)
        passes, fails = score(out_text)
        if passes == 0 and not fails:
            print("%-32s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            tail = out_text.strip().splitlines()
            if tail:
                print("   " + tail[-1][:200])
            invalid.append(name)
            continue
        named = [l for l in fails if expect in l]
        if "RUN error" in out_text and not named:
            err = [l for l in out_text.splitlines() if "RUN error" in l][0]
            print("%-32s RUN-ERROR (%d PASS, no named FAIL) -- %s" % (name, passes, err[:140]))
            invalid.append(name)
        elif named:
            caught += 1
            print("%-32s CAUGHT  %-3d FAIL  named: %s" % (name, len(fails), named[0][:120]))
        elif fails:
            print("%-32s WRONG-FAIL (%d) -- expected %r, got: %s"
                  % (name, len(fails), expect, fails[0][:110]))
            for line in fails[:3]:
                print("     " + line[:150])
            missed.append(name)
        else:
            print("%-32s SURVIVED (%d PASS) -- %s" % (name, passes, why))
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
