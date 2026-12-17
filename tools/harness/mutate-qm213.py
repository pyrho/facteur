#!/usr/bin/env python3
"""mutate-qm213.py -- prove the pile's own caption is a real guard (QM-213).

QM-213: the panel names its two sections. The shortfall block already had a
caption (`buyCaption`, now `FLOOR FILL · N items`); the pile block had none, so
past the first screen both kinds of row read as one list. The pile now carries
`SELL THIS · M items` directly above its first row, inside the pile block (under
the one 10px BUY_SECTION_GAP), and hides it when the block empties -- never an
`0 items` line.

ahpanel block [17] is the assertion: captions in order, the 10px gap, the live
counts after a BUY and after a SELL, the width, and the pre-QM-213 height and
row Y when no caption shows.

  M1  the caption is never SHOWN (the draw block is dead): a non-empty pile
      loses its name -> kills "[17] (a) two captions", "[17] (c) one caption"
      and the width fixture "[17] (f) both captions are drawn"
  M2  the caption is drawn even when the pile is EMPTY (`n >= 0`): prints
      `SELL THIS · 0 items`, adds its band to an empty panel -> kills
      "[17] (b) ONE caption", "[17] (d) an empty panel draws no caption" and
      "[17] (e) an emptied pile hides its caption (never 0 items)"

Run:  python3 tools/harness/mutate-qm213.py [tag ...]
CAUGHT   = the run printed real `FAIL  ` lines naming EVERY expected check.
SURVIVED = PASS lines and no FAIL naming one of them.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run: this runner's own END check, below), or
           the pattern is not in the file EXACTLY ONCE. An unappliable mutant
           is a RED (the sweep fails on invalid > 0), never a skip.
Env: QM_SRC (the addon dir to copy), QM_MUT (scratch root), QM_REPO, QM_HARNESS.
-- anchors: UI/Auction.lua: sellCaption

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
                   or os.path.join(REPO, "scratch", "qm-mut-qm213"), "qm213")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
NODE_PATH = (os.environ.get("NODE_PATH")
             or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
                 else "/home/pyrho/.local/facteur-tooling/node_modules"))

AUCTION = "UI/Auction.lua"
SUITE = "ahpanel.lua"

# ---- QM-252: a run is evidence only when the SUITE reached its own end line.
# ahpanel's last act is `N passed, M failure(s)` (ahpanel.lua). A run killed
# mid-file -- a Lua error, a V8 out-of-memory -- leaves PASS lines, no FAIL and
# NO end line, and used to score SURVIVED: that is how 16 mutants read as
# survivors while the same bytes caught every one of them from a complete run.
END = re.compile(r"^\d+ passed, \d+ failure\(s\)$", re.M)

# The ShowSell block: its empty guard, anchored whole so it cannot match any
# other `if n ...` in the file (Lay's positioning branch must keep working).
DRAW = ('    if n <= 0 then\n'
        '        sellCaption:Hide()\n'
        '        return 0\n'
        '    end')

# The check names block [17] prints (a substring of the FAIL line is enough).
BOTH = "[17] (a) two captions, FLOOR FILL above SELL THIS"
PILEONLY = "[17] (c) pile only: ONE caption, the pile's"
WIDTH = "[17] (f) fixture: both captions are drawn"
SHORTONLY = "[17] (b) shortfall only: ONE caption, the floor's"
EMPTY = "[17] (d) an empty panel draws no caption"
EMPTIES = "[17] (e) an emptied pile hides its caption (never 0 items)"

# (tag, what, file, old, new, needles that must appear in FAIL lines)
MUTANTS = [
    ("M1", "the pile caption is never shown: a non-empty pile loses its name",
     AUCTION, DRAW,
     '    if true then\n'
     '        sellCaption:Hide()\n'
     '        return 0\n'
     '    end',
     (BOTH, PILEONLY, WIDTH)),
    ("M2", "the pile caption is drawn on an empty pile (`n <= 0` guard weakened)",
     AUCTION, DRAW,
     '    if n < 0 then\n'
     '        sellCaption:Hide()\n'
     '        return 0\n'
     '    end',
     (SHORTONLY, EMPTY, EMPTIES)),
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
        errors="replace", timeout=900,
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
        out = run_node(root, SUITE)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = {needle: [l for l in fails if needle in l] for needle in needles}
        missing = [needle for needle in needles if not named[needle]]
        # QM-252: no end line = the suite stopped mid-file. Whatever it printed
        # before that is not a verdict on this mutant.
        if not END.search(out):
            print("INVALID  %-3s %s -- the suite stopped before its end line (%d PASS, %d FAIL)"
                  % (tag, what, len(passes), len(fails)))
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
