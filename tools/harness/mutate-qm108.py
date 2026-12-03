#!/usr/bin/env python3
"""mutate-qm108.py -- prove the AXIS switch is a real switch, not a comment.

QM-108: the x-domain grows only when `ns.db.goldGraph.extendAxis` says so for the
TOON being played, and `showProjection` (PROJ) only buys room inside it. The
domain is built iff `extendAxis and projReady and target > 0`; off is the fixed
span (the pre-QM-099 row). goldprojection.lua owns the behaviour and must print
a real `FAIL  <check name>` line that names the check below.

  MA  the domain is built whether AXIS is on or off
      -> the default page is squashed again (kills the default-off check)
  MB  the domain is never built
      -> AXIS on can no longer buy the crossing (kills the ON check)
  MC  an absent book reads ON (an older save re-squashes the chart)
      -> the default-off check fails exactly like a new save would
  MD  useEta is wired to `true` instead of `showProj`
      -> AXIS on + PROJ off buys the ETA's room too (kills the floor-only case)
  ME  SetExtendAxis writes nothing
      -> the AXIS chip moves the axis for one draw but forgets the choice
  MF  AxisKey answers one constant toon
      -> the second toon reads the first toon's choice (kills per-character)

Run:  python tools/harness/mutate-qm108.py [tag ...]
CAUGHT   = the run printed real `FAIL  ` lines naming EVERY expected check.
SURVIVED = PASS lines and no FAIL naming one of them.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (the sweep fails on
           invalid > 0), never a skip.
-- anchors: UI/GoldGraph.lua: ProjectionDomain, ExtendAxis, SetExtendAxis, AxisKey
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm108"), "qm108")
NODE = "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
NODE_PATH = "C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"

GG = "UI/GoldGraph.lua"

# The literals each mutant replaces (each must occur exactly once in its file).
GATE = "if extendAxis and projReady and target > 0 then"
CALL = "domain = GoldGraph.ProjectionDomain(#bars, perBar, proj.etaSeconds, rsp, showProj)"
DEFAULT = ('    local book = cfg.extendAxis\n'
           '    if type(book) ~= "table" then return false end')
WRITE = "    book[key] = on and true or false"
KEY = ('    if ok and type(key) == "string" and key ~= "" then return key end\n'
       '    return nil')

OFF_WINDOW = "[20] off: the axis is the history window itself"
DEFAULT_OFF = "[20] AXIS and PROJ are off by default"
OLD_SAVE = "[20] an older save without the key is still OFF"
ON_SPAN = "[30] on: span >= eta + the history's own bars"
FLOOR_ONLY = "[30] axis=true proj=false: drawn inside the plot box"
PERSIST = "[27] clicking AXIS stores the choice for THIS toon"
PER_TOON = "[30] per character: Brinwen on, Amelia off"

# (tag, what, file, old, new, needles that must appear in FAIL lines)
MUTANTS = [
    ("MA", "the domain is built with AXIS off too", GG, GATE,
     "if true and projReady and target > 0 then", (OFF_WINDOW,)),
    ("MB", "the domain is never built, even with AXIS on", GG, GATE,
     "if false and projReady and target > 0 then", (ON_SPAN,)),
    ("MC", "an absent extendAxis book reads ON (an old save re-squashes)", GG, DEFAULT,
     '    local book = cfg.extendAxis\n'
     '    if type(book) ~= "table" then return true end', (OLD_SAVE,)),
    ("MD", "useEta ignores PROJ and always asks for the crossing", GG, CALL,
     "domain = GoldGraph.ProjectionDomain(#bars, perBar, proj.etaSeconds, rsp, true)",
     (FLOOR_ONLY,)),
    ("ME", "SetExtendAxis writes nothing (the chip forgets)", GG, WRITE,
     "    book[key] = nil", (PERSIST,)),
    ("MF", "AxisKey answers one constant toon", GG, KEY,
     '    return "brinwen"', (PER_TOON,)),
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
    return proc.stdout + proc.stderr


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, rel, old, new, needles in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root, "goldprojection.lua")
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = {needle: [l for l in fails if needle in l] for needle in needles}
        missing = [needle for needle in needles if not named[needle]]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif not missing:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails),
                     " | ".join(named[n][0][:110] for n in needles)))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %s)"
                  % (tag, what, len(passes), len(fails), repr(missing)))
            for l in fails[:2]:
                print("         " + l[:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
