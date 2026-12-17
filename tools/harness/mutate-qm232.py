#!/usr/bin/env python3
"""mutate-qm232.py -- prove the resize KILL SWITCH cannot be quietly undone.

QM-232 put QM-197's resize path behind one flag, ns.db.flags.resize, OFF unless
it is exactly `true`: while it is off there is no grip FRAME at all, the window
stays 620x560 and nothing states client bounds. Four mutants break one promise
each and qm232.lua must print a real `FAIL  <check name>` naming it:

  MA  the flag is IGNORED -- Main.ResizeOn() always answers true, so a player
      whose install never wrote the key (every install) gets the old resizable
      window and the grip back -- CAUGHT by [1] ("NO FacteurResizeGrip frame")
  MB  the grip is CREATED BUT HIDDEN -- the classic miss: `_G.FacteurResizeGrip`
      exists and keeps a hit rect, so a probe (and the mouse) still finds it --
      CAUGHT by [1], which asserts the frame does not exist at all
  MC  the flag is read the AucOn way (`flags.resize ~= false`, default ON) --
      invisible to [1] and [2]; only an install that HAS a flags table but no
      `resize` key sees it -- CAUGHT by [3] (that world)
  MD  ApplyLayout always measures the LIVE frame, even with the switch off --
      invisible to every fresh-load check, because a fresh window is 620x560
      anyway; only a mid-session flip over an 820x700 frame sees it -- CAUGHT
      by [5] (that world)

The unmutated tree is scored FIRST: a red baseline refuses to score, because
from a red baseline a survivor and a broken check read the same.

Run:  python3 tools/harness/mutate-qm232.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or the pattern is not in the file EXACTLY ONCE.
           An unappliable mutant is a RED, never a skip.
-- anchors: UI/Main.lua: ResizeOn, BuildGrip, ApplyLayout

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

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm232"), "qm232")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

MAIN = "UI/Main.lua"
SUITE = "qm232.lua"

# The one reader of the flag.
FLAG = """    local flags = db and db.flags
    if type(flags) ~= "table" then return false end
    return flags.resize == true"""
# The defect the player reported: resizing is always on, whatever the save says.
FLAG_ALWAYS_ON = """    local flags = db and db.flags
    if type(flags) ~= "table" then return true end
    return true"""

# The kill switch in BuildGrip: OFF creates nothing.
GRIP_GUARD = """    if not frame then return nil end
    if not Main.ResizeOn() then return nil end"""
# The classic miss: a frame that exists, is hidden, and still eats the mouse.
GRIP_HIDDEN = """    if not frame then return nil end
    if not Main.ResizeOn() then
        local ghost = CreateFrame("Button", "FacteurResizeGrip", frame)
        ghost:Hide()
        return nil
    end"""

# The same reader with the ItemIndex.AucOn DEFAULT (present = ON): the shape the
# real installs expose, because they have a flags table and no `resize` key.
FLAG_AUCON = """    local flags = db and db.flags
    if type(flags) ~= "table" then return false end
    return flags.resize ~= false"""

# ApplyLayout's OFF branch: the derivation must NOT measure the live frame.
APPLY_OFF = """    else
        w, h = WIN_W, WIN_H
    end"""
# The regression a fresh-load pin cannot see: a live 820x700 frame leaks into L.
APPLY_LIVE = """    else
        w = tonumber(frame:GetWidth()) or WIN_W
        h = tonumber(frame:GetHeight()) or WIN_H
    end"""

MUTANTS = [
    ("MA", "the flag is ignored (ResizeOn always true -- every install resizable)",
     MAIN, FLAG, FLAG_ALWAYS_ON,
     SUITE, "[1] flag absent: NO FacteurResizeGrip frame"),
    ("MB", "the grip is created but hidden (a frame that still eats the mouse)",
     MAIN, GRIP_GUARD, GRIP_HIDDEN,
     SUITE, "[1] flag absent: NO FacteurResizeGrip frame"),
    ("MC", "the flag is read default-ON (AucOn shape: flags.resize ~= false)",
     MAIN, FLAG, FLAG_AUCON,
     SUITE, "[3] flags table without a `resize` key: still NO FacteurResizeGrip frame"),
    ("MD", "ApplyLayout measures the live frame even with the switch off",
     MAIN, APPLY_OFF, APPLY_LIVE,
     SUITE, "[5] flip OFF mid-session: ApplyLayout re-derives at 620x560"),
]


def fresh(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    root = dst + "/src"
    shutil.copytree(SRC, root)
    return root


def apply(path, old, new):
    """Replace `old` by `new` ONCE; False when `old` is not there exactly once."""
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
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua",
         HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def counts(out):
    lines = out.splitlines()
    passes = [l for l in lines if l.startswith("PASS")]
    fails = [l for l in lines if l.startswith("FAIL")]
    errors = [l for l in lines
              if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
    return passes, fails, errors


def main():
    only = set(sys.argv[1:] or [])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)

    # ---- baseline: the unmutated tree must be green, or nothing scores
    root = fresh("baseline-qm232")
    out = run_node(root, SUITE)
    passes, fails, errors = counts(out)
    print("baseline %-11s: %d PASS / %d FAIL" % (SUITE, len(passes), len(fails)))
    if not passes or fails or errors:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for l in (fails + errors)[:3]:
            print("         " + l[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, fname, old, new, suite, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        target = os.path.join(root, fname)
        if not apply(target, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], fname))
            invalid += 1
            continue
        out = run_node(root, suite)
        passes, fails, errors = counts(out)
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in errors[:1]:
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
