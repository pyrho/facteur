#!/usr/bin/env python3
"""mutate-qm115.py -- prove the QM-115 surface rules, on purpose.

QM-115 (v0.29.0): a warm panel, a surface ladder DERIVED from it (one function,
Skin.Ladder, three rungs), a hairline frame, black stripes / selection, headers
on the .41 text step. The suite that owns the behaviour (euitheme) must print a
real `FAIL  <check name>` line that NAMES the check below.

  MA  Skin.Ladder adds to a hardcoded warm base   -> passes at the warm panel,
                                                     fails at the cool one (the
                                                     whole point of the check)
  MB  the frame border goes back to white .18     -> the loud frame is back
  MC  the selection wash is white again           -> a selected row reads
                                                     BRIGHTER than its stripe
  MD  the odd stripe is white again               -> a white wash, not black
  ME  the section header paints the accent        -> the accent's extra job
  MF  the checkbox rung is derived with the       -> two rungs share one offset
      dropdown's offsets
  MG  a cold panel literal comes back (Vendor)    -> "a literal per widget"
  MH  the control rung's offset drifts            -> the ladder is not the spec
  MI  the hover wash is .12 instead of .07        -> hover is not the lighter one
  MJ  the checkbox rung is not remembered by      -> a live panel change leaves
      Skin.Tint                                      the switch boxes behind

Run:  python tools/harness/mutate-qm115.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.

-- anchors: UI/Skin.lua: Skin.Ladder, Skin.Derive, FALLBACK
-- anchors: UI/Main.lua: PaintText, textSection
-- anchors: UI/Vendor.lua: Solid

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm115"), "qm115")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

SKIN = "UI/Skin.lua"
MAIN = "UI/Main.lua"
VENDOR = "UI/Vendor.lua"

# Skin.Ladder's return, exactly as it ships (must occur exactly once).
LADDER_RET = ("    return math.min(1, r + step[1]), math.min(1, g + step[2]),\n"
              "        math.min(1, b + step[3]), step[4]")
LADDER_RET_HARDCODED = ("    return 0.069 + step[1], 0.058 + step[2],\n"
                        "        0.047 + step[3], step[4]")

FRAME = "borderAlpha = { frame = 0.05, control = 0.30 },"
FRAME_LOUD = "borderAlpha = { frame = 0.18, control = 0.30 },"

SEL = '    Put("selBg", 0, 0, 0, FALLBACK.stripeAlpha.sel)'
SEL_WHITE = '    Put("selBg", 1, 1, 1, FALLBACK.stripeAlpha.sel)'

ODD = '    Put("stripeOdd", 0, 0, 0, FALLBACK.stripeAlpha.odd)'
ODD_WHITE = '    Put("stripeOdd", 1, 1, 1, FALLBACK.stripeAlpha.odd)'

HEADER = "        ns.PaintText(h.label, C.textSection)"
HEADER_ACCENT = "        ns.PaintText(h.label, C.accent)"

CHECKBOX = '    Put("checkbox", Skin.Ladder(pr, pg, pb, "checkbox"))'
CHECKBOX_DROPDOWN = '    Put("checkbox", Skin.Ladder(pr, pg, pb, "dropdown"))'

COLD = "    bg        = { 0.069, 0.058, 0.047, 0.94 },   -- QM-115: the warm ground"
COLD_BACK = "    bg        = { 0.131, 0.137, 0.146, 0.94 },   -- QM-115: the warm ground"

CONTROL = "        control  = { 0.020, 0.022, 0.025, 0.60 },"
CONTROL_DRIFT = "        control  = { 0.070, 0.022, 0.025, 0.60 },"

HOVER = 'hover       = "#ffffff12",'
HOVER_LOUD = 'hover       = "#ffffff1f",'

REMEMBER = 'tokenOf[R.checkbox] = "checkbox"'
FORGET = "-- (mutant) the checkbox rung is not remembered by Skin.Tint"

# (tag, what, file, old, new, needle that must appear in a FAIL line of euitheme)
MUTANTS = [
    ("MA", "Skin.Ladder adds to a hardcoded warm base (a cool panel gets warm surfaces)",
     SKIN, LADDER_RET, LADDER_RET_HARDCODED,
     "adds the same offset at a warm and a cool panel"),
    ("MB", "the frame border goes back to white .18",
     SKIN, FRAME, FRAME_LOUD,
     "[frame] the frame border is white @.05"),
    ("MC", "the selection wash is white again (brighter than its stripe)",
     SKIN, SEL, SEL_WHITE,
     "[sel] a selected row is black @.25"),
    ("MD", "the odd stripe is a white wash again",
     SKIN, ODD, ODD_WHITE,
     "[stripe] odd rows are black"),
    ("ME", "the section header paints the accent (the retired fourth job)",
     MAIN, HEADER, HEADER_ACCENT,
     "[header] the section header label is the white .41"),
    ("MF", "the checkbox rung is derived with the dropdown's offsets",
     SKIN, CHECKBOX, CHECKBOX_DROPDOWN,
     "[ladder] the checkbox surface is panel"),
    ("MG", "a cold panel literal comes back in Vendor's fallback table",
     VENDOR, COLD, COLD_BACK,
     "[literals] no old cold panel bytes"),
    ("MH", "the control rung's red offset drifts from .020 to .070",
     SKIN, CONTROL, CONTROL_DRIFT,
     "[ladder] the control surface is panel + .020"),
    ("MI", "the hover wash is .12 instead of the lighter .07",
     SKIN, HOVER, HOVER_LOUD,
     "[hover] the hover wash is white @.07"),
    ("MJ", "the checkbox rung is not remembered, so a live panel change misses the switch boxes",
     SKIN, REMEMBER, FORGET,
     "a live panel change repaints the checkbox box"),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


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
        errors="replace", timeout=900,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, rel, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root, "euitheme.lua")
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
