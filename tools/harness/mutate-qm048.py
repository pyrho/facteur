#!/usr/bin/env python3
"""mutate-qm048.py -- prove the QM-048 checks are not vacuous.

-- anchors: UI/GoldGraph.lua: Scale
-- anchors: UI/Settings.lua: Settings

QM-048: an optional gold target, drawn on the GOLD chart as a dotted reference
line with a label, and a "Gold target" box in the settings page's GOLD column.
The promises this script breaks on purpose, one at a time:

  (i)   the line draws with NO target set
  (ii)  the target never reaches the y ceiling (it is ignored by the scale)
  (iii) a fresh texture is created per dash on every redraw
  (iv)  the label never flips when the line is near the top edge
  (v)   the "more than 2x the data" pin is gone, so an aspirational target
        flattens the chart
  (vi)  the settings box writes the KEEP amount instead of the target
  (vii) the hint drops to the .41 tag grey
  (viii) the dashes lose their 5px pitch (2px on, 2px off)

Each mutant copies src/Facteur into scratch/qm-mut/qm048-<n>, changes ONE
spot with str.replace (bail when the pattern is gone), and runs goldgraph.lua --
the suite that owns the promise. A mutant counts as CAUGHT only when a real
``FAIL`` line naming the expected check appears; ``0 PASS / 0 FAIL`` is
SUITE-DID-NOT-RUN, a pattern that no longer exists is INVALID, and a suite that
ends in ``RUN error`` is RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm048.py [--keep]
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
SETTINGS = os.path.join("UI", "Settings.lua")

# (i) draw with no target: the guard that makes "no target" mean no line
GUARD = "    if not target or target <= 0 or not y then return end\n"
GUARD_GONE = "    if not y then y = 100 end   -- MUTANT: a line with no target at all\n"

# (ii) the ceiling never follows the target
CEIL = """        elseif not GoldGraph.TargetPinned(target, hi) then
            ceiling = math.max(hi, target)
"""
CEIL_GONE = """        elseif false then   -- MUTANT: the target is ignored by the scale
            ceiling = math.max(hi, target)
"""

# (iii) a new texture per dash per draw (the pool is bypassed)
DASH_TEX = "        local tex = pool[i]\n"
DASH_TEX_NEW = ("        local tex = Solid(S.plot, \"ARTWORK\", -1, C.textDim)"
                "   -- MUTANT: a texture per dash per draw\n"
                "        pool[i] = tex\n")

# (iv) the label never flips
FLIP = "    if y > PLOT_H - TARGET_FLIP then\n"
FLIP_GONE = "    if false then   -- MUTANT: the label never flips\n"

# (v) the pin rule is gone: 900g flattens the chart
PIN = "    return target > 2 * hi\n"
PIN_GONE = "    return false   -- MUTANT: no pin, the chart is scaled to the target\n"

# (vi) the settings box saves the WRONG amount
SET_TARGET = "            ns.Gold.SetTarget(self:GetText())\n"
SET_KEEP = "            ns.Gold.SetKeep(self:GetText())   -- MUTANT: wrong setter\n"

# (ix) the focus-loss save path is gone
FOCUS = "        CommitTarget(self, false)\n"
FOCUS_GONE = "        -- MUTANT: focus loss saves nothing\n"

# (vii) the hint drops to the tag grey
HINT = '    ns.PaintText(targetHint, ns.Ink("textMuted"))\n'
HINT_TAG = '    ns.PaintText(targetHint, ns.Ink("textSection"))   -- MUTANT: the .41 tag grey\n'

# (viii) 6px on, 6px off: the pitch is wrong (QM-111's long glyph)
PITCH = "        local x = (i - 1) * TARGET_DASH_PITCH\n"
PITCH_2 = "        local x = (i - 1) * TARGET_DASH_ON   -- MUTANT: 6px pitch\n"

# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("i line-with-no-target", GRAPH, GUARD, GUARD_GONE,
     "[19] no target: no dash and no label is on screen",
     "the reference line is drawn even when no target is set"),
    ("ii target-ignored-by-ceiling", GRAPH, CEIL, CEIL_GONE,
     "[19] a target above the data pulls the ceiling up to it",
     "the y ceiling never follows the target"),
    ("iii texture-per-dash-per-draw", GRAPH, DASH_TEX, DASH_TEX_NEW,
     "[19] ...and no texture was created after the page was built",
     "a dash texture is created on every redraw"),
    ("iv label-never-flips", GRAPH, FLIP, FLIP_GONE,
     "[19] ...the label flips UNDER the line",
     "a label near the top edge stays over the line"),
    ("v pin-rule-gone", GRAPH, PIN, PIN_GONE,
     "[19] pinned: 900g over a 19g maximum keeps the DATA scale",
     "an aspirational target flattens the chart"),
    ("vi settings-saves-keep", SETTINGS, SET_TARGET, SET_KEEP,
     "[19] typing '12g 50s' and pressing Enter saves 125000 copper",
     "the target box writes the keep amount instead"),
    ("vii hint-in-tag-grey", SETTINGS, HINT, HINT_TAG,
     "[19] ...in the .53 grey, not the .41 tag step",
     "the hint is drawn in the .41 tag step"),
    ("viii dash-pitch-wrong", GRAPH, PITCH, PITCH_2,
     "[19] ...every dash on that y, on a 10px pitch",
     "the dashes are not 6px on / 4px off"),
    ("ix focus-loss-save-gone", SETTINGS, FOCUS, FOCUS_GONE,
     "[19] leaving the box (focus loss) saves 150s",
     "clicking away no longer saves the target"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", addon_dir, "harness.lua", SUITE],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=900)
    return proc.stdout + proc.stderr


def score(out_text):
    passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
    fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
    return passes, fails


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm048-base")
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
        work = os.path.join(MUTROOT, "qm048-%02d" % i)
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
