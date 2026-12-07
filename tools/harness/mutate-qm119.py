#!/usr/bin/env python3
"""mutate-qm119.py -- prove the drawn header mark's two rules, on purpose.

QM-119: the plate wears the LIVE accent, and the F's ink is the higher-contrast
of white/black against it. The suite that owns the behaviour (qm119) must print
a real `FAIL  <check name>` line that NAMES the check below.

  MA  Skin.InkOn always answers WHITE            -> a light accent keeps white
                                                    ink (1.21:1, unreadable): the
                                                    bug the card exists to fix
  MB  PaintMark paints a hardcoded accent        -> the plate stops following
                                                    the theme (a literal hides
                                                    behind the "live accent" line)
  MC  the fallback still records "EBGaramond"    -> /fac debug claims the shipped
                                                    face while MORPHEUS is drawn

Run:  python tools/harness/mutate-qm119.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (the sweep fails on
           invalid > 0), never a skip.

-- anchors: UI/Skin.lua: Skin.InkOn
-- anchors: UI/Main.lua: PaintMark, Main.markPaint
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm119"), "qm119")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

SKIN = "UI/Skin.lua"
MAIN = "UI/Main.lua"

# Skin.InkOn's two answers, exactly as they ship (must occur exactly once).
INK_BODY = ('    if onWhite > onBlack then return "white", onWhite, onBlack end\n'
            '    return "black", onWhite, onBlack')
INK_WHITE_ALWAYS = '    return "white", onWhite, onBlack'

# The panel tint: the reader's answer, or a literal.
TINT = "        ns.PaintTex(mark, { r, g, b, 1 })"
TINT_LITERAL = "        ns.PaintTex(mark, { 0.24, 0.65, 1.0, 1 })"

# The fallback record, or a lie about which face was read.
FALLBACK_LIE = '        markFont = "fallback"'
FALLBACK_CLAIMS_FACE = '        markFont = "EBGaramond"'

# (tag, what, file, old, new, needle that must appear in a FAIL line of qm119)
MUTANTS = [
    ("MA", "InkOn always answers white (a light accent keeps unreadable ink)",
     SKIN, INK_BODY, INK_WHITE_ALWAYS,
     "[2] a light accent gets BLACK ink"),
    ("MB", "PaintMark paints a hardcoded accent (the plate stops following the theme)",
     MAIN, TINT, TINT_LITERAL,
     "[2] the plate moved to the light accent, channel for channel"),
    ("MC", "the fallback still records EBGaramond (/fac debug lies about the face)",
     MAIN, FALLBACK_LIE, FALLBACK_CLAIMS_FACE,
     "[5] headerMarkPose.markFont says fallback"),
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
