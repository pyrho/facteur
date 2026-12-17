#!/usr/bin/env python3
"""mutate-qm238.py -- prove the QM-238 pins catch the row's two state-ink defects.

QM-238 is the ORDERS row's information design, settled by proposal A: the state
dot is the ONE place a state colour lives, and the name wears the row's own
primary ink in every state. QM-233 shipped the dot but painted the NAME amber
for `missing`, so the state was written twice in the row's most readable string
and the dot read as decoration. The behavioural suite is `orders.lua`, block
[27] (this card's pins 1-4, at the player's 0.64 and at 1.0).

  MA  the dot paints the quiet ink for every state (the pre-QM-233 shape: the
      one state a player must ACT on drawn in `textMuted`)
      -> kills "[27] pin 1 ... the three dots wear AMBER/CYAN/BLUE"
  MB  the name wears the STATE ink again (`missing` -> AMBER), the defect the
      render shows
      -> kills "[27] pin 1 ... NO name wears a state ink"

Run:  python3 tools/harness/mutate-qm238.py [MA MB]
CAUGHT   = the run printed real `FAIL  ` lines naming EVERY expected check.
SURVIVED = PASS lines and no FAIL naming one of them.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run: this runner's own END check, below), or
           the pattern is not in the file EXACTLY ONCE. An unappliable mutant
           is a RED (the sweep fails on invalid > 0), never a skip.
Env: QM_SRC (the addon dir to copy), QM_MUT (scratch root), QM_REPO, QM_HARNESS.
-- anchors: UI/Orders.lua: PaintRow

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
This runner enforces the rule itself: the QM-252 `END` regex below refuses a
truncated run. It imports no mutguard; tools/harness/test-mutguard.py still
drives this file's real code and proves the behaviour.
"""
import os
import re
import shutil
import subprocess
import sys

IS_WIN = (os.name == "nt")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO_DEFAULT = ("C:/Users/black/wow-addons/quartermaster" if IS_WIN
                else os.path.dirname(os.path.dirname(HERE)))
REPO = os.environ.get("QM_REPO") or REPO_DEFAULT
HARNESS = os.environ.get("QM_HARNESS") or os.path.join(REPO, "tools", "harness")
SRC = os.environ.get("QM_SRC") or os.path.join(REPO, "src", "Facteur")
MUT = os.path.join(os.environ.get("QM_MUT")
                   or os.path.join(REPO, "scratch", "qm-mut-qm238"), "qm238")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
NODE_PATH = (os.environ.get("NODE_PATH")
             or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
                 else "/home/pyrho/.local/facteur-tooling/node_modules"))

ORDERS = "UI/Orders.lua"
SUITE = "orders.lua"

# ---- QM-252: a run is evidence only when the SUITE reached its own end line.
# orders' last act is `orders: N passed, M failed` (orders.lua). A run killed
# mid-file -- a Lua error, a V8 out-of-memory -- leaves PASS lines, no FAIL and
# NO end line, and used to score SURVIVED: that is how 16 mutants read as
# survivors while the same bytes caught every one of them from a complete run.
END = re.compile(r"^orders: \d+ passed, \d+ failed$", re.M)

# the three paints PaintRow makes for name / need / have, as they ship
NAME = ('    ns.PaintText(row.fsName, Ink("text"))\n'
        '    ns.PaintText(row.fsNeed, Ink("text"))\n'
        '    ns.PaintText(row.fsHave, missing and AMBER or Ink("textDim"))')
# MB: the name wears the state's warn ink again -- QM-233's line, exactly
NAME_STATE = ('    ns.PaintText(row.fsName, missing and AMBER or Ink("text"))\n'
              '    ns.PaintText(row.fsNeed, Ink("text"))\n'
              '    ns.PaintText(row.fsHave, missing and AMBER or Ink("textDim"))')

# the dot's ink, as PaintRow paints it
DOT = "    ns.PaintTex(row.dotTex, ink.col, 1)"
DOT_MUTED = '    ns.PaintTex(row.dotTex, Ink("textMuted"), 1)'

DOTWATCH = "the three dots wear AMBER/CYAN/BLUE"

# (tag, what, old, new, needles)
MUTANTS = [
    ("MA", "every state dot paints the quiet ink (missing drawn as textMuted)",
     DOT, DOT_MUTED, (DOTWATCH,)),
    ("MB", "the name wears the STATE ink again (missing -> AMBER)",
     NAME, NAME_STATE, (DOTWATCH,)),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, os.path.join(dst, "src"))
    return os.path.join(dst, "src")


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
        errors="replace", timeout=1200,
    )
    return proc.stdout + proc.stderr


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    # QM-252: the UNMUTATED suite first. A suite that cannot finish green proves
    # nothing about a mutant, and mutations.sh reports that refusal by name
    # (`BASELINE IS NOT GREEN`) instead of reading it as a survivor.
    bout = run_node(fresh_copy("__baseline__"), SUITE)
    blines = bout.splitlines()
    bpass = [l for l in blines if l.startswith("PASS")]
    bfail = [l for l in blines if l.startswith("FAIL")]
    if not END.search(bout) or bfail or not bpass:
        print("BASELINE IS NOT GREEN  the unmutated %s run is not a complete, green run" % SUITE)
        print("baseline: %d PASS / %d FAIL (end line %s)"
              % (len(bpass), len(bfail), "present" if END.search(bout) else "MISSING"))
        print("\ncaught=0 survived=0 invalid=%d of %d" % (len(MUTANTS), len(MUTANTS)))
        return 1
    print("baseline: %d PASS / 0 FAIL (the suite reached its end line)" % len(bpass))
    caught = survived = invalid = total = 0
    for tag, what, old, new, needles in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, ORDERS, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], ORDERS))
            invalid += 1
            continue
        out = run_node(root, SUITE)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = [l for l in fails if any(n in l for n in needles)]
        missing = [n for n in needles if not any(n in l for l in fails)]
        # QM-252: no end line = the suite stopped mid-file. Whatever it printed
        # before that is not a verdict on this mutant.
        if not END.search(out):
            print("INVALID  %-3s %s -- the suite stopped before its end line (%d PASS, %d FAIL)"
                  % (tag, what, len(passes), len(fails)))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif named and not missing:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails), named[0][:150]))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %r)"
                  % (tag, what, len(passes), len(fails), missing or needles))
            if fails:
                print("         " + fails[0][:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
