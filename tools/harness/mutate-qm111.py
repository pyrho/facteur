#!/usr/bin/env python3
"""mutate-qm111.py -- prove the merge's own behaviours with named FAILs.

QM-111: one ETA chip (trend + widened axis from ONE flag), and a target rule
whose glyph is LONGER and dimmer than the trend's dots. goldprojection.lua owns
the behaviour and must print a real `FAIL  <check name>` line naming the check.

  QA  the target rule's glyph goes back to 2-on/3-off
      -> a target dash is no longer longer than the trend's dot run (acceptance 4)
  QB  the trend's dots borrow the target rule's long pitch
      -> the drawn polyline's step count/marks change (QM-072's geometry)
  QC  the trail is drawn while the ETA switch is OFF
      -> "off = neither" is broken (acceptance 2's OFF side)
  QD  the target rule wears the trend's accent ink instead of the dim step
      -> the two marks can no longer be told apart by colour
  QE  the chip is labelled AXIS again
      -> there is no ONE chip called ETA (acceptance 1)
  QF  EtaKey answers one constant toon
      -> the second toon inherits the first one's switch (acceptance 3)

Run:  python tools/harness/mutate-qm111.py [tag ...]
CAUGHT   = the run printed real `FAIL  ` lines naming EVERY expected check.
SURVIVED = PASS lines and no FAIL naming one of them.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/GoldGraph.lua: TARGET_DASH_ON, DashPoints, DrawProjection, DrawTarget, ETA_LABEL, EtaKey
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm111"), "qm111")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

GG = "UI/GoldGraph.lua"

DASH = "local TARGET_DASH_ON, TARGET_DASH_OFF = 6, 4"
DOTS = "        if (k % DASH_PITCH) < DASH_ON then"
SHOW = "    local showEta = type(model) == \"table\" and model.eta == true"
INK = "            ns.PaintTex(tex, C.textDim, alpha)"
LABEL = 'GoldGraph.ETA_LABEL = "ETA"'
KEY = '    if ok and type(key) == "string" and key ~= "" then return key end'

LONG_DASH = "[32] ...on a 10 px pitch, 6 px each"
DOT_STEPS = "[12] ...drawn as ONE dashed polyline"
OFF_NEITHER = "[20] off: no trail, no arrowhead, no divider and no sentence"
INKS = "[32] ...and the two marks wear different inks"
ONE_CHIP = "[20] off: ONE trend/axis chip labelled ETA"
PER_TOON = "[30] per character: Brinwen on, Amelia off"

MUTANTS = [
    ("QA", "the target rule's glyph goes back to 2-on/3-off", GG, DASH,
     "local TARGET_DASH_ON, TARGET_DASH_OFF = 2, 3", (LONG_DASH,)),
    ("QB", "the trend's dots borrow the target rule's long pitch", GG, DOTS,
     "        if (k % TARGET_DASH_PITCH) < TARGET_DASH_ON then", (DOT_STEPS,)),
    ("QC", "the trail is drawn while the ETA switch is OFF", GG, SHOW,
     "    local showEta = type(model) == \"table\"", (OFF_NEITHER,)),
    ("QD", "the target rule wears the accent ink", GG, INK,
     "            ns.PaintTex(tex, LiveAccent(), alpha)", (INKS,)),
    ("QE", "the chip is labelled AXIS again", GG, LABEL,
     'GoldGraph.ETA_LABEL = "AXIS"', (ONE_CHIP,)),
    ("QF", "EtaKey answers one constant toon", GG, KEY,
     '    if true then return "brinwen" end', (PER_TOON,)),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, old, new):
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
