#!/usr/bin/env python3
"""mutate-qm119.py -- prove the badge-ART sharing rules (re-aimed by QM-229).

QM-229 retired QM-119's subject (an accent plate + a serif F whose ink flips by
WCAG contrast); qm119 now owns the art that ships: the 128px master the player
picked, drawn 1:1, with the collapsed mark on that same master and the toc's
list icon on the 64px derivate. The plate/accent/upscale mutants live in
mutate-qm229.py; these three are the SHARING rules:

  QA  headerMarkPose stops recording the art        -> /fac debug answers a
                                                       "wrong logo" report with
                                                       nothing
  QB  the collapsed mark uses the 64px icon         -> the pixelated collapse the
                                                       player reported comes back
  QC  the toc's IconTexture names the 128px master  -> the addon list draws a
                                                       source four times the size
                                                       the client needs

Run:  python tools/harness/mutate-qm119.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.

-- anchors: UI/Main.lua: BuildHeader, BuildCollapseButton
-- anchors: Facteur.toc: IconTexture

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

REPO = os.environ.get("QM_REPO") or ("C:/Users/black/wow-addons/quartermaster"
                                     if os.name == "nt" else
                                     os.path.dirname(os.path.dirname(os.path.dirname(
                                         os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm119"), "qm119")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = (os.environ.get("QM_NODE_MODULES")
             or os.environ.get("NODE_PATH")
             or ("C:/Users/black/.local/facteur-tooling/node_modules"
                 if os.name == "nt" else "/home/pyrho/.local/facteur-tooling/node_modules"))

SKIN = "UI/Skin.lua"
MAIN = "UI/Main.lua"
TOC = "Facteur.toc"

# QM-229 re-aimed this script: the plate/ink/face of QM-119 are retired (the
# mutate-qm229.py script proves those rules now). What qm119 still owns is the
# ONE-MASTER sharing: the pose records the art, the collapsed mark draws the
# 128px master, and the toc's list icon is the 64px derivate.
POSE_ART = "        art = markPath,"
POSE_ART_GONE = "        art = nil,"
COLLAPSE_ART = "    icon:SetTexture(ns.MarkIcon or ns.MinimapIcon)"
COLLAPSE_ICON64 = "    icon:SetTexture(ns.MinimapIcon)"
TOC_LINE = "## IconTexture: Interface\\AddOns\\Facteur\\Media\\FacteurIcon64"
TOC_MASTER = "## IconTexture: Interface\\AddOns\\Facteur\\Media\\FacteurIcon128"

# (tag, what, file, old, new, needle that must appear in a FAIL line of qm119)
MUTANTS = [
    ("QA", "headerMarkPose stops recording the art (/fac debug cannot answer)",
     MAIN, POSE_ART, POSE_ART_GONE,
     "[4] ...and the recorded art IS the master"),
    ("QB", "the collapsed mark goes back to the minimap's 64px icon (pixelated)",
     MAIN, COLLAPSE_ART, COLLAPSE_ICON64,
     "[5] the collapsed mark draws the SAME master as the badge"),
    ("QC", "the toc's IconTexture points at the 128px master instead of the 64px one",
     TOC, TOC_LINE, TOC_MASTER,
     "and the toc's ## IconTexture is that same 64px file"),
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
        out = run_node(root, "qm119.lua")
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
