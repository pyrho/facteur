#!/usr/bin/env python3
"""mutate-qm108.py -- prove the ONE ETA switch is a real switch, not a comment.

QM-111 folded QM-108's AXIS chip and QM-089's PROJ chip into one `ETA` switch:
`GoldGraph.Eta()` reads a per-character boolean from `ns.db.goldGraph.eta`, and
the model builds the widened domain iff `eta and projReady and target > 0`.
The four mutants the QM-111 card asks for:

  MA  the domain is built with the switch OFF (forced true)
      -> the default page is squashed again (kills the default-off check)
  MB  the domain is never built (forced false)
      -> ETA on can no longer buy the crossing (kills the ON check)
  MC  an absent per-toon answer defaults ON in the migration
      -> an older save re-squashes the chart (kills the migration check)
  MD  SetEta writes nothing
      -> clicking the chip moves the chart for one draw but forgets the choice

Run:  python tools/harness/mutate-qm108.py [tag ...]
CAUGHT   = the run printed real `FAIL  ` lines naming EVERY expected check.
SURVIVED = PASS lines and no FAIL naming one of them.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/GoldGraph.lua: useEta, Eta, SetEta, ProjectionDomain
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm108"), "qm108")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

GG = "UI/GoldGraph.lua"

# The literals each mutant replaces (each must occur exactly once in its file).
GATE = "    local useEta = eta and projReady and target > 0"
BUILD = "    if useEta then"
MIGRATE = "    if type(book[key]) ~= \"boolean\" then book[key] = LegacyEta(cfg, key) end"
WRITE = "    book[key] = on and true or false"

OFF_WINDOW = "[20] off: the axis is the selected window"
ON_SPAN = "[30] on: span >= eta + the history's own bars"
OLD_SAVE = "[20] an older save without the key is still OFF"
PERSIST = "[27] clicking ETA stores the choice for THIS toon"

# (tag, what, file, old, new, needles that must appear in FAIL lines)
MUTANTS = [
    ("MA", "the domain is built with the switch OFF too", GG, GATE,
     "    local useEta = projReady and target > 0", (OFF_WINDOW,)),
    ("MB", "the domain is never built, even with ETA on", GG, BUILD,
     "    if false then", (ON_SPAN,)),
    ("MC", "an absent per-toon answer defaults ON (an old save re-squashes)", GG, MIGRATE,
     "    if type(book[key]) ~= \"boolean\" then book[key] = true end", (OLD_SAVE,)),
    ("MD", "SetEta writes nothing (the chip forgets)", GG, WRITE,
     "    book[key] = nil", (PERSIST,)),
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
